#!/usr/bin/env bash
# labs/postgres/decrypt-api-initial-load — one rehearsal: 1,000,000 ciphertext rows through the refreshable MV + UDF
# into a mock decrypt API, with CDC rows arriving during the load.
# Usage: bin/run.sh <name> <cpus> <max_threads> [api_limit=32] [udf_workers=4] [fail_pct=0]
# Local only: a ClickHouse 26.8 container (with python3 for the UDF) and the mock API on the host. Nothing in the Cloud.
set -euo pipefail
NAME=$1; CPUS=$2; MT=$3; LIMIT=${4:-32}; WORKERS=${5:-4}; FAIL=${6:-0}
HERE=$(cd "$(dirname "$0")/.." && pwd)
OUT=$HERE/out/$NAME; rm -rf "$OUT"; mkdir -p "$OUT/scripts"
PORT=19100; API_PORT=18765
cli() { clickhouse client --port "$PORT" "$@"; }

cp "$HERE/udf/main.py" "$OUT/scripts/main.py"; chmod +x "$OUT/scripts/main.py"
printf '{"api_url": "http://host.docker.internal:%s/decrypt", "token": "lab-token", "batch": 500, "workers": %s, "retries": 8}\n' \
  "$API_PORT" "$WORKERS" > "$OUT/scripts/config.json"

docker rm -f decrypt-lab >/dev/null 2>&1 || true
docker run -d --name decrypt-lab --cpus "$CPUS" --memory 8g -p 127.0.0.1:$PORT:9000 -e CLICKHOUSE_SKIP_USER_SETUP=1 \
  --add-host host.docker.internal:host-gateway \
  -v "$HERE/config/server.xml:/etc/clickhouse-server/config.d/lab.xml:ro" \
  -v "$HERE/config/udf_function.xml:/etc/clickhouse-server/udf/decrypt_function.xml:ro" \
  -v "$OUT/scripts:/var/lib/clickhouse/user_scripts:ro" \
  decrypt-lab-ch:26.8.39.19 >/dev/null
for i in $(seq 1 60); do cli -q "SELECT 1" >/dev/null 2>&1 && break; sleep 1; done
cli -q "SELECT 1" >/dev/null || { echo "server not reachable on $PORT"; exit 1; }
cli --multiquery < "$HERE/sql/01_schema_load.sql"

# The mock API, fresh log.
PORT=$API_PORT LIMIT=$LIMIT FAIL_PCT=$FAIL LOG="$OUT/requests.csv" python3 "$HERE/mock/mock_api.py" > "$OUT/api.log" 2>&1 &
API=$!
trap 'kill $API 2>/dev/null || true; kill $CDC 2>/dev/null || true' EXIT
sleep 1

T0=$(cli -q "SELECT now64(3)")
sed "s/{MAX_THREADS}/$MT/" "$HERE/sql/02_rmv.sql" | cli --multiquery

# CDC: 200 new users every 5 s while the snapshot runs, then 60 s more.
( n=0; while true; do
    cli -q "INSERT INTO raw.users (user_id, tenant_id, encrypted_user_properties, _peerdb_synced_at, _peerdb_version)
            SELECT concat('c', toString($n * 200 + number)), 't1', concat('v1:', toJSONString(map('prop_1', 'x'))), now64(9), 1
            FROM numbers(200)" >/dev/null 2>&1 || true
    n=$((n + 1)); sleep 5; done ) &
CDC=$!

# What a reader sees, once a second: snapshot rows visible and the newest CDC row visible. decrypted_at cannot be
# used for this: its DEFAULT now64() is one value for a whole refresh INSERT (the time it started).
cli -q "CREATE TABLE app.visible (t DateTime64(3), snapshot_rows UInt64, newest_cdc DateTime64(9)) ENGINE = MergeTree ORDER BY t"
( while true; do
    cli -q "INSERT INTO app.visible SELECT now64(3), countIf(startsWith(user_id, 'u')),
            maxIf(_peerdb_synced_at, startsWith(user_id, 'c')) FROM app.users" >/dev/null 2>&1 || true
    sleep 1; done ) &
