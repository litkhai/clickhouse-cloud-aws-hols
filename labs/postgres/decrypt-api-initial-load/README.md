# Initial load through a decrypt API: rehearsal

[English](#english) | [한국어](#한국어)

## English

[`../clickpipes-decrypt-api-refresh`](../clickpipes-decrypt-api-refresh/) decrypts CDC rows in a refreshable MV whose
executable UDF calls an application-owned batch decrypt API. That lab ran with a few thousand rows. The first refresh
after the initial snapshot has to send every row through the API, so this lab rehearses that load locally: 1,000,000
ciphertext rows, a mock API with a fixed latency and a concurrency limit, CDC rows arriving during the load, and the
knobs that set the call rate (`--cpus`, `max_threads`, UDF workers).

### What runs

| Piece | Here |
|---|---|
| ClickHouse | `clickhouse/clickhouse-server:26.8.39.19` + Python 3 (`Dockerfile`), `--memory 8g`, `--cpus` per run |
| Source | `raw.users`: 1,000,000 rows, 40 properties each, `'v1:' + JSON` as the ciphertext (`sql/01_schema_load.sql`) |
| UDF | `udf/main.py`: the parent lab's UDF, batches of 500 rows, `workers` batches at a time per block, HTTP 429 / 5xx retried with backoff (0.25 s doubling, 8 tries) |
| Refreshable MV | `sql/02_rmv.sql`: the parent lab's watermark + anti-join, `REFRESH EVERY 10 SECOND APPEND`, `max_threads` per run, `max_block_size` 8192 |
| Mock API | `mock/mock_api.py` on the host: 200 ms + 40 µs per row (±15 %), at most 32 requests at once, a request with no free slot gets 429 at once; optional 500s |
| CDC | 200 new rows every 5 s from the start of the load until 60 s after it |
| Measures | snapshot time = first second the 1M rows are visible (1 s polling into `app.visible`); CDC lag per row = first poll that sees it minus `_peerdb_synced_at`; API side from the mock's request log (`bin/summarize.py`) |

Concurrent API calls can reach `max_threads × workers`: the query runs the UDF once per block in each thread.

### Results (2026-12-13, local Docker on a 12-CPU laptop VM, single runs)

| Run | CPUs | `max_threads` | UDF workers | Snapshot (1M rows) | Rows/s | API calls/s during snapshot | p50 / p95 / p99 | 429 | 500 | Retries | Peak concurrency | CDC lag max during snapshot | CDC lag p50 / max after |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| c2mt2 | 2 | 2 | 4 | 261.6 s | 3,823 | 8.1 | 234 / 266 / 276 ms | 0 | 0 | 18 | 8 | 263.6 s | 5.1 / 8.1 s |
| c4mt4 | 4 | 4 | 4 | 199.3 s | 5,017 | 10.6 | 234 / 266 / 278 ms | 0 | 0 | 30 | 16 | 201.1 s | 3.1 / 8.1 s |
| c4mt16 | 4 | 16 | 4 | 155.5 s | 6,433 | 13.6 | 235 / 272 / 308 ms | 0 | 0 | 74 | 24 | 156.2 s | 7.2 / 10.2 s |
| c8mt8 | 8 | 8 | 4 | **79.3 s** | **12,615** | 26.5 | 235 / 268 / 288 ms | 0 | 0 | 86 | 24 | 79.7 s | 6.4 / 9.4 s |
| c8mt8w8 | 8 | 8 | 8 | 128.2 s | 7,803 | 16.5 | 238 / 276 / 305 ms | 14 (0.7 %) | 0 | 330 | 34 | 127.9 s | 7.7 / 8.8 s |
| c4mt4f2 | 4 | 4 | 4, API fails 2 % | 167.2 s | 5,981 | 12.6 | 232 / 265 / 276 ms | 0 | 35 | 60 | 16 | 168.1 s | 5.7 / 9.2 s |

Calls/s during the snapshot = ~2,000 calls (1M rows / 500) divided by the snapshot time. All runs decrypted every row
(`app.users` = source rows, 40 JSON paths). Raw output: `results/2026-12-13.txt`.

### Findings

1. **The ClickHouse side set the pace, not the API.** The mock could serve 32 calls at once at ~235 ms, about 130
   calls/s; the runs reached 8–27. Going from 2 to 4 to 8 CPUs took the load from 262 s to 199 s to 79 s. The UDF's
   Python process per block, JSON in and out, and the `JSON` cast all run on the service's CPUs.
2. **More concurrency than the API allows makes the load slower.** Doubling the UDF workers at 8 CPUs (up to 64 calls
   at once against a limit of 32) gave 14 × 429 and 330 retries with backoff, and the load took 128 s instead of 79 s.
   Keep `max_threads × workers` at or under the API's limit.
3. **Failures are absorbed by the retries.** With 2 % of calls answering 500, all 1M rows still arrived; 35 failed
   calls were retried and the load time stayed in the range of the other 4-CPU runs.
4. **CDC waits for the snapshot.** A refreshable MV runs one refresh at a time, so CDC rows that arrive during the
   initial load become visible when the load's refresh ends: the worst lag equals the load time (80–264 s here).
   After it, the 10 s refresh brings lag back to 3–8 s p50 and 8–10 s at most.
5. **Some retries are the mock's, not the API's.** Retries also happened with no 429 or 500 in the log (18–86 per run):
   the first try never reached the handler, most likely refused at the mock's small listen backlog
   (`ThreadingHTTPServer`, queue 5). A real API front door would not refuse those; not checked further.

### Larger volume (estimate)

At the 8-CPU rate (12,600 rows/s, linear, the same row size), 10M rows would take ~13 minutes and 100M ~2.2 hours, with
CDC lag up to that long during the load. A larger service or more replicas raise the rate only up to the API's limit
(finding 2). These are projections from one local run each, not measurements.

### What this does not show

- Not run on ClickHouse Cloud. Cloud runs the UDF in its own sandbox, and the API sits across the network; a Cloud run
  at a larger size needs a reachable mock API and an approved cost first.
- Single runs on a shared laptop: expect ±20 % (the 2 %-failure run was faster than the clean 4-CPU run).
- One row shape (40 properties) and one API latency model.

### Run

```bash
docker build -t decrypt-lab-ch:26.8.39.19 .
bin/run.sh c4mt4 4 4                 # name, cpus, max_threads [, api_limit=32, udf_workers=4, fail_pct=0]
bin/run.sh c8mt8w8 8 8 32 8 0
bin/run.sh c4mt4f2 4 4 32 4 2
```

`out/<name>/` keeps each run's request log and result (git-ignored). The script removes the container at the end.

## 한국어

[`../clickpipes-decrypt-api-refresh`](../clickpipes-decrypt-api-refresh/)는 refreshable MV의 실행형 UDF가 애플리케이션의 배치
복호화 API를 불러 CDC 행을 복호화합니다. 그 실습은 수천 행으로 돌았습니다. 초기 스냅샷 뒤 첫 refresh는 모든 행을 API로
보내야 하므로, 이 실습은 그 적재를 로컬에서 리허설합니다. 암호문 1,000,000행, 지연과 동시 처리 한도가 있는 mock API, 적재 중에
들어오는 CDC 행, 그리고 호출 속도를 정하는 손잡이(`--cpus`, `max_threads`, UDF worker)입니다.

### 구성

| 구성 요소 | 여기서는 |
|---|---|
| ClickHouse | `clickhouse/clickhouse-server:26.8.39.19` + Python 3(`Dockerfile`), `--memory 8g`, 실행마다 `--cpus` |
| 원본 | `raw.users`: 1,000,000행, 행마다 속성 40개, 암호문은 `'v1:' + JSON`(`sql/01_schema_load.sql`) |
| UDF | `udf/main.py`: 상위 실습의 UDF, 500행 배치, 블록마다 `workers`개 배치를 동시에, HTTP 429 / 5xx는 backoff로 재시도(0.25초부터 두 배, 8번) |
| Refreshable MV | `sql/02_rmv.sql`: 상위 실습의 watermark + anti-join, `REFRESH EVERY 10 SECOND APPEND`, 실행마다 `max_threads`, `max_block_size` 8192 |
| Mock API | 호스트의 `mock/mock_api.py`: 200 ms + 행당 40 µs(±15 %), 동시 요청 최대 32개, 빈 자리가 없으면 바로 429, 선택적으로 500 |
| CDC | 적재 시작부터 끝난 뒤 60초까지 5초마다 새 행 200개 |
| 측정 | 스냅샷 시간 = 100만 행이 처음 보인 초(`app.visible`에 1초 간격 기록), 행별 CDC 지연 = 그 행이 처음 보인 기록 − `_peerdb_synced_at`, API 쪽은 mock의 요청 로그(`bin/summarize.py`) |

동시 API 호출은 `max_threads × workers`까지 갈 수 있습니다. 쿼리는 스레드마다 블록 하나에 UDF를 한 번 실행합니다.

### 결과 (2026-12-13, 12 CPU 노트북 VM의 로컬 Docker, 실행마다 한 번)

수치는 위 English 표와 같습니다. 요약:

- 스냅샷(100만 행): 2 CPU 261.6초(3,823 rows/s), 4 CPU 199.3초, 4 CPU·`max_threads` 16 155.5초, 8 CPU 79.3초(12,615 rows/s).
- 8 CPU에서 UDF worker를 8로 늘리면 429 14건, 재시도 330번으로 128.2초로 오히려 느려졌습니다.
- API 실패 2 %에서도 모든 행이 들어왔습니다(500 35건 재시도).
- CDC 지연: 적재 중 최대 = 적재 시간(80–264초), 적재 뒤 p50 3–8초, 최대 8–10초.

### 발견

1. **속도를 정한 것은 API가 아니라 ClickHouse 쪽이었습니다.** mock은 약 235 ms로 동시 32개, 초당 약 130번을 받을 수 있었지만
   실행은 초당 8–27번이었습니다. CPU를 2 → 4 → 8로 늘리자 적재가 262초 → 199초 → 79초가 되었습니다. 블록마다 뜨는 UDF의
   Python 프로세스, JSON 입출력, `JSON` 캐스트가 모두 서비스 CPU에서 돕니다.
2. **API 한도보다 동시성이 크면 적재가 느려집니다.** 8 CPU에서 UDF worker를 두 배로(한도 32에 최대 64개 동시 호출) 하자 429
   14건과 backoff 재시도 330번이 생겨 79초가 128초가 되었습니다. `max_threads × workers`를 API 한도 이하로 두세요.
3. **실패는 재시도가 흡수합니다.** 호출 2 %가 500을 돌려줘도 100만 행이 모두 들어왔고, 실패 35건은 재시도되었으며 적재 시간은
   다른 4 CPU 실행과 같은 범위였습니다.
4. **CDC는 스냅샷을 기다립니다.** refreshable MV는 refresh를 한 번에 하나만 돌리므로, 초기 적재 중에 들어온 CDC 행은 적재
   refresh가 끝날 때 보입니다. 최악의 지연은 적재 시간과 같습니다(여기서 80–264초). 그 뒤에는 10초 refresh로 p50 3–8초,
   최대 8–10초로 돌아옵니다.
5. **재시도 일부는 API가 아니라 mock 때문입니다.** 로그에 429나 500이 없는데도 재시도가 있었습니다(실행마다 18–86번). 첫 시도가
   handler에 닿지 않은 것으로, mock의 작은 listen backlog(`ThreadingHTTPServer`, 큐 5)에서 거부된 것으로 보입니다. 실제 API
   앞단은 이를 거부하지 않을 것입니다. 더 확인하지 않았습니다.

### 더 큰 데이터 (추정)

8 CPU 속도(초당 12,600행, 선형, 같은 행 크기)라면 1,000만 행은 약 13분, 1억 행은 약 2.2시간이 걸리고, 적재 중 CDC 지연도
그만큼 길어집니다. 더 큰 서비스나 레플리카는 API 한도까지만 속도를 올립니다(발견 2). 실행 한 번씩에서 낸 예측이지 측정이
아닙니다.

### 보여주지 않는 것

- ClickHouse Cloud에서 돌리지 않았습니다. Cloud는 UDF를 자체 sandbox에서 돌리고 API는 네트워크 건너에 있습니다. 더 큰 크기의
  Cloud 실행에는 닿을 수 있는 mock API와 비용 승인이 먼저 필요합니다.
- 공유 노트북에서 한 번씩 실행했습니다. ±20 % 정도 흔들립니다(실패 2 % 실행이 깨끗한 4 CPU 실행보다 빨랐습니다).
- 행 모양 하나(속성 40개)와 API 지연 모델 하나입니다.

### 실행

위 English 절의 명령과 같습니다.
