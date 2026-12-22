# infra-observability

Observability backend for UYE. Prometheus stores metrics, Loki stores logs, Tempo stores traces, and
Grafana provides dashboards, alerts and an HTTP API.

Traffic on `uye-home` follows these paths.

```text
Alloy node    ── remote_write ─▶ 127.0.0.1:9090 Prometheus
Alloy node    ── log push ─────▶ 127.0.0.1:3100 Loki
Alloy gateway ── OTLP via observability-ingest ────────────▶ Prometheus / Loki / Tempo

People and agents ── LAN or WireGuard ─▶ infra-edge ─▶ 127.0.0.1:3000 Grafana
```

Retention is 30 days for metrics and logs, and 7 days for traces. Grafana displays alerts evaluated
by Prometheus. Alert notifications are currently disabled.

People log in with **Sign in with Keycloak**; the Keycloak role `admin`, `editor` or `viewer` of the
client `grafana` decides the Grafana role, and nobody gets in without one. The local `admin` account
and its login form are for emergencies, when Keycloak is down.

## Local development

```bash
make init build up
```

`make init` creates `docker/.env` from `docker/.env.example` with local Grafana secrets.
`build` and `up` use `docker/docker-compose.yml`. The local `observability-net` and
`observability-ingest` defaults are `172.21.0.0/26` and `172.21.0.64/26`, respectively. Run `make test` from a clean
checkout with Docker available.

## Server deployment

Run [`playbooks/observability.yml`](https://github.com/uye-ltd/infra-ansible/blob/main/playbooks/observability.yml)
from `infra-ansible`. Ansible installs the server Compose manifests and provisions the networks.
The executor verifies the four signed GHCR images and waits for each service to become healthy.
Its Grafana inputs are root-owned files in `/etc/uye-deploy/secrets/` named
`grafana-admin-password`, `grafana-secret-key` and `grafana-oauth-client-secret`. Keycloak must be
installed first (`playbooks/keycloak.yml`). The production `observability-net` and
`observability-ingest` subnets are `172.22.0.0/26` and `172.22.0.64/26`, respectively.

## Querying as an agent

Use one Grafana service account with the Viewer role per agent. For the local stack,
`make agent-token NAME=claude` reads the Grafana admin password from `docker/.env`. For
`uye-home`, use the
[Ansible token issuance procedure](https://github.com/uye-ltd/infra-ansible#read-only-grafana-api-access-for-agents)
and give the agent the token through its secret store. The tokens expire after 90 days by default.
Revoke them in Grafana under **Administration → Service accounts**.

Set `GRAFANA_AGENT_TOKEN` to the agent's token. Query the sources by UID through the Grafana HTTP API.

```bash
G=https://grafana.uye.rocks
curl -G -H "Authorization: Bearer $GRAFANA_AGENT_TOKEN" "$G/api/datasources/proxy/uid/prometheus/api/v1/query" --data-urlencode 'query=up'
curl -G -H "Authorization: Bearer $GRAFANA_AGENT_TOKEN" "$G/api/datasources/proxy/uid/loki/loki/api/v1/query_range" --data-urlencode 'query={compose_project="infra-edge"}'
curl -G -H "Authorization: Bearer $GRAFANA_AGENT_TOKEN" "$G/api/datasources/proxy/uid/tempo/api/search" --data-urlencode 'q={resource.service.name="go-worker"}'
```
