# Athena with the DuckDB engine (preview) and ClickHouse Cloud — batch, dashboards, heavy concurrency, mixed load

> **Last run: 2026-12-25** — AWS `ap-northeast-1`, one run, everything destroyed after it. Amazon Athena DuckDB engine (preview) and engine version 3, Aurora PostgreSQL 18.6 with `aurora_analytics` 1.0.0 (db.r8gd.2xlarge), ClickHouse Cloud 26.8.1.1107 (2 × 32 GiB, then 2 × 120 GiB), TPC-DS-derived SF100. Raw rows and the printed tables: [`results/`](results/), [`results/report.txt`](results/report.txt). `rewrite-q35-q69.py` is a shortened copy of the probe that ran; the copy itself was not run.
>
> **마지막 실행: 2026-12-25** — AWS `ap-northeast-1`, 한 번 실행하고 모두 삭제. Amazon Athena DuckDB 엔진(preview)과 엔진 버전 3, Aurora PostgreSQL 18.6 + `aurora_analytics` 1.0.0(db.r8gd.2xlarge), ClickHouse Cloud 26.8.1.1107(32 GiB 2대, 이어서 120 GiB 2대), TPC-DS 파생 SF100. 원자료와 출력된 표는 [`results/`](results/), [`results/report.txt`](results/report.txt). `rewrite-q35-q69.py`는 실행한 확인 코드를 줄인 것이고, 줄인 파일 자체는 실행하지 않았다.

