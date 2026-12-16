# Text index for substring search in Korean logs — `LIKE '%…%'`, `hasAllTokens`, word vs ngram tokenizer

> **Last run: 2026-12-16** — ClickHouse Cloud 26.8.1.969 (an existing service, AWS `ap-northeast-2`, 2 replicas; the service autoscaled on its own from 2 vCPU / 8 GiB to 4 vCPU / 16 GiB per replica during the load, and to 8 vCPU / 32 GiB before the ngram runs). 100,000,000 generated log rows in two tables (no index, `splitByNonAlpha` text index), every query twice with the query cache and the query condition cache off. The `ngrams(3)` table holds the 7-day window only (23,333,351 rows). Run records: [`results/RUN-2026-12-16.md`](results/RUN-2026-12-16.md), [`results/RUN-2026-12-16-ngram.md`](results/RUN-2026-12-16-ngram.md). Not measured: cold cache, `SELECT *`-style row output, ClickStack/HyperDX screens.
>
> **마지막 실행: 2026-12-16** — ClickHouse Cloud 26.8.1.969(기존 서비스, AWS `ap-northeast-2`, 레플리카 2개. 적재 중에 서비스가 스스로 레플리카당 2 vCPU / 8 GiB에서 4 vCPU / 16 GiB로, ngram 측정 전에는 8 vCPU / 32 GiB로 커졌다). 생성한 로그 1억 행을 두 테이블(인덱스 없음, `splitByNonAlpha` 텍스트 인덱스)에 넣고, 쿼리마다 쿼리 캐시와 query condition cache를 끄고 두 번 실행했다. `ngrams(3)` 테이블은 7일 구간(23,333,351행)만 담았다. 실행 기록: [`results/RUN-2026-12-16.md`](results/RUN-2026-12-16.md), [`results/RUN-2026-12-16-ngram.md`](results/RUN-2026-12-16-ngram.md). 재지 않은 것: 콜드 캐시, `SELECT *` 같은 행 출력, ClickStack/HyperDX 화면.

