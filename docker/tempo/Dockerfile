# Wrapper around upstream Tempo: bakes in the config (no host bind mounts) and
# carries this repository's cosign signature. See docker/prometheus/Dockerfile.
FROM docker.io/grafana/tempo:3.1.1@sha256:64e2fbd56d9c2b3412a4b430a58ea59e91a670b1e75f920a0c702213ad145044

LABEL org.opencontainers.image.source="https://github.com/uye-ltd/infra-observability" \
      org.opencontainers.image.title="uye-tempo" \
      org.opencontainers.image.description="Tempo trace store for UYE infra, deployed by the infra-ansible executor"

COPY tempo.yml /etc/tempo/tempo.yml

CMD ["-config.file=/etc/tempo/tempo.yml"]
