#!/usr/bin/env bash
# labs/postgres/decrypt-api-initial-load/cloud — upload udf/main.py as api_decrypt_props with a config.json that points
# at the mock API, then attach it to the service. The Cloud API UDF endpoints (beta) are used as in
# ../../clickpipes-decrypt-api-refresh/udf-deploy.sh.
# Needs CHC_KEY CHC_SECRET ORG_ID SERVICE_ID CH_HOST CH_USER CH_PASSWORD, and CONFIG = path of a config.json
# ({"api_url", "token", "batch", "workers", "retries", "trace": true}) kept outside the repository (it holds the token).
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
: "${CHC_KEY:?}" "${CHC_SECRET:?}" "${ORG_ID:?}" "${SERVICE_ID:?}" "${CONFIG:?}"
API="https://api.clickhouse.cloud/v1/organizations/$ORG_ID"
api() { curl -fsS -u "$CHC_KEY:$CHC_SECRET" -H 'Content-Type: application/json' "$@"; }
name=api_decrypt_props
build=$(mktemp -d); trap 'rm -rf "$build"' EXIT
cp "$HERE/udf/main.py" "$build/main.py"; : > "$build/requirements.txt"; (umask 077; cp "$CONFIG" "$build/config.json")
( cd "$build" && zip -q udf.zip main.py requirements.txt config.json )
up=$(api -X POST "$API/udfUploads/url" -d '{}')
upload_id=$(python3 -c 'import json,sys;print(json.load(sys.stdin)["result"]["uploadId"])' <<<"$up")
upload_url=$(python3 -c 'import json,sys;print(json.load(sys.stdin)["result"]["uploadUrl"])' <<<"$up")
curl -fsS -X PUT --upload-file "$build/udf.zip" "$upload_url" >/dev/null
body=$(cat <<JSON
{"uploadId":"$upload_id","functionName":"$name","runtime":"python3.11","type":"executable",
 "arguments":[{"name":"tenant_id","type":"String"},{"name":"props","type":"String"}],
 "returnType":"String","returnName":"result","format":"JSONEachRow",
 "maxCommandExecutionTime":${UDF_TIMEOUT:-600},"sandboxType":"netenable","deterministic":false}
JSON
)
if api "$API/udfs/$name" >/dev/null 2>&1; then
  api -X POST "$API/udfs/$name/versions" -d "$(python3 -c 'import json,sys;d=json.loads(sys.argv[1]);d.pop("functionName");print(json.dumps(d))' "$body")" >/dev/null
else
  api -X POST "$API/udfs" -d "$body" >/dev/null
fi
while :; do
  st=$(api "$API/udfs/$name" | python3 -c 'import json,sys;r=json.load(sys.stdin)["result"];print(r["status"], r.get("version"), r.get("error") or "")')
  echo "udf: $st"; case "$st" in ready*) break ;; error*) exit 1 ;; esac; sleep 10
done
ver=$(api "$API/udfs/$name" | python3 -c 'import json,sys;print(json.load(sys.stdin)["result"]["version"])')
api -X PUT "$API/udfs/$name/attachments/$SERVICE_ID" -d "{\"version\":$ver}" >/dev/null
while :; do
  st=$(api "$API/udfs/$name/attachments/$SERVICE_ID" | python3 -c 'import json,sys;r=json.load(sys.stdin)["result"];print(r["status"], r.get("version"))')
  echo "attachment: $st"; case "$st" in "deployed $ver") break ;; error*) exit 1 ;; esac; sleep 15
done
clickhouse client --host "$CH_HOST" --secure --user "$CH_USER" --password "$CH_PASSWORD" -q "SYSTEM RELOAD FUNCTION ON CLUSTER default $name" >/dev/null 2>&1 \
  || echo "reload skipped (on 26.6 the function was already loaded after the attachment; check system.functions)"
echo "attached $name v$ver to $SERVICE_ID"
