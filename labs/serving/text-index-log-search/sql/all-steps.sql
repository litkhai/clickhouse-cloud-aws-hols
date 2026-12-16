-- ti_lab text-index lab, ClickHouse Cloud 26.8.1.969 (ap-northeast-2), run 2026-12-16 UTC
-- 1) tokenizer checks
SELECT tokens('로그인 기록 실패 workspaceId=123 7f3a9c21 사업자등록', 'splitByNonAlpha');
SELECT tokens('로그인 기록', 'ngrams', 3);
SELECT tokens('로그인 기록 실패 workspaceId=123 7f3a9c21 사업자등록', 'asciiCJK');
SELECT tokens('로그인 기록 실패 workspaceId=123', 'splitByString');
SELECT tokensForLikePattern('%로그인 기록%', 'splitByNonAlpha'), tokensForLikePattern('% 로그인 기록 %', 'splitByNonAlpha'), tokensForLikePattern('%7f3a9c21%', 'splitByNonAlpha'), tokensForLikePattern('%로그인 기록%', 'ngrams', 3);

-- 2) DDL as initially created (logs_text later had the index dropped, data copied, index re-added and materialized; see 4)
CREATE DATABASE IF NOT EXISTS ti_lab;

CREATE TABLE ti_lab.logs_plain
(
    ts DateTime64(3, 'UTC'),
    service LowCardinality(String),
    level LowCardinality(String),
    message String
)
ENGINE = MergeTree
PARTITION BY toDate(ts)
ORDER BY (service, ts);

CREATE TABLE ti_lab.logs_text
(
    ts DateTime64(3, 'UTC'),
    service LowCardinality(String),
    level LowCardinality(String),
    message String,
    INDEX idx_message message TYPE text(tokenizer = splitByNonAlpha)
)
ENGINE = MergeTree
PARTITION BY toDate(ts)
ORDER BY (service, ts);

-- 3) generator (rows 0..99,999,999 inserted into logs_plain in 10 batches of 10M: FROM numbers(b*10000000, 10000000), min_insert_block_size_rows=1000000)
INSERT INTO ti_lab.logs_plain
SELECT
  toDateTime64('2026-11-16 00:00:00', 3, 'UTC') + toIntervalMillisecond(intDiv(number * 2592000000, 100000000) + (cityHash64(number, 1) % 997)) AS ts,
  toLowCardinality(if(cityHash64(number, 2) % 100 < 40, 'batch-a',
     ['api-gateway','auth-svc','billing','batch-b','notify','search','order-svc','payment','user-svc','report',
      'scheduler','ingest','export','admin-web','mobile-bff','crawler','etl-loader','audit','cache-sync'][(cityHash64(number, 3) % 19) + 1])) AS service,
  toLowCardinality(multiIf(cityHash64(number, 4) % 100 < 80, 'INFO', cityHash64(number, 4) % 100 < 92, 'WARN', cityHash64(number, 4) % 100 < 97, 'ERROR', 'DEBUG')) AS level,
  concat(
    level, ' ', service, ' [', ['main','worker-1','worker-2','worker-3','scheduler-1','io-4','http-nio-8080-exec-7'][(cityHash64(number,5) % 7) + 1], '] ',
    ['c.k.batch.JobRunner','c.k.api.AuthFilter','c.k.svc.OrderService','c.k.svc.PaymentClient','c.k.io.S3Uploader','c.k.db.TxManager','c.k.ws.SessionHandler','c.k.etl.Loader'][(cityHash64(number,6) % 8) + 1],
    ' - traceId=', lower(hex(cityHash64(number, 7))),
    ' spanId=', substring(lower(hex(cityHash64(number, 8))), 1, 8),
    ' reqId=', lower(concat(substring(hex(cityHash64(number, 9)),1,8),'-',substring(hex(cityHash64(number, 9)),9,4),'-4',substring(hex(cityHash64(number, 10)),1,3),'-a',substring(hex(cityHash64(number, 10)),4,3),'-',substring(hex(cityHash64(number, 10)),7,10),substring(hex(cityHash64(number, 9)),13,2))),
    ' userId=', toString(cityHash64(number, 11) % 5000000),
    ' workspaceId=', toString(cityHash64(number, 12) % 20000),
    ' path=/api/v', toString(1 + cityHash64(number,13) % 3), '/', ['orders','users','login','payments','reports','batch/jobs','files/upload','search','settings','notifications'][(cityHash64(number,14) % 10) + 1],
    ' status=', toString([200,200,200,200,201,204,302,400,401,403,404,409,500,502,503][(cityHash64(number,15) % 15) + 1]),
    ' latencyMs=', toString(cityHash64(number,16) % 3000),
    ' msg="',
      ['요청 수신','응답 전송','세션 생성','세션 만료','토큰 갱신','캐시 적중','캐시 미스','파일 업로드 시작','파일 업로드 종료','주문 생성','주문 취소','결제 승인','결제 거절','사용자 조회','권한 확인','권한 없음','재시도 예정','연결 재설정','쿼리 실행','쿼리 지연','로그인 성공','로그인 시도','세션 기록 저장','감사 기록 전송','이메일 발송','알림 큐 적재','정산 집계','리포트 생성','외부 API 호출','타임아웃 발생'][(cityHash64(number,17) % 30) + 1],
      ' | ',
      ['사용자','관리자','시스템','배치작업','외부연동','파트너','고객센터','모바일','웹','내부도구'][(cityHash64(number,18) % 10) + 1], ' ',
      ['요청','이벤트','작업','트랜잭션','메시지','레코드','파일','세션'][(cityHash64(number,19) % 8) + 1], ' ',
      toString(cityHash64(number,20) % 100000), '건',
      if(cityHash64(number, 101) % 1000000 = 0, ' | 로그인 기록 조회 요청', ''),
      if(cityHash64(number, 102) % 1000 = 0, ' | 배치 실패 재처리 필요', ''),
      if(cityHash64(number, 103) % 10 = 0, ' | 처리 완료', ''),
      if(cityHash64(number, 104) % 10000000 = 0, concat(' | txKey=7f3a9c21', if(number % 2 = 0, ' 사업자등록 번호 검증', '')), ''),
      if(cityHash64(number, 105) % 100000 = 0, ' | 사업자등록 정보 마스킹', ''),
    '"',
    ' host=ip-10-', toString(cityHash64(number,21) % 255), '-', toString(cityHash64(number,22) % 255), '.ap-northeast-2.compute.internal',
    ' pod=', service, '-', substring(lower(hex(cityHash64(number,23))),1,10), '-', substring(lower(hex(cityHash64(number,24))),1,5),
    arrayStringConcat(arrayMap(i -> concat(' ', ['attr.region','attr.zone','attr.tenant','attr.client','attr.version','attr.retry','attr.queue','attr.shard','attr.partner','attr.channel','attr.device','attr.locale'][((cityHash64(number, 30 + i) % 12) + 1)], '=', ['ap-northeast-2','seoul','prod','v2.14.3','kr','mobile','web','android','ios','ko-KR','queue-high','queue-low','shard-07','partner-x','retry-0','retry-1'][((cityHash64(number, 60 + i) % 16) + 1)], '_', toString(cityHash64(number, 90 + i) % 1000)), range(cityHash64(number, 25) % 12)))
  ) AS message