POLL=$!
trap 'kill $API 2>/dev/null || true; kill $CDC 2>/dev/null || true; kill $POLL 2>/dev/null || true' EXIT

DEADLINE=$((SECONDS + ${MAX_WAIT:-3600}))
ERRS=0
until [ "$(cli -q "SELECT count() FROM app.users WHERE startsWith(user_id, 'u')")" -ge 1000000 ]; do
  sleep 2
  [ $SECONDS -gt $DEADLINE ] && { echo "snapshot not done after ${MAX_WAIT:-3600}s" | tee -a "$OUT/refresh_errors.txt"; break; }
  st=$(cli -q "SELECT status, exception FROM system.view_refreshes WHERE view = 'users_rmv'" | cut -c1-160)
  case $st in *Error*|*Exception*|*rror*) echo "refresh: $st" >> "$OUT/refresh_errors.txt"; ERRS=$((ERRS + 1));; esac
  [ $ERRS -gt 20 ] && { echo "refresh keeps failing, see refresh_errors.txt"; break; }
done
sleep 60
kill $CDC; sleep 15
kill $POLL
cli -q "SYSTEM STOP VIEW app.users_rmv"
T1=$(cli -q "SELECT minIf(t, snapshot_rows >= 1000000) FROM app.visible")

{
  echo "name=$NAME cpus=$CPUS max_threads=$MT api_limit=$LIMIT udf_workers=$WORKERS fail_pct=$FAIL"
  echo "start=$T0 snapshot_visible=$T1 (1 s polling)"
  cli -q "SELECT 'snapshot_s', round(dateDiff('millisecond', toDateTime64('$T0', 3), toDateTime64('$T1', 3)) / 1000, 1),
                 'rows_per_s', round(1000000 / (dateDiff('millisecond', toDateTime64('$T0', 3), toDateTime64('$T1', 3)) / 1000))"
  # Lag of each CDC row = first poll that saw a CDC row at least as new, minus the row's _peerdb_synced_at.
  cli -q "SELECT 'cdc_rows', count(), 'visible', countIf(v.t > 0),
                 'lag_p50_s', round(quantileIf(0.5)(dateDiff('millisecond', r._peerdb_synced_at, v.t) / 1000, v.t > 0), 1),
                 'lag_max_s', round(maxIf(dateDiff('millisecond', r._peerdb_synced_at, v.t) / 1000, v.t > 0), 1),
                 'lag_max_during_snapshot_s', round(maxIf(dateDiff('millisecond', r._peerdb_synced_at, v.t) / 1000,
                       v.t > 0 AND r._peerdb_synced_at < toDateTime64('$T1', 3)), 1),
                 'lag_p50_after_snapshot_s', round(quantileIf(0.5)(dateDiff('millisecond', r._peerdb_synced_at, v.t) / 1000,
                       v.t > 0 AND r._peerdb_synced_at >= toDateTime64('$T1', 3)), 1),
                 'lag_max_after_snapshot_s', round(maxIf(dateDiff('millisecond', r._peerdb_synced_at, v.t) / 1000,
                       v.t > 0 AND r._peerdb_synced_at >= toDateTime64('$T1', 3)), 1)
          FROM (SELECT 1 AS k, _peerdb_synced_at FROM raw.users WHERE startsWith(user_id, 'c')) AS r
          ASOF LEFT JOIN (SELECT 1 AS k, newest_cdc, min(t) AS t FROM app.visible WHERE newest_cdc > 0 GROUP BY newest_cdc) AS v
            ON r.k = v.k AND r._peerdb_synced_at <= v.newest_cdc"
  cli -q "SELECT 'refreshes', count(), 'failed', countIf(exception != '') FROM system.query_log
          WHERE query_kind = 'Insert' AND has(tables, 'app.users') AND NOT has(tables, 'app.visible') AND type != 'QueryStart'" 2>/dev/null || true
  cli -q "SELECT 'app_rows', count(), 'distinct_users', uniqExact(user_id), 'paths', length(JSONAllPaths(any(user_properties))) FROM app.users"
  python3 "$HERE/bin/summarize.py" "$OUT/requests.csv"
} | tee "$OUT/result.txt"
docker rm -f decrypt-lab >/dev/null
