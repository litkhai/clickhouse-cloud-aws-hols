#!/usr/bin/env bash
# Optional. Evening switch: proxy -> read-write, stop the read-only service through the Cloud API,
# show the read-write service still serves, then start the read-only service again and time it.
# Starting the read-only service bills its compute until it idles again.
. "$(dirname "$0")/_lib.sh"
API="https://api.clickhouse.cloud/v1/organizations/$ORG_ID/services/$RO_SERVICE_ID"
state() { curl -sS -u "$CHC_KEY:$CHC_SECRET" "$API" | python3 -c 'import sys,json;print(json.load(sys.stdin)["result"]["state"])'; }
cmd() { curl -sS -u "$CHC_KEY:$CHC_SECRET" -X PATCH -H 'Content-Type: application/json' -d "{\"command\":\"$1\"}" "$API/state" >/dev/null; }
wait_for() { local t0=$SECONDS; until [ "$(state)" = "$1" ]; do sleep 10; [ $((SECONDS-t0)) -gt 900 ] && { fail "no $1 after 900 s"; exit 1; }; done; echo $((SECONDS-t0)); }

./03-switch.sh rw
echo "read-only state: $(state)"
cmd stop; s=$(wait_for stopped); pass "read-only stopped after ${s}s (polled every 10 s)"
read -r RW_SVC _ < "$OUT/services"
[ "$(via_http | svc_of)" = "$RW_SVC" ] && pass "proxy -> read-write still answers" || fail "read-write did not answer"
r=$(curl -sS -m 20 -o /dev/null -u "$CH_USER:$CH_PASSWORD" "https://$CH_RO_HOST:8443/?query=SELECT%201" 2>&1 || true); echo "  $r"
case "$r" in *"(35)"*) pass "stopped read-only: TLS handshake reset (same symptom as a wrong SNI)";; *) fail "stopped read-only: $r";; esac
cmd start; s=$(wait_for running); pass "read-only running after ${s}s (polled every 10 s)"
./03-switch.sh ro
exit $FAILED
