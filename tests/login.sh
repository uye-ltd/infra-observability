#!/usr/bin/env bash
# Grafana login through the published Keycloak images: role mapping, refusals, account linking,
# logout, token refresh and the local admin without Keycloak. Keycloak's own local stack and test
# browser come from infra-keycloak at a fixed commit; KEYCLOAK_SRC=<checkout> uses a local one.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"

keycloak_commit=4cd53efb218602f31fba1e879cbe7ca09bd496a4
keycloak_image=ghcr.io/uye-ltd/keycloak@sha256:e82841d0b1be1f75be1f1aaca62015785a3cef378f33b401526e691b3f77a2da
config_image=ghcr.io/uye-ltd/keycloak-config@sha256:1d6ef5f5478149bb0ba251ddef19e222dcfd1b35ffeccc661fc36ea431d2e688

run_id="${GITHUB_RUN_ID:-$$}"
project="infra-observability-login-$run_id" sso_project="keycloak-login-$run_id"
tmp="$(mktemp -d)"
step() { printf '\n== %s\n' "$*"; }
fail() { echo "FAIL: $*" >&2; exit 1; }

export AUTH_NET="$project-auth"
export KEYCLOAK_IMAGE="${TEST_KEYCLOAK_IMAGE:-$keycloak_image}" KEYCLOAK_CONFIG_IMAGE="${TEST_KEYCLOAK_CONFIG_IMAGE:-$config_image}"
export KEYCLOAK_PORT="${TEST_KEYCLOAK_PORT:-18116}" MAILPIT_PORT="${TEST_MAILPIT_PORT:-18125}"
export KC_HOSTNAME=https://auth.uye.rocks WEBAUTHN_RP_ID=uye.rocks KC_BOOTSTRAP_ADMIN_CLIENT_ID=uye-bootstrap
export LOGIN_THEME=keycloak.v2  # the test browser reads plain HTML forms, our themes need JavaScript
for name in KC_DB_PASSWORD KC_BOOTSTRAP_ADMIN_CLIENT_SECRET UYE_CONFIG_CLIENT_SECRET GRAFANA_CLIENT_SECRET \
  LEXIKON_CLIENT_SECRET GRAFANA_ADMIN_PASSWORD GRAFANA_SECRET_KEY GRAFANA_TG_ALERTER_SECRET; do
  export "$name=$(openssl rand -hex 32)"
done
export GRAFANA_OAUTH_CLIENT_SECRET="$GRAFANA_CLIENT_SECRET" GRAFANA_OAUTH_ENABLED=true GRAFANA_TAG="login-$run_id"
export GRAFANA_PORT="${TEST_GRAFANA_PORT:-53100}" OBSERVABILITY_NET="$project-net" OBSERVABILITY_INGEST_NET="$project-ingest"
export OBSERVABILITY_SUBNET="${TEST_SUBNET:-10.250.1.0/26}" OBSERVABILITY_INGEST_SUBNET="${TEST_INGEST_SUBNET:-10.250.1.64/26}"

keycloak_src="${KEYCLOAK_SRC:-$tmp/infra-keycloak}"
sso() { docker compose --env-file /dev/null -p "$sso_project" -f "$keycloak_src/docker/docker-compose.yml" "$@"; }
grafana() {
  docker compose --env-file /dev/null -p "$project" -f "$root/docker/docker-compose.yml" -f "$root/tests/login.compose.yml" "$@"
}
check() { PYTHONPATH="$keycloak_src/tests" PYTHONDONTWRITEBYTECODE=1 python3 "$root/tests/login.py" "$@"; }

# shellcheck disable=SC2317,SC2329  # called by the trap
cleanup() {
  local status=$?
  if [ "$status" -ne 0 ]; then
    [ ! -s "$tmp/job.log" ] || tail -n 20 "$tmp/job.log"
    grafana logs --no-color --no-log-prefix grafana 2>/dev/null | grep -E '"level":"(warn|error)"' | grep -v migrator | tail -n 15 | cut -c1-500 || true
  fi
  grafana down -v --remove-orphans >/dev/null 2>&1 || true
  sso --profile job down -v --remove-orphans >/dev/null 2>&1 || true
  docker network rm "$AUTH_NET" >/dev/null 2>&1 || true
  docker rmi "ghcr.io/uye-ltd/grafana:$GRAFANA_TAG" >/dev/null 2>&1 || true
  rm -rf "$tmp"
  exit "$status"
}
trap cleanup EXIT

step 'Keycloak from the published images'
if [ -z "${KEYCLOAK_SRC:-}" ]; then
  git init -q "$keycloak_src"
  git -C "$keycloak_src" fetch -q --depth 1 https://github.com/uye-ltd/infra-keycloak.git "$keycloak_commit"
  git -C "$keycloak_src" checkout -q FETCH_HEAD
fi
for image in "$KEYCLOAK_IMAGE" "$KEYCLOAK_CONFIG_IMAGE"; do
  docker image inspect "$image" >/dev/null 2>&1 || docker pull -q "$image" >/dev/null
done
docker network create --internal "$AUTH_NET" >/dev/null
sso up -d --wait --wait-timeout 300 keycloak >/dev/null 2>&1 || fail 'Keycloak did not start'
docker network connect --alias keycloak "$AUTH_NET" "$(sso ps -q keycloak)"
sso run --rm -T config bootstrap > "$tmp/job.log" 2>&1 || fail 'the realm configuration job failed'

step 'Grafana with the baked configuration'
grafana build -q grafana
grafana up -d --no-deps --wait grafana >/dev/null 2>&1 || fail 'Grafana did not become healthy'

step 'logins'
check login

step 'Keycloak stopped'
sso stop keycloak >/dev/null 2>&1
check without-keycloak

grafana logs --no-color --no-log-prefix grafana > "$tmp/grafana.log" 2>&1
for name in GRAFANA_CLIENT_SECRET GRAFANA_ADMIN_PASSWORD GRAFANA_SECRET_KEY; do
  if grep -qF "${!name}" "$tmp/grafana.log"; then fail "$name is in Grafana's log"; fi
done
if grep -qE '[?&]code=|id_token_hint=|eyJ[A-Za-z0-9_-]{20}' "$tmp/grafana.log"; then fail "a code or token is in Grafana's log"; fi
echo '  ok: no secret, code or token in the Grafana log'

echo
echo 'Keycloak login checks passed'
