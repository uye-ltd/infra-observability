# Wrapper around grafana/mcp-grafana, the MCP endpoint for agents. It holds no Grafana credential:
# every agent sends its own Viewer service-account token in X-Grafana-Service-Account-Token, and
# Grafana authorizes each tool call. Revoke an agent by deleting its token in Grafana.
FROM docker.io/library/busybox:1.37.0-musl@sha256:5cec3fc171c87218698e85a52af7087de727372aae264a787b8112901a5b0092 AS busybox

FROM docker.io/grafana/mcp-grafana:2.0.2@sha256:78d208116ec52b09b44f0eca66892073b39aefcb64483c54d43255c8eab7e97a

LABEL org.opencontainers.image.source="https://github.com/uye-ltd/infra-observability" \
      org.opencontainers.image.title="uye-grafana-mcp" \
      org.opencontainers.image.description="Read-only Grafana MCP server for agents in UYE infra, deployed by the infra-ansible executor"

# The upstream image has no HTTP client; static busybox serves the Compose healthcheck only.
COPY --from=busybox /bin/busybox /bin/busybox

# Streamable HTTP is the only transport that forwards per-request Grafana tokens to tool calls.
# Write tools are disabled: agents read telemetry, they do not change Grafana.
# /healthz and /metrics use a side listener on :8081 that is not published on the host.
# The Host allowlist is set in docker-compose.yml, because it depends on the server's domain.
ENTRYPOINT ["/app/mcp-grafana", \
            "--transport", "streamable-http", \
            "--address", "0.0.0.0:8000", \
            "--healthz-address", "0.0.0.0:8081", \
            "--metrics", "--metrics-address", "0.0.0.0:8081", \
            "--disable-write", \
            "--usage-stats", "disabled"]
