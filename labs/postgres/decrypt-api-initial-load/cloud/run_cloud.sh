#!/usr/bin/env bash
# labs/postgres/decrypt-api-initial-load/cloud — one rehearsal on a ClickHouse Cloud service: the same schema, data,
# refreshable MV and CDC as ../bin/run.sh, with the UDF (cloud/udf-deploy.sh, trace on) calling the mock API on Vercel.
# Usage: CH_HOST=... CH_USER=... CH_PASSWORD=... cloud/run_cloud.sh <name> <max_threads>
# API-side numbers come from the `_lab` trace the UDF writes into each row (batch id, start/end, latency, attempts,
# 429 / 5xx / other errors), because a serverless mock has no request log to read.
set -euo pipefail
NAME=$1; MT=$2
HERE=$(cd "$(dirname "$0")/.." && pwd)
OUT=$HERE/out/cloud-$NAME; rm -rf "$OUT"; mkdir -p "$OUT"
cli() { clickhouse client --host "$CH_HOST" --secure --user "$CH_USER" --password "$CH_PASSWORD" "$@"; }

cli -q "DROP DATABASE IF EXISTS app SYNC"; cli -q "DROP DATABASE IF EXISTS raw SYNC"
cli --multiquery < "$HERE/sql/01_schema_load.sql"
cli -q "CREATE TABLE app.visible (t DateTime64(3), snapshot_rows UInt64, newest_cdc DateTime64(9)) ENGINE = MergeTree ORDER BY t"

T0=$(cli -q "SELECT now64(3)")
sed "s/{MAX_THREADS}/$MT/" "$HERE/sql/02_rmv.sql" | cli --multiquery

( n=0; while true; do
    cli -q "INSERT INTO raw.users (user_id, tenant_id, encrypted_user_properties, _peerdb_synced_at, _peerdb_version)
            SELECT concat('c', toString($n * 200 + number)), 't1', concat('v1:', toJSONString(map('prop_1', 'x'))), now64(9), 1
            FROM numbers(200)" >/dev/null 2>&1 || true
    n=$((n + 1)); sleep 5; done ) &
CDC=$!
( while true; do
    cli -q "INSERT INTO app.visible SELECT now64(3), countIf(startsWith(user_id, 'u')),
            maxIf(_peerdb_synced_at, startsWith(user_id, 'c')) FROM app.users" >/dev/null 2>&1 || true
    sleep 1; done ) &
POLL=$!
trap 'kill $CDC $POLL 2>/dev/null || true' EXIT

DEADLINE=$((SECONDS + ${MAX_WAIT:-2400})); ERRS=0
until [ "$(cli -q "SELECT count() FROM app.users WHERE startsWith(user_id, 'u')")" -ge 1000000 ]; do
  sleep 3
  [ $SECONDS -gt $DEADLINE ] && { echo "snapshot not done after ${MAX_WAIT:-2400}s" | tee -a "$OUT/refresh_errors.txt"; break; }
  st=$(cli -q "SELECT status, exception FROM system.view_refreshes WHERE view = 'users_rmv'" | cut -c1-300)
  case $st in *rror*|*xception*) echo "refresh: $st" >> "$OUT/refresh_errors.txt"; ERRS=$((ERRS + 1));; esac
  [ $ERRS -gt 10 ] && { echo "refresh keeps failing:"; tail -2 "$OUT/refresh_errors.txt"; break; }
done
sleep 60
kill $CDC; sleep 15; kill $POLL
cli -q "SYSTEM STOP VIEW app.users_rmv"
T1=$(cli -q "SELECT minIf(t, snapshot_rows >= 1000000) FROM app.visible")

{
  echo "name=cloud-$NAME max_threads=$MT $(cli -q "SELECT 'version', version(), 'vcpu', getSetting('max_threads')")"
  echo "start=$T0 snapshot_visible=$T1 (1 s polling)"
  cli -q "SELECT 'snapshot_s', round(dateDiff('millisecond', toDateTime64('$T0', 3), toDateTime64('$T1', 3)) / 1000, 1),
                 'rows_per_s', round(1000000 / (dateDiff('millisecond', toDateTime64('$T0', 3), toDateTime64('$T1', 3)) / 1000))"
  cli -q "SELECT 'cdc_rows', count(), 'visible', countIf(v.t > 0),
                 'lag_max_during_snapshot_s', round(maxIf(dateDiff('millisecond', r._peerdb_synced_at, v.t) / 1000,
                       v.t > 0 AND r._peerdb_synced_at < toDateTime64('$T1', 3)), 1),
                 'lag_p50_after_snapshot_s', round(quantileIf(0.5)(dateDiff('millisecond', r._peerdb_synced_at, v.t) / 1000,
                       v.t > 0 AND r._peerdb_synced_at >= toDateTime64('$T1', 3)), 1),
                 'lag_max_after_snapshot_s', round(maxIf(dateDiff('millisecond', r._peerdb_synced_at, v.t) / 1000,
                       v.t > 0 AND r._peerdb_synced_at >= toDateTime64('$T1', 3)), 1)
          FROM (SELECT 1 AS k, _peerdb_synced_at FROM raw.users WHERE startsWith(user_id, 'c')) AS r
          ASOF LEFT JOIN (SELECT 1 AS k, newest_cdc, min(t) AS t FROM app.visible WHERE newest_cdc > 0 GROUP BY newest_cdc) AS v
            ON r.k = v.k AND r._peerdb_synced_at <= v.newest_cdc"
  # One row per successful API batch of the snapshot, from the trace.
  cli -q "WITH b AS (
            SELECT toString(user_properties._lab.b) AS id, any(toInt64(user_properties._lab.t0)) AS t0,
                   any(toInt64(user_properties._lab.t1)) AS t1, any(toInt64(user_properties._lab.ms)) AS ms,
                   any(toInt64(user_properties._lab.a)) AS a, any(toInt64(user_properties._lab.s429)) AS s429,
                   any(toInt64(user_properties._lab.s5xx)) AS s5xx, any(toInt64(user_properties._lab.err)) AS err
            FROM app.users WHERE startsWith(user_id, 'u') GROUP BY id)
          SELECT 'api_calls_ok', count(), 'retries', sum(a) - count(), 'http429', sum(s429), 'http5xx', sum(s5xx), 'other_errors', sum(err),
                 'calls_per_s', round(count() / ((max(t1) - min(t0)) / 1000), 1),
                 'p50_ms', quantile(0.5)(ms), 'p95_ms', quantile(0.95)(ms), 'p99_ms', quantile(0.99)(ms),
                 'peak_concurrency', (SELECT max(c) FROM (SELECT sum(d) OVER (ORDER BY t, d ROWS UNBOUNDED PRECEDING) AS c
                                       FROM (SELECT arrayJoin([(t0, 1), (t1, -1)]) AS e, e.1 AS t, e.2 AS d FROM b)))
          FROM b"
  cli -q "SELECT 'app_rows', count(), 'distinct_users', uniqExact(user_id) FROM app.users"
} | tee "$OUT/result.txt"
