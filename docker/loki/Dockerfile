# Wrapper around upstream Loki: bakes in the config (no host bind mounts) and
# carries this repository's cosign signature. See docker/prometheus/Dockerfile.
FROM docker.io/library/busybox:1.38.0-musl@sha256:d08c8fa1bd2ff48a2e28bab531d5076edf66eed42730a526557206210ebe529c AS busybox

FROM docker.io/grafana/loki:3.7.11@sha256:4c86f2ad5003304c8da84d29da2279b04eb999d716f8089c88e4fa4a44b0781e

LABEL org.opencontainers.image.source="https://github.com/uye-ltd/infra-observability" \
      org.opencontainers.image.title="uye-loki" \
      org.opencontainers.image.description="Loki log store for UYE infra, deployed by the infra-ansible executor"

# The upstream image is distroless. A static busybox gives the Compose healthcheck an HTTP client;
# it is the only addition and is pinned by digest.
COPY --from=busybox /bin/busybox /bin/busybox
COPY loki.yml /etc/loki/loki.yml

CMD ["-config.file=/etc/loki/loki.yml"]
