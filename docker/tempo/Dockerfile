# Wrapper around upstream Tempo: bakes in the config (no host bind mounts under the deployer) and
# carries this repository's cosign signature. See docker/prometheus/Dockerfile.
FROM docker.io/grafana/tempo:3.1.0@sha256:3076b8dcdfb32fd6bc5ccef85e7b7313e6199b9cb84366257fc17ecb696db5fd

LABEL org.opencontainers.image.source="https://github.com/uye-ltd/infra-observability" \
      org.opencontainers.image.title="uye-tempo" \
      org.opencontainers.image.description="Tempo trace store for UYE infra, deployed via infra-runner"

COPY tempo.yml /etc/tempo/tempo.yml

CMD ["-config.file=/etc/tempo/tempo.yml"]
