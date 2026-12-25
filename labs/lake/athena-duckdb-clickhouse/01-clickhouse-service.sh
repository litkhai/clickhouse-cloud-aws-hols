#!/bin/bash
# Create / open / delete the lab's ClickHouse Cloud service (AWS ap-northeast-1, 2 replicas of 32 GiB, fixed size).
#   ./01-clickhouse-service.sh create        -> service.env (mode 600): CH_* keys and CHC_IAM_ROLE_ARN
#   ./01-clickhouse-service.sh allow <ip>... replace the IP access list with these addresses
# create needs an API key allowed to create services; the 2026-12-25 run made the service in the console instead (same size)
#   ./01-clickhouse-service.sh scale <GiB>    memory per replica, both replicas
#   ./01-clickhouse-service.sh delete        stop, then delete the service named in service.env
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
[ ! -f .env ] || { set -a; . ./.env; set +a; }
: "${CHC_KEY:?}" "${CHC_SECRET:?}"
API=https://api.clickhouse.cloud/v1
api() { # api METHOD PATH [json]; the key goes through a config on stdin, never argv
  printf 'user = "%s:%s"\n' "$CHC_KEY" "$CHC_SECRET" |
    curl -sS --fail-with-body -K - -X "$1" "$API$2" -H 'Content-Type: application/json' ${3:+-d "$3"}
}
ORG=$(api GET /organizations | jq -r '.result[0].id')
S=/organizations/$ORG/services
state() { api GET "$S/$1" | jq -r .result.state; }
case "${1:-}" in
  create)
    [ ! -f service.env ] || { echo "service.env exists: delete that service first" >&2; exit 1; }
    MYIP=$(curl -fsS https://checkip.amazonaws.com)
    R=$(api POST "$S" "$(jq -n --arg ip "$MYIP" '{name:"athena-duckdb-lab",provider:"aws",region:"ap-northeast-1",
      minReplicaMemoryGb:32,maxReplicaMemoryGb:32,numReplicas:2,idleScaling:true,idleTimeoutMinutes:15,
      ipAccessList:[{source:$ip,description:"lab owner"}]}')")
    umask 077
    echo "$R" | jq -r '.result | "CH_SERVICE_ID=\(.service.id)\nCH_HOST=\(.service.endpoints[]|select(.protocol=="nativesecure").host)\nCH_USER=default\nCH_PASSWORD='"'"'\(.password)'"'"'\nCH_REPLICA_MEMORY_GB=32\nCH_REPLICAS=2\nCHC_IAM_ROLE_ARN=\(.service.iamRole)"' > service.env
    . ./service.env
    until [ "$(state "$CH_SERVICE_ID")" = running ]; do sleep 5; done
    echo "running" ;;
  allow)
    . ./service.env
    OLD=$(api GET "$S/$CH_SERVICE_ID" | jq '.result.ipAccessList')
    api PATCH "$S/$CH_SERVICE_ID" "$(jq -n --argjson old "$OLD" \
      '{ipAccessList:{add:[$ARGS.positional[]|{source:.,description:"lab"}],remove:$old}}' --args "${@:2}")" | jq -c '.result.ipAccessList|length' ;;
  scale)
    . ./service.env
    api PATCH "$S/$CH_SERVICE_ID/replicaScaling" "$(jq -n --argjson m "$2" '{minReplicaMemoryGb:$m,maxReplicaMemoryGb:$m,numReplicas:2}')" |
      jq -c '.result|{state,minReplicaMemoryGb,maxReplicaMemoryGb,numReplicas}' ;;
  delete)
    . ./service.env
    api PATCH "$S/$CH_SERVICE_ID/state" '{"command":"stop"}' >/dev/null || true
    until [ "$(state "$CH_SERVICE_ID")" = stopped ]; do sleep 5; done
    api DELETE "$S/$CH_SERVICE_ID" >/dev/null
    rm service.env; echo "deleted" ;;
  *) sed -n '2,7p' "$0"; exit 2 ;;
esac
