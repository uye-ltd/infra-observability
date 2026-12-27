#!/usr/bin/env bash
# End-to-end: build the five images, start them through a socket proxy as a Compose-only
# executor would, push traces/metrics/logs over the ingest network and read them back through the
# Grafana HTTP API with a per-agent Viewer token.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
project="infra-observability-ci-${GITHUB_RUN_ID:-$$}"
proxy="${project}-proxy"
telemetrygen=ghcr.io/open-telemetry/opentelemetry-collector-contrib/telemetrygen:v0.162.0@sha256:5350f77dbc914034321dc7629058e141996c8dc2cdde076d281e573efee1a67e

admin_password="$(printf '%064d' 1)"
secret_key="$(printf '%064d' 2)"
oauth_secret="$(printf '%064d' 3)"
# Contains a letter: Grafana turns an all-digit provisioned value into a number.
alert_secret="$(printf 'a%063d' 4)"
export PROMETHEUS_TAG=ci LOKI_TAG=ci TEMPO_TAG=ci GRAFANA_TAG=ci ALERTMANAGER_TAG=ci
export PROMETHEUS_PORT=59090 LOKI_PORT=53100 GRAFANA_PORT=53000
export OBSERVABILITY_NET="${project}-net" OBSERVABILITY_INGEST_NET="${project}-ingest"
# Test-only subnets avoid clashing with networks a developer's Docker Desktop already assigned.
export OBSERVABILITY_SUBNET="${TEST_SUBNET:-10.250.0.0/26}"
export OBSERVABILITY_INGEST_SUBNET="${TEST_INGEST_SUBNET:-10.250.0.64/26}"
compose=(docker compose -p "$project" -f "$root/docker/docker-compose.yml")
grafana="http://127.0.0.1:$GRAFANA_PORT"

cleanup() {
  rm -f "$root/docker/.env"
  DOCKER_HOST='' "${compose[@]}" down -v --remove-orphans >/dev/null 2>&1 || true
  DOCKER_HOST='' docker rm -f "$proxy" >/dev/null 2>&1 || true
}
[ ! -e "$root/docker/.env" ] || { echo 'integration test refuses to overwrite docker/.env' >&2; exit 1; }
trap cleanup EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# Compose reads docker/.env from the checkout; Compose turns four keys into secret files.
printf 'GRAFANA_ADMIN_PASSWORD=%s\nGRAFANA_SECRET_KEY=%s\nGRAFANA_OAUTH_CLIENT_SECRET=%s\nGRAFANA_TG_ALERTER_SECRET=%s\n' \
  "$admin_password" "$secret_key" "$oauth_secret" "$alert_secret" > "$root/docker/.env"
chmod 0600 "$root/docker/.env"

"${compose[@]}" build
docker pull -q "$telemetrygen" >/dev/null

# Restricted Docker API surface (no EXEC, BUILD, AUTH).
docker run -d --name "$proxy" -p 127.0.0.1:52376:2375 \
  -v /var/run/docker.sock:/var/run/docker.sock:ro \
  -e CONTAINERS=1 -e NETWORKS=1 -e IMAGES=1 -e VOLUMES=1 -e POST=1 -e DELETE=1 -e INFO=1 \
  tecnativa/docker-socket-proxy@sha256:1f3a6f303320723d199d2316a3e82b2e2685d86c275d5e3deeaf182573b47476 >/dev/null
export DOCKER_HOST=tcp://127.0.0.1:52376
for _ in {1..30}; do docker info >/dev/null 2>&1 && break; sleep 1; done
"${compose[@]}" up -d --no-build
wait_healthy() {
  local deadline=$((SECONDS + 180)) id
  while (( SECONDS < deadline )); do
    id="$("${compose[@]}" ps -q "$1")"
    [ -z "$id" ] || [ "$(docker inspect "$id" --format '{{.State.Health.Status}}')" != healthy ] || return 0
    sleep 3
  done
  fail "$1 did not become healthy"
}
for service in prometheus loki tempo alertmanager grafana; do
  wait_healthy "$service"
done

# Secrets are files, never environment; no service has a host bind mount.
for id in $("${compose[@]}" ps -q); do
  env="$(docker inspect "$id" --format '{{json .Config.Env}}')"
  [[ "$env" != *"$admin_password"* && "$env" != *"$secret_key"* && "$env" != *"$oauth_secret"* && "$env" != *"$alert_secret"* ]] || fail "secret in environment of $id"
  [[ "$(docker inspect "$id" --format '{{json .Mounts}}')" != *'"Type":"bind"'* ]] || fail "bind mount in $id"
done

# A Viewer token per agent: reads work, writes and anonymous requests do not.
token="$(OBSERVABILITY_ENV_FILE="$root/docker/.env" "$root/scripts/agent-token.sh" ci-agent)"
[[ "$token" == glsa_* ]] || fail 'agent-token.sh did not print a service account token'
auth=(-H "Authorization: Bearer $token")
status() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
[ "$(status "${auth[@]}" "$grafana/api/datasources/uid/prometheus")" = 200 ] || fail 'viewer cannot read data sources'
[ "$(status "$grafana/api/datasources")" = 401 ] || fail 'anonymous access is enabled'
[ "$(status "${auth[@]}" -X POST -H 'Content-Type: application/json' -d '{"title":"x"}' "$grafana/api/folders")" = 403 ] \
  || fail 'viewer token can write'
