#!/usr/bin/env bash
# Deployment invariants, secret parsing and dashboard checks. Needs the docker CLI for
# `compose config` (no daemon) and python3.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib/secrets.sh
. "$root/scripts/lib/secrets.sh"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# --- server .env parser: wrong mode, duplicates, malformed and missing values all fail closed.
secret="$(printf '%064d' 1)"
printf 'GRAFANA_ADMIN_PASSWORD=%s\nGRAFANA_SECRET_KEY=%s\n' "$secret" "$secret" > "$tmp/.env"
chmod 0600 "$tmp/.env"
load_passwords "$tmp/.env" GRAFANA_ADMIN_PASSWORD GRAFANA_SECRET_KEY
[ "${PASSWORDS[GRAFANA_ADMIN_PASSWORD]}" = "$secret" ]
chmod 0640 "$tmp/.env"
load_passwords "$tmp/.env" GRAFANA_ADMIN_PASSWORD
chmod 0644 "$tmp/.env"
if load_passwords "$tmp/.env" GRAFANA_ADMIN_PASSWORD 2>/dev/null; then echo 'world-readable .env accepted' >&2; exit 1; fi
chmod 0600 "$tmp/.env"
printf 'GRAFANA_ADMIN_PASSWORD=%s\n' "$secret" >> "$tmp/.env"
if load_passwords "$tmp/.env" GRAFANA_ADMIN_PASSWORD 2>/dev/null; then echo 'duplicate key accepted' >&2; exit 1; fi
printf 'GRAFANA_ADMIN_PASSWORD=admin\n' > "$tmp/.env"
if load_passwords "$tmp/.env" GRAFANA_ADMIN_PASSWORD 2>/dev/null; then echo 'weak secret accepted' >&2; exit 1; fi
if load_passwords "$tmp/.env" GRAFANA_SECRET_KEY 2>/dev/null; then echo 'missing key accepted' >&2; exit 1; fi

# --- agent-token.sh rejects bad names before touching Grafana.
for bad in '' Agent 'a b' '-x' 'x-' "$(printf 'a%.0s' {1..41})"; do
  if OBSERVABILITY_ENV_FILE=/nonexistent "$root/scripts/agent-token.sh" "$bad" 2>/dev/null; then
    echo "agent-token.sh accepted name '$bad'" >&2; exit 1
  fi
done

# --- Compose: the deployer's constraints, checked on the fully interpolated model.
docker compose --env-file /dev/null -f "$root/docker/docker-compose.yml" config --format json > "$tmp/compose.json"
# The overlay extends infra-runner's deployer service; check it against a stand-in base file.
printf 'services:\n  deployer:\n    image: deployer\n' > "$tmp/runner.yml"
overlay=(docker compose --env-file /dev/null --project-directory "$root" -f "$tmp/runner.yml" -f "$root/deploy/docker-compose.infra-runner.yml")
if "${overlay[@]}" config --format json >/dev/null 2>&1; then
  echo 'overlay must require OBSERVABILITY_* variables' >&2; exit 1
fi
OBSERVABILITY_SECRETS_GID=1001 OBSERVABILITY_COMPOSE_DIR=/home/ghrunner/infra-observability \
  "${overlay[@]}" config --format json > "$tmp/overlay.json"

python3 - "$root" "$tmp/compose.json" "$tmp/overlay.json" <<'PY'
import json, os, re, sys
root, compose, overlay = sys.argv[1], json.load(open(sys.argv[2])), json.load(open(sys.argv[3]))
services = compose["services"]
expected = {"prometheus", "loki", "tempo", "grafana", "grafana-mcp"}
assert set(services) == expected, sorted(services)

assert compose["secrets"]["grafana_admin_password"]["environment"] == "GRAFANA_ADMIN_PASSWORD"
assert compose["secrets"]["grafana_secret_key"]["environment"] == "GRAFANA_SECRET_KEY"

