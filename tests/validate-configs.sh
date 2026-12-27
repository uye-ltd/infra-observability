#!/usr/bin/env bash
# Validate every baked config with its own tool, from the exact upstream image the wrapper uses.
# Needs a Docker daemon; no images are built.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"

# The FROM line is the single source of truth for each tool's version.
base() { sed -n 's/^FROM \(docker\.io\/[^ ]*\)$/\1/p' "$root/docker/$1/Dockerfile" | tail -n 1; }
prometheus="$(base prometheus)" loki="$(base loki)" tempo="$(base tempo)"
alertmanager="$(base alertmanager)"
for image in "$prometheus" "$loki" "$tempo" "$alertmanager"; do
  [[ "$image" == *@sha256:* ]] || { echo "unpinned base image: '$image'" >&2; exit 1; }
done

run() { docker run --rm --network none "$@"; }

run -v "$root/docker/prometheus:/etc/prometheus:ro" --entrypoint promtool "$prometheus" \
  check config /etc/prometheus/prometheus.yml
run -v "$root/docker/prometheus:/w:ro" -w /w/tests --entrypoint promtool "$prometheus" \
  test rules infra.test.yml
# Grafana-managed rules: test their queries as Prometheus recording rules.
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cp "$root/docker/grafana/tests/uyecast.test.yml" "$root/docker/grafana/tests/uyecat.test.yml" "$tmp/"
awk '
  BEGIN { print "groups:\n  - name: grafana\n    rules:" }
  $1 == "-" && $2 == "uid:" { uid = $3; gsub(/-/, "_", uid) }
  $1 == "expr:" { sub(/^ *expr: /, ""); printf "      - record: grafana:%s\n        expr: %s\n", uid, $0 }
' "$root/docker/grafana/provisioning/alerting/rules.yml" > "$tmp/queries.yml"
chmod -R a+rX "$tmp"
run -v "$tmp:/w:ro" -w /w --entrypoint promtool "$prometheus" test rules uyecast.test.yml uyecat.test.yml
run -v "$root/docker/loki/loki.yml:/etc/loki/loki.yml:ro" "$loki" \
  -config.file=/etc/loki/loki.yml -verify-config
run -v "$root/docker/tempo/tempo.yml:/etc/tempo/tempo.yml:ro" "$tempo" \
  -config.file=/etc/tempo/tempo.yml -config.verify=true
amtool() {
  run -v "$root/docker/alertmanager/alertmanager.yml:/etc/alertmanager/alertmanager.yml:ro" \
    --entrypoint amtool "$alertmanager" "$@"
}
amtool check-config /etc/alertmanager/alertmanager.yml
routes() {
  amtool config routes test --config.file=/etc/alertmanager/alertmanager.yml --verify.receivers="$1" "${@:2}"
}
routes heartbeat alertname=Watchdog severity=none
routes tg-alerter alertname=EndpointDown severity=critical
echo 'Prometheus, Loki, Tempo and Alertmanager configs are valid; alert rule tests passed'
