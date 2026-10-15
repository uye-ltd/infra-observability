# Wrapper around upstream Loki: bakes in the config (no host bind mounts under the deployer) and
# carries this repository's cosign signature. See docker/prometheus/Dockerfile.
FROM docker.io/library/busybox:1.37.0-musl@sha256:5cec3fc171c87218698e85a52af7087de727372aae264a787b8112901a5b0092 AS busybox

FROM docker.io/grafana/loki:3.7.8@sha256:1107dd5274e0ada47e42472b7a7e71f3b2a2fe878878108f3e2f9e51528f0193

LABEL org.opencontainers.image.source="https://github.com/uye-ltd/infra-observability" \
      org.opencontainers.image.title="uye-loki" \
      org.opencontainers.image.description="Loki log store for UYE infra, deployed via infra-runner"

# The upstream image is distroless. A static busybox gives the Compose healthcheck an HTTP client;
# it is the only addition and is pinned by digest.
COPY --from=busybox /bin/busybox /bin/busybox
COPY loki.yml /etc/loki/loki.yml

CMD ["-config.file=/etc/loki/loki.yml"]
