# Initial load through a decrypt API: rehearsal

[English](#english) | [한국어](#한국어)

## English

[`../clickpipes-decrypt-api-refresh`](../clickpipes-decrypt-api-refresh/) decrypts CDC rows in a refreshable MV whose
executable UDF calls an application-owned batch decrypt API. That lab ran with a few thousand rows. The first refresh
after the initial snapshot has to send every row through the API, so this lab rehearses that load locally: 1,000,000
ciphertext rows, a mock API with a fixed latency and a concurrency limit, CDC rows arriving during the load, and the
knobs that set the call rate (`--cpus`, `max_threads`, UDF workers). One more run set repeats it on a ClickHouse Cloud
service against a mock on Vercel (`cloud/`, [Cloud run](#cloud-run-2026-12-13)).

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

### Cloud run (2026-12-13)

ClickHouse Cloud 26.6.1.2708, a new service in AWS ap-northeast-2 with 1 replica × 32 GiB / 8 vCPU, UDF uploaded with
the Cloud API (beta, `sandboxType: netenable`, python3.11), UDF workers 4, batch 500. The mock API runs as a Vercel
function in the same region (icn1): 200 ms + 40 µs per row ±15 %, **no concurrency limit**. API numbers come from a
trace the UDF writes into each row (`"trace": true` in its config), because the serverless mock keeps no request log.
Same 1M rows, same CDC, single runs.

| `max_threads` | Snapshot (1M rows) | Rows/s | API calls/s during snapshot | p50 / p95 / p99 | Peak concurrency | 429 / 5xx / retries | CDC lag max during snapshot | CDC lag p50 / max after |
|---|---|---|---|---|---|---|---|---|
| 4 | 99.4 s | 10,065 | 21.7 | 370 / 467 / 554 ms | 16 | 0 / 0 / 0 | 100.2 s | 6.3 / 10.8 s |
| 8 | 56.8 s | 17,604 | 39.5 | 378 / 518 / 793 ms | 32 | 0 / 0 / 0 | 57.6 s | 7 / 11.1 s |
| 16 | 42.0 s | 23,781 | 56.0 | 408 / 592 / 678 ms | 64 | 0 / 0 / 0 | 42.9 s | 6.1 / 11.1 s |
| 32 | **41.0 s** | **24,365** | 57.7 | 415 / 594 / 678 ms | 68 | 0 / 0 / 0 | 42.0 s | 6.2 / 11.2 s |

Every run decrypted all rows (2,079 calls, `app.users` = 1,004,600). The four refresh INSERTs used 344 s of CPU in
total, peak memory 2.80 GiB. Raw output: `results/2026-12-13-cloud.txt`. Service time ~25 min, under $1 (estimate).

6. **On Cloud the rate stops at the service's CPUs.** `max_threads` 4 → 8 → 16 cut the load from 99 s to 57 s to 42 s;
   32 gave the same 41 s. With 8 vCPU the ceiling was ~24,000 rows/s, 1.9× the best local run (8 CPUs, 12,615 rows/s).
   The API latency seen from Cloud (~370–415 ms p50, network and TLS included) was higher than the mock's ~220 ms per
   call, so more calls in flight (`max_threads × workers`) still paid off up to the CPU limit.
7. **The API limit decides the setting, not Cloud.** The Vercel mock had no limit, so no 429 appeared even at 68 calls
   at once. Against a real API, size `max_threads × workers` to its limit (finding 2): at 32 calls at once this service
   reached ~17,600 rows/s.
8. **CDC behaves as locally.** The worst lag equals the load time (42–100 s); after the load the 10 s refresh holds lag
   at 6–7 s p50 and ~11 s at most.

### Larger volume (estimate)

At the local 8-CPU rate (12,600 rows/s, linear, the same row size), 10M rows would take ~13 minutes and 100M ~2.2 hours;
at the Cloud 8-vCPU rate (24,000 rows/s) ~7 minutes and ~70 minutes. CDC lag is up to that long during the load. A larger service or more replicas raise the rate only up to the API's limit
(finding 2). These are projections from one local run each, not measurements.

### What this does not show

- Cloud ran one size (1 × 32 GiB / 8 vCPU) on 26.6, against a mock with no limit: no 429 or retry behaviour on Cloud,
  and no multi-replica or larger-size run.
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

Cloud run: deploy `cloud/mock-vercel/` (`vercel deploy --prod`, `MOCK_TOKEN` set in the project), write a config.json
outside the repository (`{"api_url", "token", "batch": 500, "workers": 4, "retries": 5, "trace": true}`), then:

```bash
CONFIG=/path/outside/repo/config.json cloud/udf-deploy.sh   # needs CHC_KEY CHC_SECRET ORG_ID SERVICE_ID
cloud/run_cloud.sh mt8 8                                     # needs CH_HOST CH_USER CH_PASSWORD
```

Delete the service, the UDF (`DELETE /udfs/api_decrypt_props`) and the Vercel project afterwards.

## 한국어

[`../clickpipes-decrypt-api-refresh`](../clickpipes-decrypt-api-refresh/)는 refreshable MV의 실행형 UDF가 애플리케이션의 배치
복호화 API를 불러 CDC 행을 복호화합니다. 그 실습은 수천 행으로 돌았습니다. 초기 스냅샷 뒤 첫 refresh는 모든 행을 API로
보내야 하므로, 이 실습은 그 적재를 로컬에서 리허설합니다. 암호문 1,000,000행, 지연과 동시 처리 한도가 있는 mock API, 적재 중에
들어오는 CDC 행, 그리고 호출 속도를 정하는 손잡이(`--cpus`, `max_threads`, UDF worker)입니다. 같은 실험을 ClickHouse
Cloud 서비스와 Vercel의 mock으로 한 번 더 돌렸습니다(`cloud/`, [Cloud 실행](#cloud-실행-2026-12-13)).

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

### Cloud 실행 (2026-12-13)

ClickHouse Cloud 26.6.1.2708, AWS ap-northeast-2에 새로 만든 서비스 1 레플리카 × 32 GiB / 8 vCPU. UDF는 Cloud API(beta,
`sandboxType: netenable`, python3.11)로 올렸고 UDF worker 4, batch 500입니다. mock API는 같은 리전(icn1)의 Vercel 함수로,
200 ms + 행당 40 µs ±15 %이며 **동시성 한도가 없습니다**. serverless mock에는 요청 로그가 없으므로 API 수치는 UDF가 행마다
남긴 trace(config의 `"trace": true`)에서 냈습니다. 같은 100만 행, 같은 CDC, 실행마다 한 번입니다.

- 스냅샷(100만 행): `max_threads` 4 99.4초(10,065 rows/s), 8 56.8초(17,604), 16 42.0초(23,781), 32 41.0초(24,365).
- API: 호출 2,079번, 429·5xx·재시도 모두 0. p50 370–415 ms, 최대 동시 호출 16 / 32 / 64 / 68.
- CDC 지연: 적재 중 최대 = 적재 시간(42–100초), 적재 뒤 p50 6–7초, 최대 약 11초.
- refresh INSERT 네 번의 CPU 합계 344초, 최대 메모리 2.80 GiB. 서비스 사용 약 25분, 1달러 미만(추정).

6. **Cloud에서는 서비스 CPU에서 속도가 멈춥니다.** `max_threads`를 4 → 8 → 16으로 올리자 99초 → 57초 → 42초가 되었고, 32는
   41초로 같았습니다. 8 vCPU에서 상한은 초당 약 24,000행으로, 로컬 최고(8 CPU, 12,615 rows/s)의 1.9배입니다. Cloud에서 본
   API 지연(p50 약 370–415 ms, 네트워크·TLS 포함)이 mock의 호출당 약 220 ms보다 커서, CPU 한도까지는 동시 호출
   (`max_threads × workers`)을 늘린 만큼 빨라졌습니다.
7. **설정을 정하는 것은 Cloud가 아니라 API 한도입니다.** Vercel mock에는 한도가 없어 동시 68개에서도 429가 없었습니다. 실제
   API에서는 `max_threads × workers`를 그 한도에 맞추세요(발견 2). 동시 32개에서 이 서비스는 초당 약 17,600행이었습니다.
8. **CDC는 로컬과 같습니다.** 최악의 지연은 적재 시간(42–100초)이고, 적재 뒤에는 10초 refresh로 p50 6–7초, 최대 약 11초입니다.

### 더 큰 데이터 (추정)

로컬 8 CPU 속도(초당 12,600행, 선형, 같은 행 크기)라면 1,000만 행은 약 13분, 1억 행은 약 2.2시간, Cloud 8 vCPU 속도(초당
24,000행)라면 약 7분, 약 70분이 걸립니다. 적재 중 CDC 지연도 그만큼 길어집니다. 더 큰 서비스나 레플리카는 API 한도까지만 속도를 올립니다(발견 2). 실행 한 번씩에서 낸 예측이지 측정이
아닙니다.

### 보여주지 않는 것

- Cloud는 크기 하나(1 × 32 GiB / 8 vCPU, 26.6)에서 한도 없는 mock으로만 돌렸습니다. Cloud에서의 429·재시도 동작, 여러 레플리카나
  더 큰 크기는 확인하지 않았습니다.
- 공유 노트북에서 한 번씩 실행했습니다. ±20 % 정도 흔들립니다(실패 2 % 실행이 깨끗한 4 CPU 실행보다 빨랐습니다).
- 행 모양 하나(속성 40개)와 API 지연 모델 하나입니다.

### 실행

위 English 절의 명령과 같습니다(Cloud 실행 포함). 끝나면 서비스, UDF, Vercel 프로젝트를 지웁니다.
