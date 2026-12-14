#!/usr/bin/env bash
# The local OCI registry for this checkout: images, charts and the releases
# bundle built here (scripts/releases-local.sh). The host pushes to
# localhost:5001; the cluster pulls from kind-registry:5000 on the kind network.
#
#   registry.sh up              start the registry and join it to the kind network
#   registry.sh nodes [cluster] tell each node's containerd it is plain HTTP
set -euo pipefail
NAME=kind-registry
PORT="${REGISTRY_PORT:-5001}"
log() { echo "[$(date '+%H:%M:%S')] registry: $*"; }

case "${1:-up}" in
  up)
    if [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null || true)" != true ]; then
      docker rm -f "$NAME" >/dev/null 2>&1 || true
      docker run -d --restart=always -p "127.0.0.1:${PORT}:5000" --name "$NAME" registry:2 >/dev/null
      log "started $NAME on 127.0.0.1:${PORT}"
    fi
    # kind makes the network with the first cluster; make it first if need be.
    docker network inspect kind >/dev/null 2>&1 || docker network create kind >/dev/null
    if [ "$(docker inspect -f '{{json .NetworkSettings.Networks.kind}}' "$NAME")" = null ]; then
      docker network connect kind "$NAME"
    fi
    log "$NAME is on the kind network"
    ;;
  nodes)
    cluster="${2:-abox}"
    # Images are named localhost:5001/... (what the host pushes, and what
    # atelet rewrites with --localhost-registry-replacement); containerd on
    # the nodes maps the same name, and kind-registry:5000 itself, to the
    # registry over HTTP.
    for node in $(kind get nodes --name "$cluster"); do
      for host in "localhost:${PORT}" kind-registry:5000; do
        docker exec -i "$node" sh -c "mkdir -p '/etc/containerd/certs.d/$host' && cat > '/etc/containerd/certs.d/$host/hosts.toml'" <<'TOML'
server = "http://kind-registry:5000"
[host."http://kind-registry:5000"]
  capabilities = ["pull", "resolve"]
TOML
      done
    done
    log "nodes of $cluster pull localhost:${PORT} and kind-registry:5000 from the kind registry over HTTP"
    ;;
  *) echo "usage: $0 up | nodes [cluster]" >&2; exit 2 ;;
esac
