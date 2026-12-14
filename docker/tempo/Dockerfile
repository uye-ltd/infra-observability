# Wrapper around upstream Tempo: bakes in the config (no host bind mounts) and
# carries this repository's cosign signature. See docker/prometheus/Dockerfile.
FROM docker.io/grafana/tempo:3.1.2@sha256:9864b014568ad47fb5e8aab0a7b177c93fd4c0de73d80b2d7375a17cf0b0a731

LABEL org.opencontainers.image.source="https://github.com/uye-ltd/infra-observability" \
      org.opencontainers.image.title="uye-tempo" \
      org.opencontainers.image.description="Tempo trace store for UYE infra, deployed by the infra-ansible executor"

COPY tempo.yml /etc/tempo/tempo.yml

CMD ["-config.file=/etc/tempo/tempo.yml"]
