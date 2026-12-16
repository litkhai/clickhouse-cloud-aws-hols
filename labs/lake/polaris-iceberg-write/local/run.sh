#!/usr/bin/env bash
# Local run: stack up → Polaris catalog + principal → ClickHouse DB/table in Polaris → 2 daily exports
# (KST 2026-12-15, then 2026-12-16) → read back from ClickHouse and from PyIceberg.
# Output goes to ../results/local-run.txt. Keep the stack up for captures; `docker compose down -v` to clean up.
set -euo pipefail
cd "$(dirname "$0")"
OUT=../results/local-run.txt; : > "$OUT"
log(){ printf '\n### %s  %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "$OUT"; }
ch(){ docker compose exec -T clickhouse clickhouse-client --password lab "$@"; }

log "docker compose up"; docker compose up -d --wait polaris clickhouse 2>&1 | tail -1 | tee -a "$OUT"
log "versions"; { ch -q "SELECT 'clickhouse', version()";
  docker compose exec -T polaris sh -c 'ls /deployments/lib/main | grep -o "polaris-api-iceberg-service-.*\.jar"'; } | tee -a "$OUT"
log "setup-polaris.sh"; ./setup-polaris.sh 2>&1 | tail -1 | tee -a "$OUT"
CID=$(jq -r .credentials.clientId .polaris-client); CS=$(jq -r .credentials.clientSecret .polaris-client)

log "namespace logs (REST)"
T=$(curl -fsS localhost:8181/api/catalog/v1/oauth/tokens --user "$CID:$CS" -H 'Polaris-Realm: POLARIS' \
    -d grant_type=client_credentials -d scope=PRINCIPAL_ROLE:ALL | jq -r .access_token)
curl -fsS -H "Authorization: Bearer $T" -H 'Content-Type: application/json' \
  localhost:8181/api/catalog/v1/lake/namespaces -d '{"namespace":["logs"]}' | tee -a "$OUT"; echo | tee -a "$OUT"

log "10-database-local.sql"
ch --param_polaris_uri=http://polaris:8181/api/catalog --param_oauth_uri=http://polaris:8181/api/catalog/v1/oauth/tokens \
   --param_credential="$CID:$CS" --param_storage_endpoint=http://rustfs:9000/lake --param_s3_key=rustfsadmin --param_s3_secret=rustfsadmin --queries-file /dev/stdin < ../sql/10-database-local.sql
log "11-create-table.sql"
ch --param_location=http://rustfs:9000/lake/logs/daily_export/ --param_s3_key=rustfsadmin --param_s3_secret=rustfsadmin \
   --queries-file /dev/stdin < ../sql/11-create-table.sql
ch -q "SHOW TABLES FROM polaris SETTINGS allow_database_iceberg = 1" | tee -a "$OUT"
log "partition spec in Polaris (REST loadTable)"
curl -fsS -H "Authorization: Bearer $T" localhost:8181/api/catalog/v1/lake/namespaces/logs/tables/daily_export \
  | jq -c '{format: .metadata["format-version"], spec: .metadata["partition-specs"], snapshots: (.metadata.snapshots // [] | length)}' | tee -a "$OUT"

log "15-source.sql"; ch --queries-file /dev/stdin < ../sql/15-source.sql
ch -q "SELECT toDate(ts,'Asia/Seoul') kst_day, count() FROM src.app_log GROUP BY kst_day ORDER BY kst_day" | tee -a "$OUT"

for d in 2026-12-15 2026-12-16; do
  log "20-daily-export.sql day=$d"
  /usr/bin/time -p docker compose exec -T clickhouse clickhouse-client --password lab --param_day=$d \
    --queries-file /dev/stdin < ../sql/20-daily-export.sql 2>&1 | grep real | tee -a "$OUT"
done

log "30-check.sql (ClickHouse, through Polaris)"; ch --format PrettyCompactMonoBlock --queries-file /dev/stdin < ../sql/30-check.sql | tee -a "$OUT"
log "Polaris loadTable after exports"
curl -fsS -H "Authorization: Bearer $T" localhost:8181/api/catalog/v1/lake/namespaces/logs/tables/daily_export \
  | jq -c '{location: .["metadata-location"], snapshots: [.metadata.snapshots[] | {id: ."snapshot-id", op: .summary.operation, added: .summary["added-records"], total: .summary["total-records"]}]}' | tee -a "$OUT"
log "objects in s3://lake/logs/daily_export/"
docker run --rm --network polaris-iceberg-write_default -e AWS_ACCESS_KEY_ID=rustfsadmin -e AWS_SECRET_ACCESS_KEY=rustfsadmin \
  -e AWS_ENDPOINT_URL=http://rustfs:9000 -e AWS_REGION=us-west-2 amazon/aws-cli:2.42.6 s3 ls --recursive s3://lake/logs/daily_export/ | tee -a "$OUT"
log "verify.py (PyIceberg 0.10, Polaris REST, vended credentials)"
docker compose run --rm -e POLARIS_URI=http://polaris:8181/api/catalog -e POLARIS_CREDENTIAL="$CID:$CS" verify \
  "pip install -q 'pyiceberg[pyarrow]==0.10.0' 2>/dev/null; python verify.py" 2>&1 | grep -v -i "warning" | tee -a "$OUT"
log "done"

# Re-run one day (an Airflow retry): first without a cleanup, then DROP PARTITION, then the DELETE in 25-rerun-day.sql.
log "rerun: 20-daily-export.sql day=2026-12-15 again (no cleanup)"
ch --param_day=2026-12-15 --queries-file /dev/stdin < ../sql/20-daily-export.sql
ch --format PrettyCompactMonoBlock --queries-file /dev/stdin < ../sql/30-check.sql | tee -a "$OUT"
log "DROP PARTITION (refused in 26.8)"
ch -q "ALTER TABLE polaris.\`logs.daily_export\` DROP PARTITION '2026-12-15' SETTINGS allow_database_iceberg = 1, allow_insert_into_iceberg = 1" 2>&1 | tee -a "$OUT" || true
log "25-rerun-day.sql day=2026-12-15 (ALTER DELETE) + 20-daily-export.sql again"
ch --param_day=2026-12-15 --queries-file /dev/stdin < ../sql/25-rerun-day.sql
ch --param_day=2026-12-15 --queries-file /dev/stdin < ../sql/20-daily-export.sql
ch --format PrettyCompactMonoBlock --queries-file /dev/stdin < ../sql/30-check.sql | tee -a "$OUT"
log "verify.py after the rerun"
docker compose run --rm -e POLARIS_URI=http://polaris:8181/api/catalog -e POLARIS_CREDENTIAL="$CID:$CS" verify \
  "pip install -q 'pyiceberg[pyarrow]==0.10.0' 2>/dev/null; python verify.py" 2>&1 | grep -E '^(format-version|rows via|sample)' | tee -a "$OUT"
