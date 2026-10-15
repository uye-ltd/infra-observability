# Wrapper around upstream Prometheus.
#
# The infra-runner deployer only runs images signed by this repository's CI workflow, and the
# deployer-managed service cannot bind-mount configuration from the host. The config and rules
# therefore travel as image layers: edit them, push to main, and the deployer rolls them out.
#
# The registry is spelled out because Buildah does not resolve short names outside its alias table.
FROM docker.io/prom/prometheus:v3.15.0@sha256:efd719c99d83b060d9daefdcf00360461adf279f45ef5391f8d111892118753e

LABEL org.opencontainers.image.source="https://github.com/uye-ltd/infra-observability" \
      org.opencontainers.image.title="uye-prometheus" \
      org.opencontainers.image.description="Prometheus metrics store for UYE infra, deployed via infra-runner"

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
