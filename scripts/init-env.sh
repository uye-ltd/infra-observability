#!/usr/bin/env bash
# Create docker/.env from docker/.env.example with fresh secrets. An existing file is kept:
# GRAFANA_SECRET_KEY must not change after Grafana's first start.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
env_file="${OBSERVABILITY_ENV_FILE:-$root/docker/.env}"

umask 077
if [ ! -f "$env_file" ]; then
  tmp="$(mktemp "$env_file.XXXXXX")"
  trap 'rm -f "$tmp"' EXIT
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      GRAFANA_ADMIN_PASSWORD=|GRAFANA_SECRET_KEY=|GRAFANA_OAUTH_CLIENT_SECRET=) printf '%s%s\n' "$line" "$(openssl rand -hex 32)" ;;
      *) printf '%s\n' "$line" ;;
    esac
  done < "$root/docker/.env.example" > "$tmp"
  chmod 0600 "$tmp"
  mv "$tmp" "$env_file"
  trap - EXIT
elif ! grep -q '^GRAFANA_OAUTH_CLIENT_SECRET=' "$env_file"; then
  # Files created before Keycloak login lack this key.
  printf 'GRAFANA_OAUTH_CLIENT_SECRET=%s\n' "$(openssl rand -hex 32)" >> "$env_file"
fi
# shellcheck source=scripts/lib/secrets.sh
. "$root/scripts/lib/secrets.sh"
load_passwords "$env_file" GRAFANA_ADMIN_PASSWORD GRAFANA_SECRET_KEY GRAFANA_OAUTH_CLIENT_SECRET
