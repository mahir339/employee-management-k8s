#!/usr/bin/env bash
# K-2/K-3/K-4/K-6: apply everything in dependency order
set -euo pipefail
source "$(dirname "$0")/env.sh"
B="$ROOT/k8s/base"

kubectl apply -f "$B/00-namespace.yaml" -f "$B/10-config.yaml"
"$ROOT/scripts/create-secret.sh"

# K-3 stateful tier first
kubectl apply -f "$B/20-mysql.yaml" -f "$B/21-redis.yaml"
kubectl -n "$NS" rollout status statefulset/mysql --timeout=300s
kubectl -n "$NS" rollout status statefulset/redis --timeout=120s

# K-6 migration Job must finish before the API takes traffic
kubectl -n "$NS" delete job db-migrate --ignore-not-found
kubectl apply -f "$B/60-jobs.yaml"
kubectl -n "$NS" wait --for=condition=complete job/db-migrate --timeout=300s
kubectl -n "$NS" logs job/db-migrate

# K-4 app tier + ingress, K-5 HPA/PDB
kubectl apply -f "$B/30-backend.yaml" -f "$B/31-frontend.yaml" -f "$B/40-ingress.yaml" -f "$B/50-scaling.yaml"
kubectl -n "$NS" rollout status deploy/backend --timeout=180s
kubectl -n "$NS" rollout status deploy/frontend --timeout=180s

kubectl -n "$NS" get all,ingress,pvc,pdb,hpa,cronjob
echo
echo "UI : http://emp.localtest.me:8080"
echo "API: http://api.emp.localtest.me:8080/api/employees"
