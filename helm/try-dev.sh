#!/usr/bin/env bash
# G-1 extra proof: really install the dev values into employee-mgmt-dev, use it
# through its own Ingress host, show that a config change rolls the pods
# (checksum/config) and that helm rollback works, then uninstall.
#   ./helm/try-dev.sh            (KEEP=1 ./helm/try-dev.sh leaves it running)
set -uo pipefail
cd "$(dirname "$0")/.."
export NS=employee-mgmt-dev
source scripts/env.sh
CHART=helm/employee-mgmt
H=http://emp.dev.localtest.me:8080

echo "== namespace + secret (secret is never in the chart)"
kubectl create namespace "$NS" --dry-run=client -o yaml | kubectl apply -f -
./scripts/create-secret.sh

echo; echo "== helm install (dev values)"
helm install employee-mgmt "$CHART" -n "$NS" -f "$CHART/values-dev.yaml" --wait --timeout 6m
kubectl -n "$NS" wait --for=condition=complete job -l app=db-migrate --timeout=300s   # Job is db-migrate-<tag> since chart 0.2.0
helm list -n "$NS"
kubectl -n "$NS" get pods,svc,ingress,pvc

echo; echo "== through the dev Ingress host"
echo "GET $H/ -> $(curl -s -o /dev/null -w '%{http_code}' $H/)"
curl -s -D - -o /tmp/dev.json $H/api/employees | grep -iE '^(HTTP|x-cache|x-served-by)'
python3 -c "import json;print(len(json.load(open('/tmp/dev.json'))),'employees')"
echo "GET http://api.emp.dev.localtest.me:8080/api/version -> $(curl -s http://api.emp.dev.localtest.me:8080/api/version)"
echo "CACHE_TTL_SECONDS in pod: $(kubectl -n "$NS" exec deploy/backend -- printenv CACHE_TTL_SECONDS)"

echo; echo "== helm upgrade with a config change -> checksum/config changes -> pods roll"
OLD=$(kubectl -n "$NS" get pods -l app=backend -o name)
helm upgrade employee-mgmt "$CHART" -n "$NS" -f "$CHART/values-dev.yaml" \
  --set backend.config.cacheTtlSeconds=15 --wait --timeout 3m
NEW=$(kubectl -n "$NS" get pods -l app=backend -o name)
echo "backend pod before: $OLD"
echo "backend pod after : $NEW"
echo "CACHE_TTL_SECONDS in pod: $(kubectl -n "$NS" exec deploy/backend -- printenv CACHE_TTL_SECONDS)"

echo; echo "== helm rollback to revision 1"
helm rollback employee-mgmt 1 -n "$NS" --wait --timeout 3m
helm history employee-mgmt -n "$NS"
kubectl -n "$NS" rollout status deploy/backend --timeout=120s >/dev/null
echo "CACHE_TTL_SECONDS in pod: $(kubectl -n "$NS" exec deploy/backend -- printenv CACHE_TTL_SECONDS)"

if [ "${KEEP:-0}" != 1 ]; then
  echo; echo "== clean up (dev will be managed by Argo CD from G-3)"
  helm uninstall employee-mgmt -n "$NS" --wait
  kubectl delete namespace "$NS" --wait=true
  kubectl get namespace "$NS" 2>&1 | tail -1
fi
