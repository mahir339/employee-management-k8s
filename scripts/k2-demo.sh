#!/usr/bin/env bash
# K-2 proof: (1) delete a pod -> ReplicaSet self-heals, (2) broken probe -> restarts
set -uo pipefail
source "$(dirname "$0")/env.sh"

echo "== 1. Self-healing: delete one backend pod"
kubectl -n "$NS" get pods -l app=backend -o wide
VICTIM=$(kubectl -n "$NS" get pods -l app=backend -o jsonpath='{.items[0].metadata.name}')
kubectl -n "$NS" delete pod "$VICTIM" --wait=false
sleep 3
kubectl -n "$NS" get pods -l app=backend -o wide
kubectl -n "$NS" rollout status deploy/backend --timeout=120s
echo "-- after self-heal:"
kubectl -n "$NS" get pods -l app=backend -o wide

echo
echo "== 2. Broken liveness probe -> container restarts"
kubectl -n "$NS" delete pod probe-demo --ignore-not-found
kubectl apply -f "$ROOT/k8s/demos/broken-liveness.yaml"
sleep "${PROBE_WAIT:-75}"
kubectl -n "$NS" get pod probe-demo
kubectl -n "$NS" get events --field-selector involvedObject.name=probe-demo --sort-by=.lastTimestamp | tail -6
kubectl -n "$NS" delete pod probe-demo --wait=false
