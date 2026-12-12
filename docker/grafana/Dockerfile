# Wrapper around upstream Grafana. Configuration, data sources and dashboards are code baked into
# the image (no host bind mounts); this repository's CI signs the result.
# Only users, service accounts and preferences live in the grafana-data volume.
FROM docker.io/grafana/grafana:13.4.0@sha256:0dcf4655bb133fe9f477dadc16c89b28d3da234b4598221ea693c391ac0d68b2

LABEL org.opencontainers.image.source="https://github.com/uye-ltd/infra-observability" \
      org.opencontainers.image.title="uye-grafana" \
      org.opencontainers.image.description="Grafana UI and query API for UYE infra, deployed by the infra-ansible executor"

COPY grafana.ini /etc/grafana/grafana.ini
COPY provisioning/ /etc/grafana/provisioning/
COPY dashboards/ /etc/grafana/dashboards/
