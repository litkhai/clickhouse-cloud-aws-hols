#!/bin/bash
# Runs queries-ngram.txt twice per table; query_id = ti_<id>_<table>_r<run>_<tag>
set -a; source "$(dirname "$0")/.env"; set +a
DIR=$(dirname "$0"); TAG=$1; OUT=$DIR/results/ngram_raw_results_$TAG.tsv; EXP=$DIR/results/ngram_explain_$TAG.txt; SQL=$DIR/results/ngram_queries_$TAG.sql
ch(){ clickhouse client --host "$CH_HOST" --secure --user "$CH_USER" --password "$CH_PASSWORD" "$@" 2>&1 | grep -v azure_validate; }
: > $OUT; : > $EXP; : > $SQL
W="2026-12-09 00:00:00"
while IFS='|' read -r id pred scope; do
  [ -z "$id" ] && continue
  if [ "$scope" = "ngram" ]; then TABLES="logs_ngram"; else TABLES="logs_plain logs_text logs_ngram"; fi
  for T in $TABLES; do
    Q="SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.$T WHERE service = 'batch-a' AND ts >= '$W' AND ($pred) SETTINGS use_query_cache = 0, use_query_condition_cache = 0"
    echo "-- $id on $T" >> $SQL; echo "$Q;" >> $SQL
    for r in 1 2; do
      qid="ti_${id}_${T}_r${r}_${TAG}"
      res=$(ch --query_id "$qid" --log_comment "ti_lab_$id" -q "$Q" | tr '\n' ' ')
      echo -e "$id\t$T\t$r\t$qid\t$(date -u +%FT%TZ)\t$res" >> $OUT
    done
    echo "===== $id on $T =====" >> $EXP
    ch -q "EXPLAIN indexes = 1 $Q" >> $EXP
  done
done < $DIR/queries-ngram.txt
