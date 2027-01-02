# Wrapper around upstream Grafana. Configuration, data sources and dashboards are code baked into
# the image (no host bind mounts); this repository's CI signs the result.
# Only users, service accounts and preferences live in the grafana-data volume.
FROM docker.io/grafana/grafana:13.4.1@sha256:5733544633c2af3000acf7cb689848aaa9a87f8562d15e3f27b3f0f1341263a7

LABEL org.opencontainers.image.source="https://github.com/uye-ltd/infra-observability" \
      org.opencontainers.image.title="uye-grafana" \
      org.opencontainers.image.description="Grafana UI and query API for UYE infra, deployed by the infra-ansible executor"

COPY grafana.ini /etc/grafana/grafana.ini
COPY provisioning/ /etc/grafana/provisioning/
COPY dashboards/ /etc/grafana/dashboards/
# Not a secret. The contact point reads this file, and Grafana does not start when it is missing;
# the Compose secret of the same name replaces it.
COPY --chown=472:0 tg-alerter-secret.placeholder /run/secrets/grafana_tg_alerter_secret
