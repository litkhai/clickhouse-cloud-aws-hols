#!/usr/bin/env bash
# ClickHouse Cloud half: same SQL files as the local run, against Polaris on EC2 and s3://<bucket>.
# Storage access = Polaris-vended credentials (default). The CREATE TABLE writes its first metadata file with
# the storage role through extra_credentials(role_arn = ...). Output → ../results/cloud-run.txt.
# `./03-run.sh cleanup` drops the ClickHouse databases it created.
set -euo pipefail
cd "$(dirname "$0")"; source .env; source .state
OUT=../results/cloud-run.txt
ch(){ clickhouse client --host "$CH_HOST" --secure --user "$CH_USER" --password "$CH_PASSWORD" "$@" 2> >(grep -v 'Unknown settings' >&2); }
if [[ "${1:-}" == cleanup ]]; then
  ch -q "DROP DATABASE IF EXISTS polaris SETTINGS allow_database_iceberg = 1"; ch -q "DROP DATABASE IF EXISTS src"; exit 0; fi
: > "$OUT"; log(){ printf '\n### %s  %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "$OUT"; }
CID=$(jq -r .credentials.clientId .polaris-client); CS=$(jq -r .credentials.clientSecret .polaris-client)
P=http://$POLARIS_IP:8181

log "versions"; ch -q "SELECT 'clickhouse cloud', version()" | tee -a "$OUT"
log "10-database-cloud.sql (vended credentials)"
ch --param_polaris_uri="$P/api/catalog" --param_oauth_uri="$P/api/catalog/v1/oauth/tokens" --param_credential="$CID:$CS" --param_storage_endpoint="https://s3.$AWS_REGION.amazonaws.com" \
   --queries-file /dev/stdin < ../sql/10-database-cloud.sql
log "11-create-table-cloud.sql"
ch --param_location="https://$BUCKET.s3.$AWS_REGION.amazonaws.com/logs/${TABLE_DIR:-daily_export}/" --param_role_arn="$STORAGE_ROLE_ARN" \
   --queries-file /dev/stdin < ../sql/11-create-table-cloud.sql 2>&1 | tee -a "$OUT"
ch -q "SHOW TABLES FROM polaris SETTINGS allow_database_iceberg = 1" | tee -a "$OUT"
log "15-source.sql"; ch --queries-file /dev/stdin < ../sql/15-source.sql
ch -q "SELECT toDate(ts,'Asia/Seoul') kst_day, count() FROM src.app_log GROUP BY kst_day ORDER BY kst_day" | tee -a "$OUT"
for d in 2026-12-15 2026-12-16; do
  log "20-daily-export.sql day=$d"
  ch --time --param_day=$d --queries-file /dev/stdin < ../sql/20-daily-export.sql 2>&1 | tee -a "$OUT"
done
log "30-check.sql"; ch --format PrettyCompactMonoBlock --queries-file /dev/stdin < ../sql/30-check.sql | tee -a "$OUT"
log "rerun day=2026-12-15: 25-rerun-day.sql then 20-daily-export.sql"
ch --param_day=2026-12-15 --queries-file /dev/stdin < ../sql/25-rerun-day.sql 2>&1 | tee -a "$OUT"
ch --param_day=2026-12-15 --queries-file /dev/stdin < ../sql/20-daily-export.sql 2>&1 | tee -a "$OUT"
ch --format PrettyCompactMonoBlock --queries-file /dev/stdin < ../sql/30-check.sql | tee -a "$OUT"
log "Polaris loadTable"
T=$(curl -fsS "$P/api/catalog/v1/oauth/tokens" --user "$CID:$CS" -H 'Polaris-Realm: POLARIS' -d grant_type=client_credentials -d scope=PRINCIPAL_ROLE:ALL | jq -r .access_token)
curl -fsS -H "Authorization: Bearer $T" "$P/api/catalog/v1/lake/namespaces/logs/tables/daily_export" \
 | jq -c '{location: .["metadata-location"], spec: .metadata["partition-specs"], snapshots: [.metadata.snapshots[] | {op: .summary.operation, added: .summary["added-records"]}]}' | tee -a "$OUT"
log "objects"; aws s3 ls --recursive "s3://$BUCKET/logs/${TABLE_DIR:-daily_export}/" 2>&1 | tee -a "$OUT" || true
log "done"
