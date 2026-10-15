#!/usr/bin/env bash
# Prepare a fresh server checkout and its server-only docker/.env. infra-runner performs the
# verified initial deploy; this script never builds or pulls images.
set -euo pipefail

repo=https://github.com/uye-ltd/infra-observability.git
install_dir="${INSTALL_DIR:-$HOME/infra-observability}"
for tool in git openssl docker python3; do
  command -v "$tool" >/dev/null || { echo "$tool is required" >&2; exit 1; }
done
docker compose version >/dev/null

if [ -d "$install_dir/.git" ]; then
  git -C "$install_dir" pull --ff-only origin main
else
  git clone "$repo" "$install_dir"
fi
cd "$install_dir"

scripts/init-env.sh
docker compose -f docker/docker-compose.yml config --quiet

cat <<EOF
Checkout and server-only docker/.env are ready at $install_dir.
In infra-runner/.env, append ../infra-observability/deploy/docker-compose.infra-runner.yml to
COMPOSE_FILE and set OBSERVABILITY_COMPOSE_DIR=$install_dir and OBSERVABILITY_SECRETS_GID to the
numeric group that may read docker/.env. Then run 'docker compose up -d --no-deps deployer' in
infra-runner. The deployer verifies all five signed images before starting them.
Issue agent tokens with scripts/agent-token.sh <name> once Grafana is healthy.
EOF
