# Wrapper around upstream Grafana. Configuration, data sources and dashboards are code baked into
# the image (no host bind mounts); this repository's CI signs the result.
# Only users, service accounts and preferences live in the grafana-data volume.
FROM docker.io/grafana/grafana:13.2.4@sha256:dbbc38ea21103cefb50396340cd88afec779c7e070b0a7bf5a75b4ce46651d3f

LABEL org.opencontainers.image.source="https://github.com/uye-ltd/infra-observability" \
      org.opencontainers.image.title="uye-grafana" \
      org.opencontainers.image.description="Grafana UI and query API for UYE infra, deployed by the infra-ansible executor"

COPY grafana.ini /etc/grafana/grafana.ini
COPY provisioning/ /etc/grafana/provisioning/
COPY dashboards/ /etc/grafana/dashboards/
# Not a secret. The contact point reads this file, and Grafana does not start when it is missing;
# the Compose secret of the same name replaces it.
COPY --chown=472:0 tg-alerter-secret.placeholder /run/secrets/grafana_tg_alerter_secret