FROM numbers(0, 10000000); -- repeated for offsets 10M..90M

-- 4) logs_text load path actually used (direct inserts with the index were ~35-60k rows/s and hit MEMORY_LIMIT_EXCEEDED on 2 vCPU / 8 GiB replicas)
ALTER TABLE ti_lab.logs_text DROP INDEX idx_message;
INSERT INTO ti_lab.logs_text SELECT * FROM ti_lab.logs_plain WHERE toDate(ts) <= '2026-11-26';
INSERT INTO ti_lab.logs_text SELECT * FROM ti_lab.logs_plain WHERE toDate(ts) BETWEEN '2026-11-27' AND '2026-12-06';
INSERT INTO ti_lab.logs_text SELECT * FROM ti_lab.logs_plain WHERE toDate(ts) >= '2026-12-07';
SELECT 'plain', count(), sum(cityHash64(ts, service, level, message)) FROM ti_lab.logs_plain UNION ALL SELECT 'text', count(), sum(cityHash64(ts, service, level, message)) FROM ti_lab.logs_text;
ALTER TABLE ti_lab.logs_text ADD INDEX idx_message message TYPE text(tokenizer = splitByNonAlpha);
ALTER TABLE ti_lab.logs_text MATERIALIZE INDEX idx_message;

-- 5) sizes
SELECT table, count(), sum(rows), sum(data_compressed_bytes), sum(data_uncompressed_bytes), sum(bytes_on_disk), sum(secondary_indices_compressed_bytes), sum(secondary_indices_uncompressed_bytes) FROM system.parts WHERE database='ti_lab' AND active GROUP BY table;
SELECT table, name, type_full, granularity, data_compressed_bytes, data_uncompressed_bytes FROM system.data_skipping_indices WHERE database='ti_lab';

