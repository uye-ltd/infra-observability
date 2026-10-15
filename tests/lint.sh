#!/usr/bin/env bash
# Static linters, run from digest-pinned images so local and CI results match.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

shellcheck=docker.io/koalaman/shellcheck:v0.11.0@sha256:61862eba1fcf09a484ebcc6feea46f1782532571a34ed51fedf90dd25f925a8d
hadolint=docker.io/hadolint/hadolint:v2.14.0@sha256:27086352fd5e1907ea2b934eb1023f217c5ae087992eb59fde121dce9c9ff21e
actionlint=docker.io/rhysd/actionlint:1.7.12@sha256:b1934ee5f1c509618f2508e6eb47ee0d3520686341fec936f3b79331f9315667
zizmor=ghcr.io/zizmorcore/zizmor:1.30.1@sha256:a2eb396d886c053073405c7a980f2139ba2248ec172243cfa3841e57196e8101

run() { docker run --rm --network none -v "$root:/repo:ro" -w /repo "$@"; }

run "$shellcheck" -x scripts/*.sh scripts/lib/*.sh tests/*.sh
for dockerfile in "$root"/docker/*/Dockerfile; do
  docker run --rm --network none -i "$hadolint" hadolint - < "$dockerfile"
done
run --entrypoint /usr/local/bin/actionlint "$actionlint" -no-color
# zizmor's online audits need a GitHub token; the offline audits cover template injection,
# credential persistence, permissions and unpinned actions.
run "$zizmor" --offline --min-severity low .github/workflows
echo 'shellcheck, hadolint, actionlint and zizmor passed'
