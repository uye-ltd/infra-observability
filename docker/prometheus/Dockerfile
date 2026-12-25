# Wrapper around upstream Prometheus.
#
# The infra-ansible executor only runs images signed by this repository's CI workflow, and
# services cannot bind-mount configuration from the host. The config and rules therefore travel
# as image layers: edit them, push to main, and the executor rolls them out.
#
# The registry is spelled out so the base image resolves identically on every builder.
FROM docker.io/prom/prometheus:v3.17.0@sha256:a6f2ddb4d32d78318cb4b13444db5bc15121785be19b74599ae1067a9a20761c

LABEL org.opencontainers.image.source="https://github.com/uye-ltd/infra-observability" \
      org.opencontainers.image.title="uye-prometheus" \
      org.opencontainers.image.description="Prometheus metrics store for UYE infra, deployed by the infra-ansible executor"

COPY prometheus.yml /etc/prometheus/prometheus.yml
COPY rules/ /etc/prometheus/rules/

# Prometheus receives pushed samples (remote_write from alloy-node and Tempo's metrics-generator,
# OTLP from alloy-gateway). The admin and lifecycle APIs stay disabled.
CMD ["--config.file=/etc/prometheus/prometheus.yml", \
     "--storage.tsdb.path=/prometheus", \
     "--storage.tsdb.retention.time=30d", \
     "--storage.tsdb.retention.size=20GB", \
     "--web.enable-remote-write-receiver", \
     "--web.enable-otlp-receiver", \
     "--enable-feature=exemplar-storage"]