[English](#english) | [한국어](#한국어)

## English

Follow-up to [aurora-analytics-pg-clickhouse](../../postgres/aurora-analytics-pg-clickhouse/). Athena got a DuckDB engine in preview on 2026-12-01. It is billed per DPU-millisecond and gives each query its own workers; a ClickHouse Cloud service or an Aurora instance has a fixed size and is billed by the hour. This lab runs the same 103 queries on both kinds and then adds users.

The workload is derived from TPC-DS and is not comparable to published TPC-DS results.

### Answer

- **All 103 queries finish on Athena DuckDB, with the reference answers.** ClickHouse MergeTree finishes 101, Aurora 93 (300 s limit).
- **ClickHouse answers most queries sooner, and a few heavy joins take most of its time.** On repeats MergeTree (2 × 32 GiB) is faster than Athena DuckDB on 70 of 103 queries, and 26 finish under one second. No Athena DuckDB query has a median below 1.5 s. Ten join-heavy queries take 63% of the ClickHouse total.
- **Under concurrency a fixed size has a ceiling.** At 32 dashboard users the 2 × 32 GiB service has a median of 10.7 s against 4.7 s for Athena DuckDB. At 2 × 120 GiB it is 3.9 s, for about half the money per query.
- **Heavy queries at the same time are where Athena DuckDB is strongest.** All 32 finish at concurrency 8 with a median of 8.2 s.
- **Cost follows the load.** Dashboard queries cost $1.36 per 1,000 on Athena DuckDB at any concurrency. The 2 × 32 GiB service becomes cheaper from about 2,300 such queries per hour.

### Targets

| ID | What | Size | List price (Tokyo, read 2026-12-25) |
|---|---|---|---|
| AD | Athena, DuckDB engine (preview), Iceberg tables in Glue | per query, up to 60 DPU seen | $0.35 per DPU-hour |
| A3 | Athena engine version 3, the same tables | serverless | $5 per TB scanned |
| CM | ClickHouse Cloud, MergeTree | 2 × 32 GiB (8 vCPU each), then 2 × 120 GiB (30 vCPU each) | $0.38563 per 8 GiB unit-hour (Scale): $3.09/h, $11.57/h |
| CI | ClickHouse Cloud on the same Iceberg files (`IcebergS3`) | 2 × 32 GiB | $3.09/h |
| E | Aurora `aurora_analytics` on the same Glue tables | db.r8gd.2xlarge (8 vCPU, 64 GiB, NVMe) | $1.502/h |
| R | DuckDB 1.5.6 on the generator: reference answers only | m7g.4xlarge | — |

ClickHouse and Aurora costs are hourly price × wall time, so idle time between queries is not included. ClickHouse storage is not included.

### Results

**Batch** — 103 queries one after another, one first run and two repeats, 300 s limit. Times and costs use the 88 queries that every target finished in every run.

| | Finished | Same answer as R | First run, total | Repeat, total | Repeat, geometric mean | One repeat, cost |
|---|---|---|---|---|---|---|
| AD | **103** | **103** | **404 s** | **382 s** | 3.99 s | **$0.15** |
| A3 | **103** | 96 | 629 s | 627 s | 5.90 s | $0.91 |
| CM, 2 × 32 GiB | 101 | 96 | 806 s | 492 s | **2.00 s** | $0.42 |
| CI, 2 × 32 GiB | 101 | 96 | 857 s | 664 s | 2.99 s | $0.57 |
| E | 93 | 88 | 1,994 s | 1,250 s | 4.94 s | $0.52 |

Answers that differ: rounding of the last digits on A3 (q26, q27, q47, q57, q85, q89) and ClickHouse (q47, q57, q89); `nan` where the others give NULL on ClickHouse (q17); integer casts cut instead of rounded on ClickHouse (q54). A3 q75 differs because v3 reads the literal `0.0` as a double, which changes what `UNION` treats as duplicates; with `decimal '0.0'` the answer equals R. E divides integers as integers (PostgreSQL), which explains q21, q34, q73 and q83; q49 was not examined.

Repeat times per range, all queries each target finished:

| | < 1 s | 1–3 s | 3–10 s | ≥ 10 s |
|---|---|---|---|---|
| AD | 0 | 21 | 77 | 5 |
| CM, 2 × 32 GiB | 26 | 33 | 25 | 17 |
| CM, 2 × 120 GiB | 59 | 24 | 9 | 9 |

**Dashboard** — ten short queries round-robin, closed loop.

| | conc 1: p50 / p95 | conc 8: p50 / p95 | conc 32: p50 / p95 | conc 32: queries/s | conc 32: $ per 1,000 |
|---|---|---|---|---|---|
| AD | 3.68 / 8.29 s | 3.63 / 8.37 s | 4.72 / 12.19 s | 4.99 | 1.36 |
| A3 | 5.45 / 10.44 s | 4.66 / 10.42 s | 4.47 / 13.78 s | 5.19 | 9.13 |
| CM, 2 × 32 GiB | 0.74 / 5.26 s | 4.16 / 16.57 s | 10.73 / 77.12 s | 1.21 | 0.71 |
| CM, 2 × 120 GiB | **0.30 / 1.79 s** | **1.34 / 4.47 s** | **3.86** / 17.90 s | 4.41 | 0.73 |
| CI, 2 × 32 GiB | 2.01 / 4.45 s | 7.10 / 16.46 s | 25.09 / 133.56 s (315 of 320) | 0.71 | 1.21 |
| E | 2.51 / 8.46 s | 7.60 / 19.08 s | 30.68 / 83.88 s | 0.79 | **0.53** |

**Heavy queries at the same time** — eight queries that join two or three sales channels, or sales with returns or inventory (chosen by shape before any SF100 timing was seen), 180 s limit.

| | conc 4: finished, p50 | conc 8: finished, p50 | conc 8: $ per 1,000 |
|---|---|---|---|
| AD | 16/16, **8.5 s** | 32/32, **8.2 s** | **3.1** |
| A3 | 16/16, 10.4 s | 32/32, 11.8 s | 31.5 |
| CM, 2 × 32 GiB | 15/16, 63.6 s | 23/32, 91.7 s | 20.1 |
| CM, 2 × 120 GiB | 16/16, 21.7 s | 32/32, 33.6 s | 22.9 |
| CI, 2 × 32 GiB | 12/16, 76.4 s | 15/32, 116.6 s | 32.9 |
| E | 10/16, 29.4 s | 2/32 | — |

At concurrency 8 on E the database process was killed for excessive memory use (RDS event, 17:41 UTC); most of the other requests failed to connect while it restarted.

**Mixed** — 16 dashboard users for 180 s alone, then again together with 4 analysts who loop over the heavy queries.

| | Dashboard alone: queries, p50 / p95 | With analysts: queries, p50 / p95 | Heavy queries finished |
|---|---|---|---|
| AD | 660, 3.77 / 8.90 s | 595, 3.92 / 9.80 s | 82/82 |
| A3 | 579, 4.36 / 10.27 s | 620, 4.02 / 10.63 s | 63/63 |
| CM, 2 × 32 GiB | 239, 5.99 / 36.51 s | 180, 8.03 / 56.49 s | 4/6 |
| CM, 2 × 120 GiB | **825, 2.13** / 9.41 s | **625, 2.78** / 12.43 s | 13/13 |
| CI, 2 × 32 GiB | 153, 12.83 / 67.90 s | 123, 15.41 / 79.80 s | 0/5 |
| E | 132, 16.38 / 41.44 s | 121, 20.79 / 52.72 s | 0/4 |

**Break-even** — queries per hour at which an always-on service costs the same as Athena, for the dashboard mix (list prices, storage not included).

| Always-on service | Against AD ($1.36 per 1,000) | Against A3 ($9.13 per 1,000) | Highest rate measured |
|---|---|---|---|
| 2 × 32 GiB, $3.09/h | 2,280 per hour | 340 per hour | 4,370 per hour |
| 2 × 120 GiB, $11.57/h | 8,540 per hour | 1,270 per hour | 15,900 per hour |

### Reading the numbers

- **Sizes are not equal.** AD used 4 DPU for the median query and 60 DPU for the largest (AWS: one DPU is typically 4 vCPU and 16 GB). The first ClickHouse size has 16 vCPU in all. The 2 × 120 GiB runs were added after the 2 × 32 GiB results were seen.
- **ClickHouse is untuned**: the upstream TPC-DS tables and queries with the settings the ClickHouse project uses for its own TPC-DS runs. No projections, materialized views or query cache.
- **q35 and q69 finish in 3.0 s and 2.2 s with the correct answer when the correlated `EXISTS` is written as `IN`** (2 × 32 GiB, one run each; [`rewrite-q35-q69.py`](rewrite-q35-q69.py)). The batch rows keep the original text.
- **Rewrites.** AD: table names only. A3: date arithmetic and literals, `GROUPING()` in `ORDER BY`, `avg` over decimals. A3, CI and CM: divisions as double.
- The engines were measured at the same time from one generator (m7g.4xlarge), each on its own resources. Athena results are fetched through the API and the client polls every 100 ms.
- Run 0 on ClickHouse follows `SYSTEM DROP … CACHE`; Athena has no such control, so run 0 is only the first run of that text.

### Run it

Creates paid resources: this run cost about $65 at list prices.

```bash
cp env.example .env                                       # AWS profile, ClickHouse Cloud API key
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
./01-clickhouse-service.sh create                         # 2 x 32 GiB, ap-northeast-1
./02-deploy.sh                                            # VPC, bucket, Glue, Athena workgroups, Aurora, generator
./remote.sh push
# data, Iceberg tables, ClickHouse and Aurora tables, reference answers (scripts of the earlier lab, on the generator)
./remote.sh bg gen 'cd $OLD && ./02-queries.sh && ./01-generate.sh --sf 100 && ./30-iceberg.sh --sf 100'
./remote.sh bg ch  'cd $OLD && ./20-clickhouse-load.sh --sf 100 && ./22-clickhouse-iceberg.sh --sf 100'
./remote.sh bg pg  'cd $OLD && export TARGET=E && ./10-aurora-setup.sh --sf 100 && ./11-aurora-glue.sh --sf 100'
./remote.sh bg ref 'cd $OLD && uv run --python 3.12 --with "psycopg[binary]" --with duckdb==1.5.6 run.py --target R --sf 100 --phase correctness --timeout 600'
# one target: AD, A3, CM or CI (the Aurora batch is run.py --target E --phase scale --warm 2 --schema ice_sf100 --tag ice)
B='uv run --python 3.12 --with boto3 --with clickhouse-connect bench.py'
./remote.sh bg AD "for m in batch load; do $B \$m --target AD --sf 100; done; $B heavy --target AD --sf 100 --conc 4,8 --requests 16,32 --timeout 180; $B mixed --target AD --sf 100 --timeout 180"
./remote.sh run "$B usage --target AD --sf 100"           # DPU figures appear about two minutes after a query
./01-clickhouse-service.sh scale 120                      # the larger size; wait until both replicas report 120 GiB
./remote.sh pull && python3 report.py --sf 100 --loads
./99-destroy.sh
```

Start each `bg` step after the previous one has written `out/<name>.rc`. The DuckDB engine is in preview in five regions (`us-east-1`, `us-east-2`, `us-west-2`, `eu-west-1`, `ap-northeast-1`; read 2026-12-25).

---

## 한국어

[aurora-analytics-pg-clickhouse](../../postgres/aurora-analytics-pg-clickhouse/)의 후속 실습입니다. 2026-12-01에 Athena에 DuckDB 엔진이 preview로 추가됐습니다. DPU 밀리초 단위로 과금하고 질의마다 작업자를 따로 배정합니다. ClickHouse Cloud 서비스와 Aurora 인스턴스는 크기가 정해져 있고 시간 단위로 과금합니다. 같은 질의 103개를 양쪽에서 돌린 뒤 사용자 수를 늘려 봅니다.

TPC-DS에서 파생한 워크로드이며 공표된 TPC-DS 결과와 비교할 수 없습니다.

### 답

- **Athena DuckDB는 103개를 모두 끝냈고 답도 기준과 모두 같습니다.** ClickHouse MergeTree는 101개, Aurora는 93개를 끝냈습니다(300초 제한).
- **대부분의 질의는 ClickHouse가 더 빨리 끝내고, 무거운 조인 몇 개가 전체 시간을 차지합니다.** 반복 실행에서 MergeTree(32 GiB 2대)가 103개 중 70개에서 Athena DuckDB보다 빨랐고, 26개는 1초 안에 끝났습니다. Athena DuckDB에는 중앙값이 1.5초보다 짧은 질의가 없습니다. 조인이 무거운 10개가 ClickHouse 전체 시간의 63%입니다.
- **크기가 고정되면 동시성에 한계가 있습니다.** 대시보드 사용자 32명에서 32 GiB 2대의 중앙값은 10.7초, Athena DuckDB는 4.7초입니다. 120 GiB 2대로 키우면 3.9초이고 질의당 비용은 절반 정도입니다.
- **무거운 질의가 겹칠 때 Athena DuckDB가 가장 강합니다.** 동시 8에서 32개를 모두 끝냈고 중앙값은 8.2초입니다.
- **비용은 부하량에 달려 있습니다.** Athena DuckDB의 대시보드 질의는 동시성과 관계없이 1,000회에 약 $1.36입니다. 시간당 약 2,300회부터 32 GiB 2대가 더 쌉니다.

### 대상

| ID | 내용 | 크기 | 정가 (도쿄, 2026-12-25 확인) |
|---|---|---|---|
| AD | Athena DuckDB 엔진(preview), Glue의 Iceberg 테이블 | 질의마다, 최대 60 DPU 관측 | DPU 시간당 $0.35 |
| A3 | Athena 엔진 버전 3, 같은 테이블 | 서버리스 | 스캔 1 TB당 $5 |
| CM | ClickHouse Cloud, MergeTree | 32 GiB 2대(각 8 vCPU), 이어서 120 GiB 2대(각 30 vCPU) | 8 GiB 단위 시간당 $0.38563(Scale): 시간당 $3.09, $11.57 |
| CI | ClickHouse Cloud, 같은 Iceberg 파일(`IcebergS3`) | 32 GiB 2대 | 시간당 $3.09 |
| E | Aurora `aurora_analytics`, 같은 Glue 테이블 | db.r8gd.2xlarge(8 vCPU, 64 GiB, NVMe) | 시간당 $1.502 |
| R | 생성 머신의 DuckDB 1.5.6: 기준 답 전용 | m7g.4xlarge | — |

ClickHouse와 Aurora의 비용은 시간당 가격 × 실행 시간이라 질의 사이의 유휴 시간은 빠져 있습니다. ClickHouse 저장 비용도 빠져 있습니다.

### 결과

**배치** — 103개를 하나씩, 첫 실행 1회와 반복 2회, 300초 제한. 시간과 비용은 모든 대상이 모든 실행을 끝낸 88개 기준입니다.

| | 완료 | R과 같은 답 | 첫 실행 합계 | 반복 합계 | 반복 기하평균 | 반복 1회 비용 |
|---|---|---|---|---|---|---|
| AD | **103** | **103** | **404초** | **382초** | 3.99초 | **$0.15** |
| A3 | **103** | 96 | 629초 | 627초 | 5.90초 | $0.91 |
| CM, 32 GiB 2대 | 101 | 96 | 806초 | 492초 | **2.00초** | $0.42 |
| CI, 32 GiB 2대 | 101 | 96 | 857초 | 664초 | 2.99초 | $0.57 |
| E | 93 | 88 | 1,994초 | 1,250초 | 4.94초 | $0.52 |

다른 답: A3(q26, q27, q47, q57, q85, q89)와 ClickHouse(q47, q57, q89)는 끝자리 반올림, ClickHouse q17은 다른 엔진이 NULL을 내는 자리에 `nan`, ClickHouse q54는 정수 변환 때 반올림 대신 버림. A3 q75는 v3가 리터럴 `0.0`을 double로 읽어 `UNION`이 중복으로 보는 행이 달라진 것이고, `decimal '0.0'`으로 쓰면 R과 같습니다. E는 정수끼리 나누면 정수가 됩니다(PostgreSQL). q21·q34·q73·q83이 이 경우이고, q49는 확인하지 않았습니다.

구간별 반복 실행 시간, 각 대상이 끝낸 질의 전체:

| | 1초 미만 | 1–3초 | 3–10초 | 10초 이상 |
|---|---|---|---|---|
| AD | 0 | 21 | 77 | 5 |
| CM, 32 GiB 2대 | 26 | 33 | 25 | 17 |
| CM, 120 GiB 2대 | 59 | 24 | 9 | 9 |

**대시보드** — 짧은 질의 10개를 돌아가며, 응답을 받으면 다음 요청.

| | 동시 1: p50 / p95 | 동시 8: p50 / p95 | 동시 32: p50 / p95 | 동시 32: 초당 질의 | 동시 32: 1,000회 비용($) |
|---|---|---|---|---|---|
| AD | 3.68 / 8.29초 | 3.63 / 8.37초 | 4.72 / 12.19초 | 4.99 | 1.36 |
| A3 | 5.45 / 10.44초 | 4.66 / 10.42초 | 4.47 / 13.78초 | 5.19 | 9.13 |
| CM, 32 GiB 2대 | 0.74 / 5.26초 | 4.16 / 16.57초 | 10.73 / 77.12초 | 1.21 | 0.71 |
| CM, 120 GiB 2대 | **0.30 / 1.79초** | **1.34 / 4.47초** | **3.86** / 17.90초 | 4.41 | 0.73 |
| CI, 32 GiB 2대 | 2.01 / 4.45초 | 7.10 / 16.46초 | 25.09 / 133.56초 (320 중 315) | 0.71 | 1.21 |
| E | 2.51 / 8.46초 | 7.60 / 19.08초 | 30.68 / 83.88초 | 0.79 | **0.53** |

**무거운 질의 동시 실행** — 판매 채널 두세 개를 조인하거나 판매를 반품·재고와 조인하는 8개(SF100 시간을 보기 전에 모양만 보고 고름), 180초 제한.

| | 동시 4: 완료, p50 | 동시 8: 완료, p50 | 동시 8: 1,000회 비용($) |
|---|---|---|---|
| AD | 16/16, **8.5초** | 32/32, **8.2초** | **3.1** |
| A3 | 16/16, 10.4초 | 32/32, 11.8초 | 31.5 |
| CM, 32 GiB 2대 | 15/16, 63.6초 | 23/32, 91.7초 | 20.1 |
| CM, 120 GiB 2대 | 16/16, 21.7초 | 32/32, 33.6초 | 22.9 |
| CI, 32 GiB 2대 | 12/16, 76.4초 | 15/32, 116.6초 | 32.9 |
| E | 10/16, 29.4초 | 2/32 | — |

E는 동시 8에서 메모리를 과도하게 써 데이터베이스 프로세스가 종료됐고(RDS 이벤트, 17:41 UTC), 나머지 요청 대부분은 재시작 중이라 연결하지 못했습니다.

**혼합** — 대시보드 사용자 16명만 180초, 이어서 무거운 질의를 반복하는 분석가 4명과 함께 180초.

| | 대시보드만: 질의 수, p50 / p95 | 분석가와 함께: 질의 수, p50 / p95 | 무거운 질의 완료 |
|---|---|---|---|
| AD | 660, 3.77 / 8.90초 | 595, 3.92 / 9.80초 | 82/82 |
| A3 | 579, 4.36 / 10.27초 | 620, 4.02 / 10.63초 | 63/63 |
| CM, 32 GiB 2대 | 239, 5.99 / 36.51초 | 180, 8.03 / 56.49초 | 4/6 |
| CM, 120 GiB 2대 | **825, 2.13** / 9.41초 | **625, 2.78** / 12.43초 | 13/13 |
| CI, 32 GiB 2대 | 153, 12.83 / 67.90초 | 123, 15.41 / 79.80초 | 0/5 |
| E | 132, 16.38 / 41.44초 | 121, 20.79 / 52.72초 | 0/4 |

**손익분기** — 대시보드 질의 기준으로 항상 켜 둔 서비스와 Athena의 비용이 같아지는 시간당 질의 수(정가, 저장 비용 제외).

| 항상 켜 둔 서비스 | AD 대비 (1,000회 $1.36) | A3 대비 (1,000회 $9.13) | 측정된 최대 처리량 |
|---|---|---|---|
| 32 GiB 2대, 시간당 $3.09 | 시간당 2,280회 | 시간당 340회 | 시간당 4,370회 |
| 120 GiB 2대, 시간당 $11.57 | 시간당 8,540회 | 시간당 1,270회 | 시간당 15,900회 |

### 수치를 읽을 때

- **크기가 같지 않습니다.** AD는 질의 중앙값이 4 DPU, 최대 60 DPU를 썼습니다(AWS 설명: 1 DPU는 보통 4 vCPU·16 GB). ClickHouse의 첫 크기는 모두 합쳐 16 vCPU입니다. 120 GiB 2대 실행은 32 GiB 2대 결과를 본 뒤에 추가했습니다.
- **ClickHouse는 튜닝하지 않았습니다.** 상류 TPC-DS 테이블·질의에 ClickHouse 프로젝트가 자체 TPC-DS 실행에 쓰는 설정을 적용했습니다. 프로젝션, 구체화 뷰, 쿼리 캐시는 쓰지 않았습니다.
- **q35·q69는 상관 `EXISTS`를 `IN`으로 쓰면 3.0초·2.2초에 끝나고 답도 맞습니다**(32 GiB 2대, 한 번씩, [`rewrite-q35-q69.py`](rewrite-q35-q69.py)). 배치 결과는 원래 질의 그대로입니다.
- **고쳐 쓴 부분.** AD는 테이블 이름만. A3는 날짜 연산과 리터럴, `ORDER BY`의 `GROUPING()`, decimal의 `avg`. A3·CI·CM은 나눗셈을 double로.
- 여러 엔진을 생성 머신 한 대(m7g.4xlarge)에서 동시에 측정했고, 엔진마다 자원은 따로입니다. Athena 결과는 API로 받고 100 ms마다 상태를 확인합니다.
- ClickHouse의 첫 실행은 `SYSTEM DROP … CACHE` 뒤입니다. Athena에는 이런 제어가 없어 첫 실행은 그 질의를 처음 돌린 것일 뿐입니다.

### 실행

유료 자원을 만듭니다. 이번 실행은 정가 기준 약 $65였습니다.

```bash
cp env.example .env                                       # AWS 프로필, ClickHouse Cloud API 키
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
./01-clickhouse-service.sh create                         # 32 GiB 2대, ap-northeast-1
./02-deploy.sh                                            # VPC, 버킷, Glue, Athena 워크그룹, Aurora, 생성 머신
./remote.sh push
# 데이터, Iceberg 테이블, ClickHouse·Aurora 테이블, 기준 답 (앞선 실습의 스크립트를 생성 머신에서 실행)
./remote.sh bg gen 'cd $OLD && ./02-queries.sh && ./01-generate.sh --sf 100 && ./30-iceberg.sh --sf 100'
./remote.sh bg ch  'cd $OLD && ./20-clickhouse-load.sh --sf 100 && ./22-clickhouse-iceberg.sh --sf 100'
./remote.sh bg pg  'cd $OLD && export TARGET=E && ./10-aurora-setup.sh --sf 100 && ./11-aurora-glue.sh --sf 100'
./remote.sh bg ref 'cd $OLD && uv run --python 3.12 --with "psycopg[binary]" --with duckdb==1.5.6 run.py --target R --sf 100 --phase correctness --timeout 600'
# 대상 하나: AD, A3, CM, CI (Aurora 배치는 run.py --target E --phase scale --warm 2 --schema ice_sf100 --tag ice)
B='uv run --python 3.12 --with boto3 --with clickhouse-connect bench.py'
./remote.sh bg AD "for m in batch load; do $B \$m --target AD --sf 100; done; $B heavy --target AD --sf 100 --conc 4,8 --requests 16,32 --timeout 180; $B mixed --target AD --sf 100 --timeout 180"
./remote.sh run "$B usage --target AD --sf 100"           # DPU 값은 질의가 끝나고 2분쯤 뒤에 나온다
./01-clickhouse-service.sh scale 120                      # 큰 크기. 두 레플리카가 모두 120 GiB로 보일 때까지 기다린다
./remote.sh pull && python3 report.py --sf 100 --loads
./99-destroy.sh
```

각 `bg` 단계는 앞 단계가 `out/<name>.rc`를 남긴 뒤 시작합니다. DuckDB 엔진 preview는 다섯 리전(`us-east-1`, `us-east-2`, `us-west-2`, `eu-west-1`, `ap-northeast-1`)에서 제공됩니다(2026-12-25 확인).
