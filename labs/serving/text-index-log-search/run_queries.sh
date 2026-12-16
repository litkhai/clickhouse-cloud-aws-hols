#!/bin/bash
# Runs every query in queries.txt twice on both tables; query_id = ti_<id>_<table>_r<run>_<tag>
set -a; source "$(dirname "$0")/.env"; set +a
DIR=$(dirname "$0"); TAG=$1; OUT=$DIR/results/raw_results_$TAG.tsv; EXP=$DIR/results/explain_$TAG.txt; SQL=$DIR/results/queries_$TAG.sql
: > $OUT; : > $EXP; : > $SQL
CH(){ clickhouse client --host "$CH_HOST" --secure --user "$CH_USER" --password "$CH_PASSWORD" "$@" 2>&1 | grep -v azure_validate; }
while IFS='|' read -r id pred scope; do
  [ -z "$id" ] && continue
  if [ "$scope" = "30d" ]; then W="2026-11-16 00:00:00"; else W="2026-12-09 00:00:00"; fi
  for T in logs_plain logs_text; do
    Q="SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.$T WHERE service = 'batch-a' AND ts >= '$W' AND ($pred) SETTINGS use_query_cache = 0, use_query_condition_cache = 0"
    echo "-- $id on $T" >> $SQL; echo "$Q;" >> $SQL
    for r in 1 2; do
      qid="ti_${id}_${T}_r${r}_${TAG}"
      res=$(CH --query_id "$qid" --log_comment "ti_lab_$id" -q "$Q" | tr '\n' ' ')
      echo -e "$id\t$T\t$r\t$qid\t$(date -u +%FT%TZ)\t$res" >> $OUT
    done
    echo "===== $id on $T =====" >> $EXP
    CH -q "EXPLAIN indexes = 1 SELECT count(), sum(cityHash64(message)) FROM ti_lab.$T WHERE service = 'batch-a' AND ts >= '$W' AND ($pred) SETTINGS use_query_cache = 0, use_query_condition_cache = 0" >> $EXP
  done
done < $DIR/queries.txt
