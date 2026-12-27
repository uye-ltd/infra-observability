# infra-observability

Observability backend for UYE. Prometheus stores metrics, Loki stores logs, Tempo stores traces,
Alertmanager delivers Prometheus alerts, and Grafana provides dashboards, alerts and an HTTP API.

Traffic on `uye-home` follows these paths.

```text
Alloy node    ── remote_write ─▶ 127.0.0.1:9090 Prometheus
Alloy node    ── log push ─────▶ 127.0.0.1:3100 Loki
Alloy gateway ── OTLP via observability-ingest ────────────▶ Prometheus / Loki / Tempo

People and agents ── LAN or WireGuard ─▶ infra-edge ─▶ 127.0.0.1:3000 Grafana
```

Retention is 30 days for metrics and logs, and 7 days for traces. Alerts go to Telegram through
`tg-alerter`: those evaluated by Prometheus by way of Alertmanager, the Grafana-managed ones on the
uye radio services directly, as described in [Alerting](#alerting).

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
The executor verifies the five signed GHCR images and waits for each service to become healthy.
The Alertmanager image needs the secret `grafana-tg-alerter-secret` and the networks
`observability-net` (from Prometheus) and `tg-alerter-net` (to `tg-alerter`), both provisioned by
`infra-ansible`. The Grafana secret inputs are root-owned files in `/etc/uye-deploy/secrets/` named
`grafana-admin-password`, `grafana-secret-key`, `grafana-oauth-client-secret` and
`grafana-tg-alerter-secret`. Keycloak must be
installed first (`playbooks/keycloak.yml`). The production `observability-net` and
`observability-ingest` subnets are `172.22.0.0/26` and `172.22.0.64/26`, respectively.

## Alerting

Both paths end at `http://tg-alerter:8000`, so on the server Grafana and Alertmanager must share a
Docker network (`tg-alerter-net`) with `tg-alerter`. The local stack has no `tg-alerter`.

### Prometheus rules

`docker/prometheus/rules/` holds the rules. Prometheus sends their alerts to Alertmanager
(`docker/alertmanager/alertmanager.yml`), which posts them to `/grafana`, grouped by `alertname`,
with resolve messages and a repeat every 4 hours. A `dashboard_url` annotation becomes a link in the
message.

The `Watchdog` rule always fires. Alertmanager posts it to `/heartbeat` about every 5 minutes, and
`tg-alerter` answers 200 only when Telegram is reachable and it has pinged an external monitor, else
503. The monitor reports the missing pings when Prometheus, Alertmanager, `tg-alerter`, the way to
Telegram or the whole server is down.

### Grafana-managed rules

`docker/grafana/provisioning/alerting/` holds the rules (folders `uyecast` and `uyecat`), one webhook contact point
and the notification policy. Grafana posts them to `/grafana` itself.

| Alert | Fires when | Severity |
|---|---|---|
| `TomorrowNotReady` | tomorrow is incomplete after 09:00 UTC, for 15 minutes | warning |
| `TomorrowStillNotReady` | the same after 18:00 UTC | critical |
| `OutboxStuck` | the oldest outbox message is over 5 minutes old, for 5 minutes | warning |
| `BrokerDisconnected` | uyecast has no broker connection, for 10 minutes | warning |
| `ServiceDown` | `uyecast` or `uyeradio` has no healthy scrape target, for 5 minutes | critical |
| `ServiceDown` (`uyecat`) | the job `uyecat` or `uyecat-worker` has no healthy scrape target, for 5 minutes | critical |
| `WorkerHung` | the uyecat worker has shown no sign of life for 5 minutes, for 2 minutes more | critical |
| `CatalogNotBuilt` | the catalog builds of uyecat have failed for 48 hours | warning |

`ServiceDown` fires only for a service that reported within the last 30 days: nothing is sent
before the first deployment, and a removed service stops alerting after 30 days. The other rules
keep their last state while their metric is missing. No rule watches `tg-alerter` itself, as it could
not deliver that alert; the Watchdog heartbeat covers it.

### Webhook secret

The webhook secret is `GRAFANA_TG_ALERTER_SECRET` (`make init` creates it), passed to Grafana and
Alertmanager as the file `/run/secrets/grafana_tg_alerter_secret`. `tg-alerter` needs the same value
as `TG_ALERTER_WEBHOOK_SECRET`. Without the secret Grafana starts with a placeholder from the image;
Alertmanager starts too, and its notifications fail until the file exists.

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
