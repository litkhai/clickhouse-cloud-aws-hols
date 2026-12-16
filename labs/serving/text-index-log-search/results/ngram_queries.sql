-- DDL
CREATE TABLE ti_lab.logs_ngram
(
    ts DateTime64(3, 'UTC'),
    service LowCardinality(String),
    level LowCardinality(String),
    message String,
    INDEX idx_message message TYPE text(tokenizer = ngrams(3))
)
ENGINE = MergeTree
PARTITION BY toDate(ts)
ORDER BY (service, ts)
;

-- Load (one day per INSERT, max_insert_threads=1), DD = 09..15, then a final INSERT with ts >= '2026-12-16 00:00:00'
INSERT INTO ti_lab.logs_ngram SELECT * FROM ti_lab.logs_plain WHERE ts >= '2026-12-DD 00:00:00' AND ts < '2026-12-(DD+1) 00:00:00';

-- Tokenizer
SELECT tokensForLikePattern('%로그인 기록%', 'ngrams', 3);

-- Measured queries: each run twice, plus EXPLAIN indexes = 1 <same query>
-- n1_like_rare on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%로그인 기록%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n1_like_rare on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%로그인 기록%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n1_like_rare on logs_ngram
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_ngram WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%로그인 기록%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n2_like_medium on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%배치 실패%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n2_like_medium on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%배치 실패%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n2_like_medium on logs_ngram
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_ngram WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%배치 실패%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n3_like_common on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%처리 완료%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n3_like_common on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%처리 완료%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n3_like_common on logs_ngram
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_ngram WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%처리 완료%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n4_like_id on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%7f3a9c21%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n4_like_id on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%7f3a9c21%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n4_like_id on logs_ngram
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_ngram WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%7f3a9c21%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n5_like_word on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%사업자등록%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n5_like_word on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%사업자등록%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n5_like_word on logs_ngram
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_ngram WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message LIKE '%사업자등록%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n6_position_rare on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (position(message, '로그인 기록') > 0) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n6_position_rare on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (position(message, '로그인 기록') > 0) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n6_position_rare on logs_ngram
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_ngram WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (position(message, '로그인 기록') > 0) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n7_hasAllTokens_rare on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasAllTokens(message, ['로그인', '기록'])) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n7_hasAllTokens_rare on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasAllTokens(message, ['로그인', '기록'])) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n7_hasAllTokens_rare on logs_ngram
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_ngram WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasAllTokens(message, ['로그인', '기록'])) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n8_ilike_rare on logs_ngram
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_ngram WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (message ILIKE '%로그인 기록%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n9_lower_like_rare on logs_ngram
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_ngram WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (lower(message) LIKE '%로그인 기록%') SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n10_hasAllTokens_string_rare on logs_plain
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_plain WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasAllTokens(message, '로그인 기록')) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n10_hasAllTokens_string_rare on logs_text
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_text WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasAllTokens(message, '로그인 기록')) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;
-- n10_hasAllTokens_string_rare on logs_ngram
SELECT count() AS matched_rows, sum(cityHash64(message)) AS checksum FROM ti_lab.logs_ngram WHERE service = 'batch-a' AND ts >= '2026-12-09 00:00:00' AND (hasAllTokens(message, '로그인 기록')) SETTINGS use_query_cache = 0, use_query_condition_cache = 0;

-- Diagnostics on logs_ngram (single run, results in ngram_results.md)
-- hasAllTokens(message, ['로그인', '기록']) , use_skip_indexes = 0
-- hasAllTokens(message, ['로그인']) 
-- hasAllTokens(message, '로그인 기록') 
-- hasAllTokens(message, '로그인 기록') , use_skip_indexes = 0
-- hasAllTokens(message, tokens('로그인 기록', 'ngrams', 3)) 
