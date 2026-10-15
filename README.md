# infra-observability

Observability backend for UYE: Prometheus, Loki, Tempo and Grafana with dashboards, alerts and
an MCP endpoint for agents.

```
infra-telemetry (Alloy)                         this repo
  alloy-node  (host) ──remote_write / push──▶  127.0.0.1:9090 Prometheus ─┐
                                               127.0.0.1:3100 Loki ───────┤
  alloy-gateway ──OTLP── observability-ingest ─▶ Prometheus / Loki / Tempo ┤
                                                                          ▼
people ─VPN─▶ infra-edge ─▶ 127.0.0.1:3000 Grafana (UI, alert list, HTTP API)
agents ─VPN─▶ infra-edge ─▶ 127.0.0.1:8000 mcp-grafana ─▶ Grafana (per-agent Viewer token)
```

Retention: metrics 30 days, logs 30 days, traces 7 days. Alerts are evaluated by Prometheus and
shown in Grafana. No notification channel is configured yet.

## Querying as an agent

Issue one token per agent on the server:

```bash
make agent-token NAME=claude          # agent-claude service account, Viewer role, 90-day TTL
```

**MCP:** streamable HTTP at `https://grafana-mcp.uye.rocks/mcp`. Send the token as
`X-Grafana-Service-Account-Token`. Tools cover PromQL, LogQL, TraceQL, dashboards and alert
rules; write tools are disabled. Example for Claude Code:

```bash
claude mcp add --transport http grafana https://grafana-mcp.uye.rocks/mcp \
  --header "X-Grafana-Service-Account-Token: $GRAFANA_AGENT_TOKEN"
```

**HTTP API:** Grafana's data source proxy with `Authorization: Bearer <token>`:

```bash
G=https://grafana.uye.rocks
curl -H "Authorization: Bearer $T" "$G/api/datasources/proxy/uid/prometheus/api/v1/query" --data-urlencode 'query=up'
curl -H "Authorization: Bearer $T" -G "$G/api/datasources/proxy/uid/loki/loki/api/v1/query_range" --data-urlencode 'query={compose_project="infra-edge"}'
curl -H "Authorization: Bearer $T" -G "$G/api/datasources/proxy/uid/tempo/api/search" --data-urlencode 'q={resource.service.name="go-worker"}'
```

Revoke a token in Grafana → Administration → Service accounts → `agent-<name>`.

## Server setup

Registration is automated by infra-ansible (`playbooks/observability.yml`). By hand:

```bash
sudo -u ghrunner bash -c 'INSTALL_DIR=/home/ghrunner/infra-observability bash scripts/bootstrap.sh'
# Append ../infra-observability/deploy/docker-compose.infra-runner.yml to infra-runner's COMPOSE_FILE,
# set OBSERVABILITY_COMPOSE_DIR and OBSERVABILITY_SECRETS_GID there, then recreate the deployer.
```

The deployer verifies each signed image, starts the service and waits until it is healthy.
Never build images on the server. See [AGENTS.md](AGENTS.md) for constraints and checks.

## Development

```bash
make init build up   # local stack with generated secrets in docker/.env
make test            # config + lint + full stack round-trip
```