[English](#english) | [한국어](#한국어)

## English

> **Related notes**: [Does a Text Index Speed Up LIKE '%…%'? Measured on 100 M Korean Log Rows](https://clickhouse.litkhai.dev/en/articles/feature/text-index-like-search/)

Log search screens and ad-hoc SQL often filter a raw message column with `LIKE '%…%'` or `position()` after a service and time filter, and then read every byte of that column in the time range. This lab measures what a text index (`TYPE text`) changes for those searches on Korean log messages, with two tokenizers, and what it costs in size.

### Answer

- **With the word tokenizer (`splitByNonAlpha`), `LIKE '%…%'` reads everything.** The words next to `%` may be partial, so the pattern yields no tokens (`tokensForLikePattern` = `[]`) and no granule is skipped: 4.19 GiB read for 4.22 GiB without an index. `position()` does not use the index either.
- **The same index cuts reads when the query uses token functions.** `hasAllTokens(message, ['로그인', '기록'])` on a 1-in-a-million phrase read 41.7 MiB instead of 4.22 GiB (7 days), and 174 MiB instead of 18.1 GiB (30 days). A space-padded `LIKE '% 로그인 기록 %'` gives the same tokens and the same cut. Results matched the unindexed table row for row.
- **With the `ngrams(3)` tokenizer, `LIKE '%…%'` itself uses the index.** The pattern becomes 3-grams, and the rare phrase read 41.7 MiB instead of 4.22 GiB; a 1-in-100,000 word read 315 MiB instead of 4.23 GiB. `position()`, `ILIKE` and `lower(message) LIKE` still read everything.
- **Only rare terms skip anything.** A term in 1 of 1,000 rows (about 8 per 8,192-row granule) or more often skipped nothing with either tokenizer. Narrowing the time range is still what bounds a search for a common term.
- **Size.** The word index was 0.88 × the compressed data (10.65 GiB for 12.13 GiB). The `ngrams(3)` index was 2.59 × (7.32 GiB for 2.83 GiB) and barely compressed. Both on synthetic data with many unique IDs per row (trace, span, request and user IDs, pod hashes).
- **Check the function with the ngram index.** `hasAllTokens(message, ['로그인', '기록'])` returned 0 rows on the ngram table (11 on the others): the array form takes each needle as one token, and `기록` (2 characters) is never a 3-gram. The string form `hasAllTokens(message, '로그인 기록')` tokenizes the needle with the index tokenizer and returned the right 11 rows, reading 41.7 MiB.
- **Turn off the query condition cache when you measure.** It is on by default and remembers which granules matched an identical filter on a replica: on the table with no index at all, a repeated search read 41.6 MiB instead of 4.22 GiB.

<img src="results/img/02-hasalltokens-cut.jpg" width="1512" alt="ClickHouse Cloud SQL console: hasAllTokens plus LIKE on logs_text, Read 90,112 rows (43.69 MB) in 25 ms, matched 11">

### Steps

```bash
cp env.example .env                     # a ClickHouse Cloud service you can load ~35 GiB into
# in the SQL console or clickhouse client: sql/10-tables.sql, then
./load.sh logs_plain 0 1 1000000        # 10 batches of 10 M rows from sql/20-gen-select.sql
# logs_text: copy from logs_plain without the index, then ADD INDEX + MATERIALIZE INDEX (sql/all-steps.sql, section 4)
./run_queries.sh v3                     # queries.txt on both tables, twice, query_id ti_<id>_<table>_r<n>_v3
# rows/bytes/ms from system.query_log: sql/40-collect.sql with {tag:String} = 'v3'
# ngram variant: sql/11-table-ngram.sql, load one day at a time from logs_plain (ts >= '2026-12-09'), then
./run_queries_ngram.sh ng1
# when done, in SQL: DROP DATABASE ti_lab   (about 35 GiB of storage while it exists)
```

Direct inserts into the indexed table on 2 vCPU / 8 GiB replicas ran at 35–60 k rows/s and failed with `MEMORY_LIMIT_EXCEEDED` when run in parallel, so `logs_text` was filled by copying and then materializing the index.

### Results (7 days, `service = 'batch-a'`, warm run, bytes read)

| Search | No index | `splitByNonAlpha` | `ngrams(3)` |
|---|---|---|---|
| `LIKE '%로그인 기록%'` (1 in 1 M rows) | 4.22 GiB | 4.19 GiB | **41.7 MiB** |
| `hasAllTokens(message, ['로그인', '기록'])` | 4.22 GiB | **41.7 MiB** | 0 rows (wrong form for ngram) |
| `hasAllTokens(message, '로그인 기록')` | 4.22 GiB | **41.7 MiB** | **41.7 MiB** |
| `LIKE '%사업자등록%'` (1 in 100 k) | 4.23 GiB | 4.20 GiB | **314.5 MiB** |
| `LIKE '%배치 실패%'` (1 in 1,000) | 4.30 GiB | 4.27 GiB | 4.25 GiB |
| `LIKE '%처리 완료%'` (1 in 10) | 4.30 GiB | 4.27 GiB | 4.25 GiB |
| `position(message, '로그인 기록') > 0` | 4.22 GiB | 4.19 GiB | 4.16 GiB |
| Index size / compressed data | — | 0.88 | 2.59 |

Times are in the run records; they varied 785–4,768 ms for the same full scan, so compare bytes. The planted ID and one Korean word were different strings of the same length in the measured run (see the note at the top of each run record).

<img src="results/img/01-like-no-cut.jpg" width="1512" alt="SQL console: LIKE '%로그인 기록%' on logs_text with the splitByNonAlpha index, Read 9,476,563 rows (4.50 GB), 972 ms, matched 11">

<img src="results/img/04-ngram-like-cut.jpg" width="1126" alt="SQL console: the same LIKE on logs_ngram with the ngrams(3) index, Read 90,112 rows (43.72 MB), 31 ms, matched 11, same checksum">

<img src="results/img/03-index-size.jpg" width="1512" alt="SQL console: system.parts for ti_lab, logs_plain 12.13 GiB data and no index, logs_text 12.13 GiB data plus a 10.65 GiB text index, 22.78 GiB on disk">

## 한국어

> **관련 노트**: [텍스트 인덱스는 LIKE '%…%'를 빠르게 할까: 한국어 로그 1억 행으로 재 보기](https://clickhouse.litkhai.dev/articles/feature/text-index-like-search/)

로그 검색 화면이나 직접 쓰는 SQL은 서비스와 시간으로 거른 뒤 원본 메시지 컬럼을 `LIKE '%…%'`나 `position()`으로 찾는 경우가 많고, 그러면 시간 범위 안의 그 컬럼을 전부 읽는다. 이 실습은 한국어 로그 메시지에서 텍스트 인덱스(`TYPE text`)가 이런 검색에 무엇을 바꾸는지 두 토크나이저로 재고, 크기 비용도 잰다.

### 답

- **단어 토크나이저(`splitByNonAlpha`)에서 `LIKE '%…%'`는 전부 읽는다.** `%`에 붙은 단어는 일부일 수 있어서 패턴에서 토큰이 나오지 않고(`tokensForLikePattern` = `[]`) 건너뛰는 granule이 없다. 인덱스 없이 4.22 GiB, 인덱스가 있어도 4.19 GiB. `position()`도 인덱스를 쓰지 않는다.
- **같은 인덱스로도 토큰 함수를 쓰면 줄어든다.** 백만 행에 하나 나오는 문구에 `hasAllTokens(message, ['로그인', '기록'])`를 쓰면 4.22 GiB 대신 41.7 MiB(7일), 18.1 GiB 대신 174 MiB(30일)를 읽었다. 앞뒤에 공백을 둔 `LIKE '% 로그인 기록 %'`도 같은 토큰이 나와 같이 줄었다. 결과는 인덱스 없는 테이블과 행 단위로 같았다.
- **`ngrams(3)` 토크나이저에서는 `LIKE '%…%'` 자체가 인덱스를 쓴다.** 패턴이 세 글자 조각이 되어, 같은 문구가 4.22 GiB 대신 41.7 MiB를, 10만 행에 하나인 단어가 4.23 GiB 대신 315 MiB를 읽었다. `position()`, `ILIKE`, `lower(message) LIKE`는 여전히 전부 읽는다.
- **드문 검색어만 건너뛴다.** 1,000행에 하나(8,192행 granule마다 약 8개) 이상 나오는 검색어는 두 토크나이저 모두 건너뛴 것이 없었다. 흔한 검색어는 여전히 시간 범위를 좁히는 것이 읽는 양을 정한다.
- **크기.** 단어 인덱스는 압축 데이터의 0.88배(12.13 GiB에 10.65 GiB), `ngrams(3)` 인덱스는 2.59배(2.83 GiB에 7.32 GiB)였고 거의 압축되지 않았다. 행마다 고유 ID(trace·span·request·user ID, pod 해시)가 많은 합성 데이터의 값이다.
- **ngram 인덱스에서는 함수 형태를 확인한다.** ngram 테이블에서 `hasAllTokens(message, ['로그인', '기록'])`는 0행이었다(다른 테이블은 11행). 배열 형태는 검색어 하나를 토큰 하나로 쓰는데, 두 글자인 `기록`은 세 글자 조각이 될 수 없다. 문자열 형태 `hasAllTokens(message, '로그인 기록')`는 검색어를 인덱스 토크나이저로 잘라 11행을 맞게 돌려줬고 41.7 MiB를 읽었다.
- **잴 때는 query condition cache를 끈다.** 기본으로 켜져 있고, 레플리카마다 같은 필터에서 맞았던 granule을 기억한다. 인덱스가 전혀 없는 테이블에서도 같은 검색을 반복하면 4.22 GiB 대신 41.6 MiB를 읽었다.

<img src="results/img/02-hasalltokens-cut.jpg" width="1512" alt="ClickHouse Cloud SQL 콘솔: logs_text에서 hasAllTokens와 LIKE, 90,112행(43.69 MB) 읽음, 25 ms, 11건">

### 실행

위 English 절의 명령과 같다. 인덱스가 있는 테이블에 바로 넣으면 2 vCPU / 8 GiB 레플리카에서 초당 3.5만~6만 행이었고, 병렬로 돌리면 `MEMORY_LIMIT_EXCEEDED`로 실패했다. 그래서 `logs_text`는 인덱스 없이 복사한 뒤 인덱스를 materialize했다. 다 쓰면 `DROP DATABASE ti_lab`(약 35 GiB).

### 결과 (7일, `service = 'batch-a'`, 두 번째 실행, 읽은 바이트)

| 검색 | 인덱스 없음 | `splitByNonAlpha` | `ngrams(3)` |
|---|---|---|---|
| `LIKE '%로그인 기록%'`(100만 행에 1) | 4.22 GiB | 4.19 GiB | **41.7 MiB** |
| `hasAllTokens(message, ['로그인', '기록'])` | 4.22 GiB | **41.7 MiB** | 0행(ngram에 맞지 않는 형태) |
| `hasAllTokens(message, '로그인 기록')` | 4.22 GiB | **41.7 MiB** | **41.7 MiB** |
| `LIKE '%사업자등록%'`(10만 행에 1) | 4.23 GiB | 4.20 GiB | **314.5 MiB** |
| `LIKE '%배치 실패%'`(1,000행에 1) | 4.30 GiB | 4.27 GiB | 4.25 GiB |
| `LIKE '%처리 완료%'`(10행에 1) | 4.30 GiB | 4.27 GiB | 4.25 GiB |
| `position(message, '로그인 기록') > 0` | 4.22 GiB | 4.19 GiB | 4.16 GiB |
| 인덱스 크기 / 압축 데이터 | — | 0.88 | 2.59 |

시간은 실행 기록에 있다. 같은 전체 스캔도 785~4,768 ms로 흔들려서 바이트로 비교한다. 측정 때 심은 ID와 한국어 단어 하나는 같은 길이의 다른 문자열이었다(각 실행 기록 맨 위 참고).

<img src="results/img/01-like-no-cut.jpg" width="1512" alt="SQL 콘솔: splitByNonAlpha 인덱스가 있는 logs_text에서 LIKE '%로그인 기록%', 9,476,563행(4.50 GB) 읽음, 972 ms, 11건">

<img src="results/img/04-ngram-like-cut.jpg" width="1126" alt="SQL 콘솔: ngrams(3) 인덱스가 있는 logs_ngram에서 같은 LIKE, 90,112행(43.72 MB) 읽음, 31 ms, 11건, 같은 체크섬">

<img src="results/img/03-index-size.jpg" width="1512" alt="SQL 콘솔: ti_lab의 system.parts, logs_plain 데이터 12.13 GiB 인덱스 없음, logs_text 데이터 12.13 GiB에 텍스트 인덱스 10.65 GiB, 디스크 22.78 GiB">