[ "$(curl -s "${auth[@]}" "$grafana/api/search?type=dash-db" | jq '[.[].uid] | index("uye-home") != null')" = true ] \
  || fail 'home dashboard is not provisioned'

# Alert provisioning: the rules, the contact point and the policy tree.
provisioned() { curl -s -u "admin:$admin_password" "$grafana/api/v1/provisioning/$1"; }
provisioned alert-rules | jq -e '[.[].title] | sort == ["BrokerDisconnected", "CatalogNotBuilt", "OutboxStuck",
  "ServiceDown", "ServiceDown", "TomorrowNotReady", "TomorrowStillNotReady", "WorkerHung"]' >/dev/null || fail 'alert rules are not provisioned'
# Annotation templates must arrive unescaped and unexpanded.
curl -s -u "admin:$admin_password" "$grafana/api/ruler/grafana/api/v1/rules" \
  | jq -e 'any(.[][].rules[]; .annotations.summary // "" | startswith("{{ if $labels.job }}"))' >/dev/null \
  || fail 'rule annotation templates are altered'
provisioned contact-points | jq -e 'any(.[]; .name == "tg-alerter" and .settings.url == "http://tg-alerter:8000/grafana")' >/dev/null \
  || fail 'tg-alerter contact point is not provisioned'
provisioned policies | jq -e '.receiver == "tg-alerter"' >/dev/null || fail 'notification policy is not provisioned'

# An update at start can lose a data source plugin (see [plugins] in grafana.ini).
grafana_log="$("${compose[@]}" logs --no-color grafana)"
[[ "$grafana_log" != *'"Updating plugin"'* ]] || fail 'Grafana updates its bundled plugins at start'

# Push over the ingest network, as infra-telemetry's alloy-gateway does.
gen() { docker run --rm --network "$OBSERVABILITY_INGEST_NET" "$telemetrygen" "$@" --otlp-http --otlp-insecure --service ci-smoke >/dev/null 2>&1; }
gen traces --otlp-endpoint tempo:4318 --traces 3
gen metrics --otlp-endpoint prometheus:9090 --otlp-http-url-path /api/v1/otlp/v1/metrics --metrics 3
gen logs --otlp-endpoint loki:3100 --otlp-http-url-path /otlp/v1/logs --logs 3 --body 'ci smoke line'

# The ingest network reaches only the stores and blocks access to Grafana and the internet.
probe() { docker run --rm --network "$OBSERVABILITY_INGEST_NET" --entrypoint /bin/busybox "ghcr.io/uye-ltd/loki:ci" \
  nc -z -w 3 "${1%:*}" "${1#*:}" >/dev/null 2>&1; }
probe prometheus:9090 || fail 'ingest probe cannot reach Prometheus (probe itself is broken)'
for target in grafana:3000 1.1.1.1:443; do
  if probe "$target"; then fail "ingest network reaches $target"; fi
done

proxy_get() { curl -s "${auth[@]}" -G "$grafana/api/datasources/proxy/uid/$1" "${@:2}"; }
eventually() {  # eventually <description> <command...>: data needs a few seconds to become queryable
  for _ in {1..30}; do "${@:2}" && return 0; sleep 2; done
  fail "$1"
}
has_metric() { proxy_get prometheus/api/v1/query --data-urlencode 'query=count({service_name="ci-smoke"})' | jq -e '.data.result | length > 0' >/dev/null; }
has_logs() { proxy_get loki/loki/api/v1/query_range --data-urlencode 'query={service_name="ci-smoke"} |= "ci smoke line"' | jq -e '.data.result | length > 0' >/dev/null; }
has_traces() { proxy_get tempo/api/search --data-urlencode 'q={resource.service.name="ci-smoke"}' | jq -e '.traces | length > 0' >/dev/null; }
has_span_metrics() { proxy_get prometheus/api/v1/query --data-urlencode 'query=count(traces_spanmetrics_calls_total{service="ci-smoke"})' | jq -e '.data.result | length > 0' >/dev/null; }
eventually 'OTLP metrics did not reach Prometheus' has_metric
eventually 'OTLP logs did not reach Loki' has_logs
eventually 'OTLP traces did not reach Tempo' has_traces
eventually "Tempo's metrics-generator did not write span metrics" has_span_metrics

# Prometheus hands its alerts to Alertmanager, which routes Watchdog to the heartbeat.
has_watchdog() {
  docker run --rm --network "$OBSERVABILITY_NET" --entrypoint /bin/busybox "ghcr.io/uye-ltd/loki:ci" \
    wget -q -O - http://alertmanager:9093/api/v2/alerts 2>/dev/null \
    | jq -e 'any(.[]; .labels.alertname == "Watchdog" and [.receivers[].name] == ["heartbeat"])' >/dev/null
}
eventually 'Watchdog did not reach Alertmanager' has_watchdog

echo 'Backend stack deploys through the socket proxy and telemetry round-trips through Grafana'
