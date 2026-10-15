#!/usr/bin/env bash
# Blocking post-update hook: wait until the updated backend service is healthy.
# The deployer passes PLUGIN_NAME, which equals the Compose service name in every descriptor here.
set -euo pipefail

service="${1:-${PLUGIN_NAME:-}}"
case "$service" in
  prometheus|loki|tempo|grafana|grafana-mcp) ;;
  *) echo "unknown infra-observability service: '$service'" >&2; exit 2 ;;
esac
timeout="${WAIT_HEALTHY_TIMEOUT:-180}"
[[ "$timeout" =~ ^[0-9]+$ ]] || { echo 'WAIT_HEALTHY_TIMEOUT must be a whole number of seconds' >&2; exit 2; }

# Overridable only for tests; the deployer runs hooks with an empty environment.
project="${OBSERVABILITY_PROJECT:-infra-observability}"

deadline=$((SECONDS + timeout))
while (( SECONDS < deadline )); do
  ids="$(docker ps --filter status=running \
    --filter "label=com.docker.compose.project=$project" \
    --filter "label=com.docker.compose.service=$service" --format '{{.ID}}')"
  if [[ -n "$ids" && "$ids" != *$'\n'* ]]; then
    state="$(docker inspect "$ids" --format '{{.State.Health.Status}}')"
    if [ "$state" = healthy ]; then exit 0; fi
  fi
  sleep 3
done
echo "$service did not become healthy within $timeout seconds" >&2
exit 1
