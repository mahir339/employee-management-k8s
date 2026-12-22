#!/usr/bin/env bash
# Side-load local images into every kind node.
# `kind load docker-image` fails on images whose index lists attestation /
# other-platform manifests ("content digest ... not found"), so stream
# `docker save` into containerd for the local platform only.
# usage: scripts/load-images.sh img:tag [img:tag ...]
set -euo pipefail
source "$(dirname "$0")/env.sh"
for img in "$@"; do
  for node in $(kind get nodes --name "$CLUSTER"); do
    docker save --platform linux/amd64 "$img" | docker exec -i "$node" ctr -n k8s.io images import --snapshotter=overlayfs - >/dev/null
    echo "loaded $img -> $node"
  done
done
