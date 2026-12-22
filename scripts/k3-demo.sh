#!/usr/bin/env bash
# K-3 proof: data in MySQL and Redis survives deleting the StatefulSet pods
set -euo pipefail
source "$(dirname "$0")/env.sh"
MARK="persist-test-$(date +%s)"

mysqlq() { kubectl -n "$NS" exec mysql-0 -- sh -c "mysql -uroot -p\"\$MYSQL_ROOT_PASSWORD\" employees -N -e \"$1\"" 2>/dev/null; }
rediscli() { kubectl -n "$NS" exec redis-0 -- redis-cli "$@"; }

echo "== write marker: $MARK"
mysqlq "INSERT INTO employees (full_name,email,role,department,joined_date) VALUES ('$MARK','$MARK@company.io','Tester','QA','2026-12-22');"
rediscli SET k3:marker "$MARK"
echo "MySQL rows matching: $(mysqlq "SELECT COUNT(*) FROM employees WHERE full_name='$MARK';")"
echo "Redis k3:marker = $(rediscli GET k3:marker)"
kubectl -n "$NS" get pvc

echo "== delete pods (PVCs stay)"
kubectl -n "$NS" get pods mysql-0 redis-0 -o custom-columns=NAME:.metadata.name,UID:.metadata.uid
kubectl -n "$NS" delete pod mysql-0 redis-0
kubectl -n "$NS" rollout status statefulset/mysql --timeout=300s
kubectl -n "$NS" rollout status statefulset/redis --timeout=120s
kubectl -n "$NS" wait --for=condition=ready pod/mysql-0 pod/redis-0 --timeout=300s
kubectl -n "$NS" get pods mysql-0 redis-0 -o custom-columns=NAME:.metadata.name,UID:.metadata.uid

echo "== read back after restart (new pod UIDs, same data)"
echo "MySQL rows matching: $(mysqlq "SELECT COUNT(*) FROM employees WHERE full_name='$MARK';")"
echo "Redis k3:marker = $(rediscli GET k3:marker)"

# clean the test row so the UI stays tidy
mysqlq "DELETE FROM employees WHERE full_name='$MARK';"
rediscli DEL k3:marker employees:all >/dev/null
