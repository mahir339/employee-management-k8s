#!/usr/bin/env bash
# Build app images and side-load them into the kind nodes (no registry needed).
# usage: scripts/build-images.sh [version]     (default 1.0.0)
set -euo pipefail
source "$(dirname "$0")/env.sh"
VER="${1:-1.0.0}"

docker build --build-arg APP_VERSION="$VER" -t "employee-backend:$VER" "$ROOT/backend"
docker build -t "employee-frontend:$VER" -f "$ROOT/frontend/Dockerfile" "$ROOT"

if kind get clusters | grep -qx "$CLUSTER"; then
  "$ROOT/scripts/load-images.sh" "employee-backend:$VER" "employee-frontend:$VER"
fi
