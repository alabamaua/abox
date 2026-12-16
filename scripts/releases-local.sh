#!/usr/bin/env bash
# Publish this checkout to the local registry (scripts/registry.sh), so the
# cluster runs this branch and not a CI artifact (make releases-local):
#   1. the alwayson image, built from $ALWAYSON_SRC (default ../alwayson-td,
#      the fork's feat/temporal-demo-apikey with --anthropic-api-key-file), as
#      localhost:5001/alwayson:<n>
#   2. alwayson/chart with that image's digest, as chart version 0.14.<n>
#      (releases/alwayson.yaml follows 0.14.x)
#   3. releases/ as the Flux artifact abox/releases-local:1.1.<n> (the
#      bootstrap's ResourceSetInputProvider follows the newest tag)
# <n> is the Unix time, so every run is newer than the last.
set -euo pipefail
cd "$(dirname "$0")/.."
ALWAYSON_SRC="${ALWAYSON_SRC:-../alwayson-td}"
REG=localhost:5001
n="$(date +%s)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
log() { echo "[$(date '+%H:%M:%S')] releases-local: $*"; }

for bin in docker helm flux; do
  command -v "$bin" >/dev/null || { echo "releases-local: $bin is required (brew install fluxcd/tap/flux for flux)" >&2; exit 1; }
done
grep -q anthropic-api-key-file "$ALWAYSON_SRC/internal/durable/options.go" 2>/dev/null \
  || { echo "releases-local: $ALWAYSON_SRC has no --anthropic-api-key-file (branch feat/temporal-demo-apikey)" >&2; exit 1; }
bash scripts/registry.sh up

if [ "${SKIP_IMAGE:-}" != 1 ]; then
  docker build --build-context alwayson="$ALWAYSON_SRC" -t "$REG/alwayson:$n" alwayson/image
  docker push "$REG/alwayson:$n" >/dev/null
  digest="$(docker buildx imagetools inspect "$REG/alwayson:$n" --format '{{json .Manifest.Digest}}' 2>/dev/null | tr -d '"')"
  [ -n "$digest" ] || digest="$(docker inspect --format '{{index .RepoDigests 0}}' "$REG/alwayson:$n" | sed 's/.*@//')"
  sed -i.bak "s|^  digest: sha256:.*|  digest: $digest|" alwayson/chart/values.yaml && rm -f alwayson/chart/values.yaml.bak
  log "image $REG/alwayson:$n ($digest)"
fi

helm package alwayson/chart --version "0.14.$n" --app-version "0.14.$n" -d "$tmp" >/dev/null
helm push "$tmp/alwayson-0.14.$n.tgz" "oci://$REG/charts" --plain-http >/dev/null
log "chart oci://$REG/charts/alwayson:0.14.$n"

flux push artifact "oci://$REG/abox/releases-local:1.1.$n" --path=releases \
  --source="$(git remote get-url origin 2>/dev/null || echo local)" \
  --revision="$(git rev-parse --abbrev-ref HEAD)@sha1:$(git rev-parse HEAD)" \
  --insecure-registry >/dev/null
log "bundle oci://$REG/abox/releases-local:1.1.$n (Flux picks it up within 5m; flux reconcile source oci releases -n flux-system to hurry)"
