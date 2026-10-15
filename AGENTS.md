# AGENTS.md

## Commits

After each sufficiently large, meaningful change, stop and give the user a ready-to-use commit
message. Never run `git commit`; the user commits manually.

## Ownership

The observability backend for the single UYE server: storage, queries, UI and the agent API.

- **This repo:** Prometheus (metrics), Loki (logs), Tempo 3 (traces), Grafana (UI, alert list,
  HTTP API) and mcp-grafana (agent MCP endpoint). It owns retention, data sources, dashboards,
  alert rules, Grafana authentication, and the networks `observability-net` and
  `observability-ingest`.
- **infra-telemetry:** every collector. Alloy agents push into this backend; nothing here
  scrapes host or application targets. The only scrape targets in `prometheus.yml` are the
  backend's own components.
- **infra-edge:** VPN-only sites for Grafana and MCP. **infra-ansible:** server registration.

The interface between collector and backend is standard protocols only: Prometheus remote_write
and OTLP, Loki push and OTLP, Tempo OTLP. Alert rules and dashboards depend on infra-telemetry's
label contract (`job="node"`, `job="docker-stats"`, `job="blackbox"` with `probe`, `job="alloy"`),
documented in `docker/prometheus/rules/infra.yml` and infra-telemetry's
`docs/telemetry-contract.md`. Change both repos together.

## Delivery

CI never deploys. On `main`, self-hosted infra-runner jobs build five images with Buildah, push
SHA tags and cosign-sign their digests. `promote` verifies all five signatures before moving any
`latest`. infra-runner's pull-based deployer verifies the exact signing identity
(`infra-observability/.github/workflows/ci.yml@refs/heads/main`) and deploys one service per
descriptor.

`deploy/<service>.plugin` is mounted as `/plugins/2N-<service>.plugin`: after infra-postgres
(00, 10) and before infra-telemetry (30+), which pushes into this backend. Every descriptor has a
blocking `on_update` hook, `scripts/wait-healthy.sh`, which uses the deployer-provided
`PLUGIN_NAME` as the Compose service name.

The deployer updates images, not the server checkout. A fast-forward-only cron updates
`/home/ghrunner/infra-observability`. Compose, descriptors and hooks are read from that checkout,
so protect `main` with required CI checks.

## Secrets

Secrets are files inside containers, never environment variables. The server-only
`docker/.env` holds `GRAFANA_ADMIN_PASSWORD` and `GRAFANA_SECRET_KEY` (64 lowercase hex
characters each, created by `scripts/init-env.sh`). Compose's environment-sourced secrets copy
them to `/run/secrets/*` (uid 472, mode 0400), and Grafana reads them through `GF_*__FILE`.
`scripts/lib/secrets.sh` parses only the requested keys, never sources `.env`, and requires
mode 0600 or 0640. On the server, Ansible sets 0640 with a group whose numeric GID the deployer
gets through `group_add` (`OBSERVABILITY_SECRETS_GID`).

- `GRAFANA_ADMIN_PASSWORD` seeds an empty `grafana-data` volume only. Changing `.env` later does
  not rotate the live password.
- `GRAFANA_SECRET_KEY` encrypts Grafana's stored secrets. Never change it after the first start.
- Agents get per-agent Viewer service-account tokens from `scripts/agent-token.sh <name>`
  (`agent-<name>`, 90-day TTL by default). The token is printed once and never stored on the
  server. curl receives admin credentials on stdin (`--config -`), never in argv.
- mcp-grafana holds no Grafana credential. In streamable-http mode it forwards each request's
  `X-Grafana-Service-Account-Token`, so Grafana authorizes every tool call. It runs with
  `--disable-write` and a `Host` allowlist. Its startup log has a "no caller authentication"
  security error by design: caller authentication is the Grafana token, behind VPN-only edge.

## Compose constraints

- No host bind mounts. Configuration is baked into the five wrapper images. State lives in named
  volumes (`prometheus-data`, `loki-data`, `tempo-data`, `grafana-data`) with no backups, since
  telemetry is disposable. Dashboards and data sources are code; only users, service accounts
  and preferences live in `grafana-data`.
- Every published port binds to 127.0.0.1: Prometheus `9090` and Loki `3100` for the host-network
  alloy-node, Grafana `3000` and MCP `8000` for the edge. Tempo publishes nothing.
- `observability-ingest` is `internal: true` and contains only Prometheus, Loki and Tempo.
  infra-telemetry's alloy-gateway joins it as an external network. Grafana and MCP are only on
  `observability-net`.
- Subnets are explicit in `172.21.0.0/26` and `172.21.0.64/26`. The server's default pool is
  infra-runner's egress-restricted `10.89.0.0/16`, and infra-runner uses `172.20.0.0/16`.
  infra-telemetry uses `172.21.1.0/24` and above.
- Services have `cap_drop: ALL`, `no-new-privileges`, a memory limit, capped json-file logs and
  a healthcheck. All except Grafana run with a read-only root filesystem: Compose must write
  environment-sourced secrets into Grafana's filesystem. Loki and mcp-grafana are distroless, so
  their wrappers add a digest-pinned static busybox for healthchecks only.
- Optional variables have defaults, so `compose config` works without `.env`.
- Base images are pinned by tag and digest; Buildah needs fully qualified `docker.io/...` names.

## Versions and config notes

- **Tempo 3** removed ingesters and the compactor block. Single-binary mode pushes to the
  live-store and metrics-generator without Kafka. Retention lives under
  `backend_scheduler`/`backend_worker`. The metrics-generator writes span metrics and service
  graphs to Prometheus with exemplars.
- **Prometheus** receives `remote_write` and OTLP (`--web.enable-remote-write-receiver`,
  `--web.enable-otlp-receiver`, out-of-order window 30m). Retention is 30 days or 20 GB.
- **Loki** retention is 30 days via the compactor; structured metadata is enabled for OTLP.
- Data source UIDs `prometheus`, `loki` and `tempo` are fixed: dashboards, agents and the MCP
  tools address them by UID.

## Checks and local commands

```bash
make test-config     # tests/config.sh, validate-configs.sh, promote-images.sh
make lint            # shellcheck, hadolint, actionlint, zizmor (digest-pinned images)
make test-stack      # builds all images; full round-trip through a socket proxy (~2 min)
make init && make build && make up   # local stack; never `make build` on the server
make agent-token NAME=claude
```

- `tests/config.sh` mutates nothing. It checks Compose invariants (no bind mounts, loopback-only
  ports, secrets as files, hardening), descriptors against Compose and the overlay, the secret
  parser's failure paths, and dashboard data source references.
- `tests/validate-configs.sh` runs `promtool check config`, `promtool test rules` against
  `docker/prometheus/tests/infra.test.yml`, `loki -verify-config` and
  `tempo -config.verify=true`, each from the same base image the wrapper uses. Every alert rule
  has a unit test.
- `tests/stack.sh` checks deployer-style startup, secret and bind-mount leaks, Viewer token
  scope, OTLP round trips for all three signals, Tempo span metrics, ingest network isolation,
  and MCP with and without a token.
- Dashboards: edit in the UI, export the JSON into `docker/grafana/dashboards/<folder>/`, keep
  `"id": null` and `"editable": false`, and reference data sources by fixed UID.
