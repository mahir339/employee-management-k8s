#!/usr/bin/env bash
# K-4 proof: app reachable through Ingress on *.localtest.me
set -uo pipefail
source "$(dirname "$0")/env.sh"
H=http://emp.localtest.me:8080
A=http://api.emp.localtest.me:8080

kubectl -n "$NS" get ingress
echo "== UI      GET $H/        -> $(curl -s -o /dev/null -w '%{http_code}' $H/)"
curl -s $H/ | grep -o '<title>.*</title>'
echo "== API via UI host  GET $H/api/employees"
curl -s -D - -o /tmp/emp.json $H/api/employees | grep -iE '^(HTTP|x-cache|x-served-by)'
python3 -c "import json;d=json.load(open('/tmp/emp.json'));print(len(d),'employees, first:',d[0]['full_name'])"
echo "== second call should be served from Redis"
curl -s -D - -o /dev/null $H/api/employees | grep -iE '^x-cache'
echo "== API host  GET $A/api/version -> $(curl -s $A/api/version)"
echo "== API host  GET $A/ready       -> $(curl -s $A/ready)"
echo "== CRUD through ingress"
NEW=$(curl -s -X POST $H/api/employees -H 'Content-Type: application/json' \
  -d '{"full_name":"K4 Ingress Test","email":"k4@company.io","role":"QA","department":"QA"}')
echo "created: $NEW"
ID=$(echo "$NEW" | python3 -c 'import sys,json;print(json.load(sys.stdin)["id"])')
echo "delete id=$ID -> $(curl -s -o /dev/null -w '%{http_code}' -X DELETE $H/api/employees/$ID)"