for name, s in services.items():
    assert s["image"] == f"ghcr.io/uye-ltd/{name}:latest", (name, s["image"])
    assert s["pull_policy"] == "never", name
    assert all(v["type"] != "bind" for v in s.get("volumes", [])), f"{name} has a host bind mount"
    assert s.get("cap_drop") == ["ALL"], name
    assert "no-new-privileges:true" in s.get("security_opt", []), name
    assert s.get("mem_limit"), name
    assert s.get("healthcheck", {}).get("test"), name
    assert not s.get("privileged") and not s.get("network_mode"), name
    for p in s.get("ports", []):
        assert p["host_ip"] == "127.0.0.1", f"{name} publishes {p} beyond loopback"
    # Secret values must never become environment variables.
    for key in s.get("environment") or {}:
        if re.search(r"PASSWORD|SECRET|TOKEN|KEY", key):
            assert key.endswith("__FILE"), f"{name}: {key} must point at a secret file"
    if name != "grafana":
        assert s.get("read_only") is True, f"{name} must keep a read-only root filesystem"

assert {s["target"] for s in services["grafana"]["secrets"]} == {"grafana_admin_password", "grafana_secret_key"}
assert all(s.get("mode") in (0o400, "0400", 256) for s in services["grafana"]["secrets"]), services["grafana"]["secrets"]
assert "ports" not in services["tempo"], "Tempo's OTLP ports must stay off the host"
assert set(services["grafana"]["networks"]) == {"observability"}, "Grafana must not join the ingest network"
assert set(services["grafana-mcp"]["networks"]) == {"observability"}
for name in ("prometheus", "loki", "tempo"):
    assert set(services[name]["networks"]) == {"observability", "ingest"}, name
assert compose["networks"]["ingest"]["internal"] is True
assert compose["networks"]["ingest"]["name"] == "observability-ingest"
for net in compose["networks"].values():
    subnet = net["ipam"]["config"][0]["subnet"]
    assert subnet.startswith("172.21.0."), f"{subnet} leaves the observability range"

# Descriptors: one image and service each, matching Compose and mounted by the overlay.
mounts = {v["target"]: v["source"] for v in overlay["services"]["deployer"]["volumes"]}
descriptors = sorted(f for f in os.listdir(f"{root}/deploy") if f.endswith(".plugin"))
assert len(descriptors) == len(expected)
for f in descriptors:
    kv = dict(re.findall(r"^([A-Z0-9_]+)=(.*)$", open(f"{root}/deploy/{f}").read(), re.M))
    name = kv["PLUGIN_NAME"]
    assert f == f"{name}.plugin" and name in expected, f
    assert kv["PLUGIN_COMPOSE_SERVICE"] == name
    assert kv["PLUGIN_COMPOSE_PROJECT"] == "infra-observability" == compose["name"]
    assert kv["PLUGIN_COMPOSE_DIR"] == "/workspace-observability/docker"
    assert kv["PLUGIN_IMAGE"] == "ghcr.io/${GITHUB_ORG}/" + name + ":latest"
    assert kv["PLUGIN_CERT_IDENTITY"].endswith("/infra-observability/.github/workflows/ci.yml@refs/heads/main")
    hook = os.path.normpath(os.path.join(f"{root}/docker", kv["PLUGIN_POST_DEPLOY_0_SCRIPT"]))
    assert os.access(hook, os.X_OK), hook
    targets = [t for t, src in mounts.items() if src.endswith(f"/deploy/{f}")]
    assert len(targets) == 1 and re.fullmatch(r"/plugins/2[0-9]-" + re.escape(name) + r"\.plugin", targets[0]), (f, targets)
assert mounts["/workspace-observability"] == "/home/ghrunner/infra-observability"

# Dashboards: valid JSON, unique UIDs, only provisioned data sources, not editable.
uids, ds_uids = set(), {"prometheus", "loki", "tempo", None, "-- Grafana --", "grafana"}
def datasources(node):
    if isinstance(node, dict):
        if isinstance(node.get("datasource"), dict):
            yield node["datasource"].get("uid")
        for v in node.values():
            yield from datasources(v)
    elif isinstance(node, list):
        for v in node:
            yield from datasources(v)
for dirpath, _, files in os.walk(f"{root}/docker/grafana/dashboards"):
    for f in files:
        assert f.endswith(".json"), f
        d = json.load(open(os.path.join(dirpath, f)))
        assert d["uid"] not in uids, d["uid"]
        uids.add(d["uid"])
        assert d.get("id") is None and d.get("editable") is False, f
        unknown = set(datasources(d)) - ds_uids
        assert not unknown, (f, unknown)
assert "uye-home" in uids
PY
echo 'secret, compose, descriptor and dashboard checks passed'
