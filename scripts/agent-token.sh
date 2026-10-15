#!/usr/bin/env bash
# Issue a read-only Grafana token for one agent and print it on stdout.
#
# Each agent gets its own Viewer service account `agent-<name>`, so its queries are attributable
# in Grafana and it can be revoked alone (Administration → Service accounts). The token is used
# both for the Grafana HTTP API and as X-Grafana-Service-Account-Token for the MCP endpoint.
# It is printed once and never stored on the server.
#
# Usage: scripts/agent-token.sh <name>            (TOKEN_TTL_DAYS=90 by default, 0 = no expiry)
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
name="${1:-}"
[[ "$name" =~ ^[a-z][a-z0-9-]{0,38}[a-z0-9]$ ]] || {
  echo 'usage: agent-token.sh <name>   (kebab-case, 2-40 characters)' >&2; exit 2;
}
ttl_days="${TOKEN_TTL_DAYS:-90}"
[[ "$ttl_days" =~ ^[0-9]{1,4}$ ]] || { echo 'TOKEN_TTL_DAYS must be a whole number of days' >&2; exit 2; }
grafana_url="${GRAFANA_URL:-http://127.0.0.1:${GRAFANA_PORT:-3000}}"
env_file="${OBSERVABILITY_ENV_FILE:-$root/docker/.env}"

# shellcheck source=scripts/lib/secrets.sh
. "$root/scripts/lib/secrets.sh"
load_passwords "$env_file" GRAFANA_ADMIN_PASSWORD

# curl reads the credentials from stdin (--config -), so they never appear in argv.
api() {
  local method="$1" path="$2" body="${3:-}"
  local args=(--silent --show-error --fail-with-body --config - -X "$method"
    -H 'Content-Type: application/json' "$grafana_url$path")
  [ -z "$body" ] || args+=(--data "$body")
  printf 'user = "admin:%s"\n' "${PASSWORDS[GRAFANA_ADMIN_PASSWORD]}" | curl "${args[@]}"
}

account="agent-$name"
found="$(api GET "/api/serviceaccounts/search?perpage=10&query=$account")"
id="$(jq -er --arg n "$account" '[.serviceAccounts[] | select(.name == $n) | .id] | if length == 1 then .[0] else empty end' <<< "$found" || true)"
if [ -z "$id" ]; then
  created="$(api POST /api/serviceaccounts "$(jq -nc --arg n "$account" '{name: $n, role: "Viewer", isDisabled: false}')")"
  id="$(jq -er .id <<< "$created")"
fi
role="$(api GET "/api/serviceaccounts/$id" | jq -er .role)"
[ "$role" = Viewer ] || { echo "$account has role $role, expected Viewer; refusing to issue a token" >&2; exit 1; }

token_name="$name-$(date -u +%Y%m%dT%H%M%SZ)-$(od -An -N3 -tx1 /dev/urandom | tr -d ' \n')"
body="$(jq -nc --arg n "$token_name" --argjson d "$ttl_days" \
  '{name: $n} + (if $d > 0 then {secondsToLive: ($d * 86400)} else {} end)')"
api POST "/api/serviceaccounts/$id/tokens" "$body" | jq -er .key
