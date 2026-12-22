#!/usr/bin/env bash
# K-5 proof: HPA scale-out under k6 load, rolling update, failed release + rollout undo, PDB
set -uo pipefail
source "$(dirname "$0")/env.sh"

echo "== A. HPA under load"
kubectl -n "$NS" get hpa backend
kubectl -n "$NS" delete job k6-load --ignore-not-found
kubectl apply -f "$ROOT/k8s/demos/k6-loadtest.yaml"
for i in $(seq 1 16); do
  sleep 15
  echo "--- t+$((i*15))s  $(kubectl -n "$NS" get hpa backend --no-headers | awk '{print "targets="$4"  replicas="$7}')"
done
kubectl -n "$NS" top pods -l app=backend
kubectl -n "$NS" describe hpa backend | sed -n '/Events:/,$p'
kubectl -n "$NS" wait --for=condition=complete job/k6-load --timeout=300s
kubectl -n "$NS" logs job/k6-load | grep -E 'http_reqs|http_req_duration|http_req_failed|checks' | head -6

echo
echo "== B. Rolling update 1.0.0 -> 1.1.0"
kubectl -n "$NS" set image deploy/backend backend=employee-backend:1.1.0
kubectl -n "$NS" annotate deploy/backend kubernetes.io/change-cause="release 1.1.0" --overwrite
kubectl -n "$NS" rollout status deploy/backend --timeout=180s
# retry: kube-proxy may need a moment to sync endpoints right after the rollout
for i in 1 2 3 4 5; do
  kubectl -n "$NS" exec deploy/frontend -- wget -qO- http://backend:8000/api/version && break
  sleep 3
done; echo

echo
echo "== C. Bad release 1.2.0 (image does not exist) -> stuck, old pods keep serving"
kubectl -n "$NS" set image deploy/backend backend=employee-backend:1.2.0-does-not-exist
kubectl -n "$NS" annotate deploy/backend kubernetes.io/change-cause="release 1.2.0 (bad)" --overwrite
kubectl -n "$NS" rollout status deploy/backend --timeout=40s || echo ">> rollout did NOT complete (expected)"
kubectl -n "$NS" get pods -l app=backend
kubectl -n "$NS" rollout history deploy/backend

echo
echo "== D. kubectl rollout undo"
kubectl -n "$NS" rollout undo deploy/backend
kubectl -n "$NS" rollout status deploy/backend --timeout=180s
kubectl -n "$NS" rollout history deploy/backend
kubectl -n "$NS" get deploy backend -o jsonpath='image now: {.spec.template.spec.containers[0].image}{"\n"}'

echo
echo "== E. PodDisruptionBudget"
kubectl -n "$NS" get pdb
echo "-- try to evict ALL backend pods at once via drain-style eviction:"
for p in $(kubectl -n "$NS" get pods -l app=backend -o name); do
  kubectl -n "$NS" create --raw "/api/v1/namespaces/$NS/pods/${p#pod/}/eviction" -f - <<EOF 2>&1 | head -1
{"apiVersion":"policy/v1","kind":"Eviction","metadata":{"name":"${p#pod/}","namespace":"$NS"}}
EOF
done
sleep 2
kubectl -n "$NS" get pods -l app=backend
