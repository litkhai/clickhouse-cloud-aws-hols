#!/bin/bash
# usage: load.sh <table> <first_batch> <step> <block_rows>
# 100M rows total = batches 0..9 of 10M rows (numbers(b*10M, 10M)); ts spans 30 days.
set -a; source "$(dirname "$0")/.env"; set +a
T=$1; FIRST=$2; STEP=$3; BLK=$4; DIR=$(dirname "$0")
for b in $(seq $FIRST $STEP 9); do
  off=$((b*10000000))
  s=$(date -u +%FT%TZ)
  clickhouse client --host "$CH_HOST" --secure --user "$CH_USER" --password "$CH_PASSWORD" \
    --log_comment "ti_lab_load_${T}_$b" --min_insert_block_size_rows $BLK --min_insert_block_size_bytes 2000000000 \
    -q "INSERT INTO ti_lab.$T $(cat $DIR/sql/20-gen-select.sql) FROM numbers($off, 10000000)" 2>&1 | grep -v azure_validate
  echo "$T batch $b start=$s end=$(date -u +%FT%TZ)"
done
