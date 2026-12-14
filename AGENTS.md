# AGENTS.md

## Commits

After each sufficiently large, meaningful change, stop and give the user a ready-to-use commit
message. Never run `git commit`; the user commits manually.

## Ownership

The observability backend for the single UYE server: storage, queries, UI and the agent API.

- **This repo:** Prometheus (metrics), Loki (logs), Tempo 3 (traces), Grafana (UI, alert list,
  HTTP API). It owns retention, data sources, dashboards, alert rules and Grafana authentication.
  The local Compose stack declares `observability-net` and `observability-ingest`.
- **infra-telemetry:** every collector. Alloy agents push into this backend; nothing here
  scrapes host or application targets. The only scrape targets in `prometheus.yml` are the
  backend's own components.
- **infra-edge:** Grafana ingress for LAN and WireGuard. **infra-ansible:** server deployment and networks.

The interface between collector and backend is standard protocols only: Prometheus remote_write
and OTLP, Loki push and OTLP, Tempo OTLP. Alert rules and dashboards depend on infra-telemetry's
label contract (`job="node"`, `job="docker-stats"`, `job="blackbox"` with `probe`, `job="alloy"`),
documented in `docker/prometheus/rules/infra.yml` and infra-telemetry's
`docs/telemetry-contract.md`. Change both repos together.

## Delivery

On `main`, GitHub-hosted jobs build four images with docker buildx, push SHA tags and cosign-sign
their digests. `promote` verifies all four signatures before moving any `latest`.

For server deployment, `playbooks/observability.yml` in infra-ansible installs the server Compose
manifests. The executor verifies the signing identity
(`infra-observability/.github/workflows/ci.yml@refs/heads/main`) and checks that each image's
`org.opencontainers.image.revision` label equals the commit SHA before deploying the four services.
Services start after infra-postgres and before infra-telemetry, which pushes into this backend.

For local development, `make init build up` uses this checkout's `docker/docker-compose.yml` and
`docker/.env`.

## Secrets

Grafana receives its admin password and secret key as files under `/run/secrets/` (UID 472,
mode 0400) and reads them through its `GF_*__FILE` settings.

- Locally, `scripts/init-env.sh` creates `docker/.env` with `GRAFANA_ADMIN_PASSWORD` and
  `GRAFANA_SECRET_KEY` (64 lowercase hex characters each).
- On `uye-home`, the executor reads `grafana-admin-password` and `grafana-secret-key` from
  root-owned files under `/etc/uye-deploy/secrets/`.

`scripts/lib/secrets.sh` parses the requested keys from a mode-0600 or mode-0640 file.

- `GRAFANA_ADMIN_PASSWORD` seeds an empty `grafana-data` volume only. Changing `.env` later does
  not rotate the live password.
- `GRAFANA_SECRET_KEY` encrypts Grafana's stored secrets. Never change it after the first start.
- Agents get per-agent Viewer service-account tokens from `scripts/agent-token.sh <name>`
  (`agent-<name>`, 90-day TTL by default). Agents use their token as a bearer credential
  for the Grafana HTTP API. The script prints the token once and passes the admin credentials
  to curl via stdin (`--config -`).

## Compose constraints

- No host bind mounts. Configuration is baked into the four wrapper images. State lives in named
  volumes (`prometheus-data`, `loki-data`, `tempo-data`, `grafana-data`) with no backups, since
  telemetry is disposable. Dashboards and data sources are code; only users, service accounts
  and preferences live in `grafana-data`.
- Every published port binds to 127.0.0.1: Prometheus `9090` and Loki `3100` for the host-network
  alloy-node, and Grafana `3000` for infra-edge. Tempo accepts traffic on its Docker networks.
- `observability-ingest` is `internal: true` and contains only Prometheus, Loki and Tempo.
  infra-telemetry's alloy-gateway joins it as an external network. Grafana joins `observability-net`.
- The local subnets for `observability-net` and `observability-ingest` default to `172.21.0.0/26`
  and `172.21.0.64/26`. Ansible sets them to `172.22.0.0/26` and `172.22.0.64/26` on `uye-home`.
- Services have `cap_drop: ALL`, `no-new-privileges`, a memory limit, capped json-file logs and
  a healthcheck. All except Grafana run with a read-only root filesystem: Compose must write
  environment-sourced secrets into Grafana's filesystem. The Loki wrapper adds a digest-pinned
  static BusyBox for its health check.
- Optional variables have defaults, so `compose config` works without `.env`.
- Base images are pinned by tag and digest; use fully qualified `docker.io/...` names.

## Versions and config notes

- **Tempo 3** removed ingesters and the compactor block. Single-binary mode pushes to the
  live-store and metrics-generator without Kafka. Retention lives under
  `backend_scheduler`/`backend_worker`. The metrics-generator writes span metrics and service
  graphs to Prometheus with exemplars.
- **Prometheus** receives `remote_write` and OTLP (`--web.enable-remote-write-receiver`,
  `--web.enable-otlp-receiver`, out-of-order window 30m). Retention is 30 days or 20 GB.
- **Loki** retention is 30 days via the compactor; structured metadata is enabled for OTLP.
- Dashboards and Grafana HTTP API clients reference the fixed data source UIDs `prometheus`,
  `loki` and `tempo`.

## Checks and local commands

```bash
make test-config     # tests/config.sh, validate-configs.sh, promote-images.sh
make lint            # shellcheck, hadolint, actionlint, zizmor (digest-pinned images)
make test-stack      # builds all images; full round-trip through a socket proxy (~2 min)
make init build up  # local Compose stack
make agent-token NAME=claude
```

- `tests/config.sh` mutates nothing. It checks Compose invariants (no bind mounts, loopback-only
  ports, secrets as files, hardening),
  the secret parser's failure paths, and dashboard data source references.
- `tests/validate-configs.sh` runs `promtool check config`, `promtool test rules` against
  `docker/prometheus/tests/infra.test.yml`, `loki -verify-config` and
  `tempo -config.verify=true`, each from the same base image the wrapper uses. Every alert rule
  has a unit test.
- `tests/stack.sh` checks startup through a restricted socket proxy, secret and bind-mount leaks, Viewer token
  scope, OTLP round trips for all three signals, Tempo span metrics, and ingest network isolation.
- Dashboards: edit in the UI, export the JSON into `docker/grafana/dashboards/<folder>/`, keep
  `"id": null` and `"editable": false`, and reference data sources by fixed UID.
