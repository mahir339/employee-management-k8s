#!/usr/bin/env bash
# G-1: check the employee-mgmt chart and save the evidence to helm/docs/evidence/.
#   1. helm lint --strict, with the default values and with each env file
#   2. helm template for dev, stg and prod (the rendered YAML is the evidence)
#   3. the default render compared with the Week 2 YAML in k8s/base
#   4. the cluster validates the default render (server-side dry run: nothing changes)
# Needs: helm, python3 with PyYAML, and the emp-week2 kind cluster for step 4.
set -euo pipefail
cd "$(dirname "$0")/.."           # repo root
source scripts/env.sh             # KUBECONFIG of the emp-week2 cluster only
CHART=helm/employee-mgmt
OUT=helm/docs/evidence
mkdir -p "$OUT"

echo "== 1. lint"
{
  for env in default dev stg prod; do
    echo "--- values: $env"
    if [ "$env" = default ]; then helm lint --strict "$CHART"
    else helm lint --strict "$CHART" -f "$CHART/values-$env.yaml"; fi
  done
} 2>&1 | tee "$OUT/g1-lint.txt"

echo "== 2. render each environment"
for env in dev stg prod; do
  helm template employee-mgmt "$CHART" -n "employee-mgmt-$env" -f "$CHART/values-$env.yaml" \
    > "$OUT/g1-template-$env.yaml"
  echo "$env: $(grep -c '^kind:' "$OUT/g1-template-$env.yaml") objects -> $OUT/g1-template-$env.yaml"
done

echo "== 3. default render vs k8s/base"
helm template employee-mgmt "$CHART" -n employee-mgmt \
  | python3 helm/compare-with-k8s.py . | tee "$OUT/g1-compare-with-k8s.txt"

echo "== 4. server-side dry run (namespace employee-mgmt)"
if kubectl get namespace employee-mgmt >/dev/null 2>&1; then
  helm template employee-mgmt "$CHART" -n employee-mgmt \
    | kubectl apply --dry-run=server -f - | tee "$OUT/g1-dry-run-server.txt"
else
  echo "skipped: namespace employee-mgmt not found (is the emp-week2 cluster running?)"
fi