-- 6) measured queries (each run twice with query_id ti_<id>_<table>_r<1|2>_v1; EXPLAIN indexes = 1 run once per query/table)
-- a_like_rare on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%로그인 기록%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- a_like_rare on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%로그인 기록%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- a2_like_padded_rare on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '% 로그인 기록 %') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- a2_like_padded_rare on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '% 로그인 기록 %') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- b_position_rare on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (position(message, '로그인 기록') > 0) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- b_position_rare on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (position(message, '로그인 기록') > 0) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- c1_hasAllTokens_rare on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasAllTokens(message, ['로그인', '기록'])) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- c1_hasAllTokens_rare on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasAllTokens(message, ['로그인', '기록'])) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- c2_hasToken_and_rare on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasToken(message, '로그인') AND hasToken(message, '기록')) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- c2_hasToken_and_rare on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasToken(message, '로그인') AND hasToken(message, '기록')) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- c3_hasAllTokens_plus_like_rare on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasAllTokens(message, ['로그인', '기록']) AND message LIKE '%로그인 기록%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- c3_hasAllTokens_plus_like_rare on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasAllTokens(message, ['로그인', '기록']) AND message LIKE '%로그인 기록%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- c4_hasToken_single_common on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasToken(message, '로그인')) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- c4_hasToken_single_common on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasToken(message, '로그인')) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- d1_like_id on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%7f3a9c21%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- d1_like_id on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%7f3a9c21%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- d2_hasToken_id on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasToken(message, '7f3a9c21')) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- d2_hasToken_id on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasToken(message, '7f3a9c21')) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- e1_like_medium on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%배치 실패%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- e1_like_medium on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%배치 실패%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- e2_hasAllTokens_medium on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasAllTokens(message, ['배치', '실패'])) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- e2_hasAllTokens_medium on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasAllTokens(message, ['배치', '실패'])) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- e3_like_common on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%처리 완료%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- e3_like_common on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%처리 완료%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- e4_hasAllTokens_common on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasAllTokens(message, ['처리', '완료'])) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- e4_hasAllTokens_common on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasAllTokens(message, ['처리', '완료'])) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- f1_like_rare_30d on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-11-16 00:00:00' AND (message LIKE '%로그인 기록%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- f1_like_rare_30d on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-11-16 00:00:00' AND (message LIKE '%로그인 기록%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- f2_hasAllTokens_rare_30d on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-11-16 00:00:00' AND (hasAllTokens(message, ['로그인', '기록'])) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- f2_hasAllTokens_rare_30d on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-11-16 00:00:00' AND (hasAllTokens(message, ['로그인', '기록'])) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- g1_position_two_terms on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (position(message, '사업자등록') > 0 AND position(message, '7f3a9c21') > 0) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- g1_position_two_terms on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (position(message, '사업자등록') > 0 AND position(message, '7f3a9c21') > 0) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- g2_hasAllTokens_two_terms on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasAllTokens(message, ['사업자등록', '7f3a9c21'])) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- g2_hasAllTokens_two_terms on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasAllTokens(message, ['사업자등록', '7f3a9c21'])) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- d3_like_id_30d on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-11-16 00:00:00' AND (message LIKE '%7f3a9c21%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- d3_like_id_30d on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-11-16 00:00:00' AND (message LIKE '%7f3a9c21%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- d4_hasToken_id_30d on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-11-16 00:00:00' AND (hasToken(message, '7f3a9c21')) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- d4_hasToken_id_30d on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-11-16 00:00:00' AND (hasToken(message, '7f3a9c21')) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- g3_position_two_terms_30d on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-11-16 00:00:00' AND (position(message, '사업자등록') > 0 AND position(message, '7f3a9c21') > 0) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- g3_position_two_terms_30d on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-11-16 00:00:00' AND (position(message, '사업자등록') > 0 AND position(message, '7f3a9c21') > 0) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- g4_hasAllTokens_two_terms_30d on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-11-16 00:00:00' AND (hasAllTokens(message, ['사업자등록', '7f3a9c21'])) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- g4_hasAllTokens_two_terms_30d on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-11-16 00:00:00' AND (hasAllTokens(message, ['사업자등록', '7f3a9c21'])) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;

-- measurement collection
SELECT
  query_id,
  formatDateTime(event_time, '%Y-%m-%dT%H:%i:%SZ', 'UTC') AS event_time_utc,
  hostName() AS replica,
  read_rows,
  read_bytes,
  formatReadableSize(read_bytes) AS read_size,
  query_duration_ms,
  ProfileEvents['SelectedParts'] AS sel_parts,
  ProfileEvents['SelectedMarks'] AS sel_marks,
  ProfileEvents['SelectedMarksTotal'] AS sel_marks_total,
  result_rows
FROM clusterAllReplicas(default, system.query_log)
WHERE type = 'QueryFinish' AND query_id LIKE concat('ti\\_%\\_', {tag:String}) AND event_date = today()
ORDER BY event_time
FORMAT TSVWithNames
