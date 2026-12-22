#!/usr/bin/env bash
# Create Secret db-credentials with random passwords (or values you export first:
# MYSQL_ROOT_PASSWORD / DB_PASSWORD / REDIS_PASSWORD). Idempotent: an existing
# Secret is left alone. MySQL only reads these on FIRST init of its PVC, so
# don't regenerate the Secret while data-mysql-0 still exists.
set -euo pipefail
source "$(dirname "$0")/env.sh"

if kubectl -n "$NS" get secret db-credentials >/dev/null 2>&1; then
  echo "secret/db-credentials already exists - leaving it unchanged"
  exit 0
fi

gen() { head -c 32 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 24; }

kubectl -n "$NS" create secret generic db-credentials \
  --from-literal=MYSQL_ROOT_PASSWORD="${MYSQL_ROOT_PASSWORD:-$(gen)}" \
  --from-literal=DB_PASSWORD="${DB_PASSWORD:-$(gen)}" \
  --from-literal=REDIS_PASSWORD="${REDIS_PASSWORD:-$(gen)}"
