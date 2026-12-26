# Wrapper around upstream Alertmanager: bakes in the config (no host bind mounts) and
# gets signed by this repository's CI so the infra-ansible executor will run it.
FROM docker.io/prom/alertmanager:v0.35.1@sha256:4e3d029e69c7f61dd53a2b31a3dc427a2b81736cffca185c0854075e07969e36

LABEL org.opencontainers.image.source="https://github.com/uye-ltd/infra-observability" \
      org.opencontainers.image.title="uye-alertmanager" \
      org.opencontainers.image.description="Alertmanager for UYE infra, deployed by the infra-ansible executor"

COPY alertmanager.yml /etc/alertmanager/alertmanager.yml

# A single instance: clustering is off. The /alertmanager volume keeps silences and the
# notification log, so a restart does not send everything again.
CMD ["--config.file=/etc/alertmanager/alertmanager.yml", \
     "--storage.path=/alertmanager", \
     "--cluster.listen-address="]
