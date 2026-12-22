#!/usr/bin/env bash
# K-6 proof: migration Job completed + CronJob run history + backup files on the PVC
set -uo pipefail
source "$(dirname "$0")/env.sh"

echo "== Migration Job"
kubectl -n "$NS" get job db-migrate
kubectl -n "$NS" logs job/db-migrate
kubectl -n "$NS" exec mysql-0 -- sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD" employees -e "SELECT * FROM schema_migrations"' 2>/dev/null

echo
echo "== CronJob: temporarily run every minute to build real run history, then restore nightly schedule"
kubectl -n "$NS" patch cronjob mysql-backup -p '{"spec":{"schedule":"*/1 * * * *"}}'
sleep "${CRON_WAIT:-150}"
kubectl -n "$NS" patch cronjob mysql-backup -p '{"spec":{"schedule":"0 2 * * *"}}'
kubectl -n "$NS" create job --from=cronjob/mysql-backup mysql-backup-manual-$(date +%s)
sleep 20

kubectl -n "$NS" get cronjob mysql-backup
kubectl -n "$NS" get jobs --sort-by=.metadata.creationTimestamp
kubectl -n "$NS" get events --field-selector involvedObject.kind=CronJob --sort-by=.lastTimestamp | tail -8
LAST=$(kubectl -n "$NS" get jobs --sort-by=.metadata.creationTimestamp -o name | grep mysql-backup | tail -1)
kubectl -n "$NS" logs "$LAST"
