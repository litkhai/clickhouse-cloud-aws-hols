# ClickHouse Cloud on AWS — Labs

[English](#english) | [한국어](#한국어)

## English

Terraform labs that stand up AWS-side infrastructure for ClickHouse Cloud — Confluent Kafka, MinIO and Glue data lakes, and secure S3 access — and a billing lab that reads the Usage Cost API and creates nothing, and Postgres labs on Aurora's embedded DuckDB and pg_clickhouse, and on decrypting KMS-protected values after ClickPipes CDC, a lake lab on Hive ORC tables in S3 served by ClickHouse Cloud next to EMR, a lake lab on writing Iceberg tables through an Apache Polaris catalog, a MySQL / MariaDB lab on RDS MariaDB as a ClickPipes CDC source, a serving lab that compares querying ClickHouse Cloud directly with a cache in front, a serving lab on text indexes for substring search in Korean logs, and a network lab on one address for the services of a warehouse.

> This repository was split out of [litkhai/clickhouse-hols](https://github.com/litkhai/clickhouse-hols) on the `pre-split-2026-10` tag, with history. The last version of these labs in the original repository: https://github.com/litkhai/clickhouse-hols/tree/pre-split-2026-10

These labs are kept, not archived, but most have not been re-run since late 2025. Each lab README opens with a **last-verified banner** that also lists what was not checked; read it before you `apply`. ⚠️ marks a lab whose last run on ClickHouse Cloud failed.

### 📨 Kafka (`labs/kafka/`)

| Lab | What it covers | Last run |
|-----|----------------|----------|
| [labs/kafka/terraform-confluent-aws](labs/kafka/terraform-confluent-aws/) | Confluent Platform on AWS with Terraform | 2025-11-20 |
| [labs/kafka/terraform-confluent-aws-nlb-ssl](labs/kafka/terraform-confluent-aws-nlb-ssl/) | Confluent with NLB SSL termination | 2025-11-20 |
| [labs/kafka/terraform-confluent-aws-connect-sink](labs/kafka/terraform-confluent-aws-connect-sink/) | Confluent with the ClickHouse sink connector | 2025-11-24 |

### 🏞 Lake (`labs/lake/`)

| Lab | What it covers | Last run |
|-----|----------------|----------|
| [labs/lake/terraform-minio-on-aws](labs/lake/terraform-minio-on-aws/) | MinIO on AWS via Terraform | 2025-11-16 |
| [labs/lake/terraform-glue-s3-chc-integration](labs/lake/terraform-glue-s3-chc-integration/) | ClickHouse Cloud with the AWS Glue catalog | 2025-11-17 |
| [labs/lake/hive-orc-s3-serving](labs/lake/hive-orc-s3-serving/) | Hive-catalog ORC tables on S3 (Glue as the metastore) read and served by ClickHouse Cloud (`s3()`, MergeTree, explode MV, refreshable MV), the same explode and BI queries on EMR Spark, timings and cost | 2026-11-25 |
| [labs/lake/polaris-iceberg-write](labs/lake/polaris-iceberg-write/) | ClickHouse writes Iceberg tables through an Apache Polaris REST catalog (`DataLakeCatalog`, `INSERT … SELECT`): one KST day per partition, personal data removed on export, re-runs with `ALTER … DELETE`, read back with PyIceberg; local Docker and ClickHouse Cloud + EC2 | 2026-12-16 |
| [labs/lake/athena-duckdb-clickhouse](labs/lake/athena-duckdb-clickhouse/) | Amazon Athena with the DuckDB engine (preview) and engine v3, Aurora `aurora_analytics` and ClickHouse Cloud (MergeTree, Iceberg in place) on TPC-DS-derived SF100: batch, dashboards at concurrency 1 / 8 / 32, heavy queries together, mixed load, cost and break-even | 2026-12-25 |

### 🪣 S3 (`labs/s3/`)

| Lab | What it covers | Last run |
|-----|----------------|----------|
| [labs/s3/terraform-chc-secures3-aws](labs/s3/terraform-chc-secures3-aws/) | Secure S3 integration with Terraform | 2025-11-30 |
| [labs/s3/terraform-chc-secures3-aws-direct-attach](labs/s3/terraform-chc-secures3-aws-direct-attach/) | S3 integration via direct bucket policy access | 2025-12-05 ⚠️ |
| [labs/s3/masking-on-load](labs/s3/masking-on-load/) | Masking sensitive rows while loading from S3: ClickPipes + MV (Terraform), load-then-`UPDATE`, `INSERT … SELECT FROM s3()` | 2026-10-12 |

### 💳 Billing (`labs/billing/`)

| Lab | What it covers | Last run |
|-----|----------------|----------|
| [labs/billing/usage-cost](labs/billing/usage-cost/) | Usage Cost API: what the `service`, `datawarehouse` and `clickpipe` items bill, and an allocation per database and user | 2026-10-02 |

### 🐘 Postgres (`labs/postgres/`)

| Lab | What it covers | Last run |
|-----|----------------|----------|
| [labs/postgres/aurora-analytics-pg-clickhouse](labs/postgres/aurora-analytics-pg-clickhouse/) | Aurora PostgreSQL `aurora_analytics` (embedded DuckDB) on db.t4g, and pg_clickhouse → ClickHouse Cloud at a similar size, TPC-DS-derived SF1 / SF10 / SF100, Glue + Iceberg | 2026-10-09 (partial: SF1, SF10, SF100, SF10 on Glue + Iceberg; targets A, B, E, P) |
| [labs/postgres/kms-decrypt-cdc](labs/postgres/kms-decrypt-cdc/) | KMS-wrapped AES-256-CBC values inside jsonb, Aurora PostgreSQL 16 → ClickPipes CDC → decrypted in ClickHouse Cloud: executable UDF calling KMS vs key kept in ClickHouse; access, failure and cost | 2026-11-04 (step by step; IAM-user path not run) |
| [labs/postgres/clickpipes-kms-decrypt-refresh](labs/postgres/clickpipes-kms-decrypt-refresh/) | ClickPipes Postgres CDC landing ciphertext only, decryption in refreshable MVs beside the pipe: a UDF that keeps the KMS key inside (credentials bound to Cloud egress IPs) vs a key dictionary; CDC never waits, failures heal | 2026-11-04 |
| [labs/postgres/clickpipes-decrypt-api-refresh](labs/postgres/clickpipes-decrypt-api-refresh/) | Same pipe and refreshable MV, but the UDF calls an application-owned batch decrypt API (Cloud egress IPs + token) instead of KMS: per-column keys with versions, fixed IV, kept-encrypted properties, ciphertext lookups, API outage | 2026-11-11 |
| [labs/postgres/decrypt-api-initial-load](labs/postgres/decrypt-api-initial-load/) | Rehearsal of the first refresh after the snapshot: 1M ciphertext rows through the UDF into a rate-limited mock decrypt API, local; load time, calls/s, p95, 429/500, retries and CDC lag against CPUs, `max_threads` and UDF workers | 2026-12-13 |

### 🐬 MySQL / MariaDB (`labs/mysql/`)

| Lab | What it covers | Last run |
|-----|----------------|----------|
| [labs/mysql/rds-mariadb-clickpipes-cdc](labs/mysql/rds-mariadb-clickpipes-cdc/) | RDS MariaDB as a ClickPipes MySQL CDC source: parameter group, grants, network, and what the create call checks — 72h binlog retention, source type vs engine, `SLAVE MONITOR` | 2026-11-10 (steps by hand; `01-rds.sh`/`99-destroy.sh` not run as files) |

### ⚡ Serving (`labs/serving/`)

| Lab | What it covers | Last run |
|-----|----------------|----------|
| [labs/serving/direct-vs-cache](labs/serving/direct-vs-cache/) | ClickHouse Cloud queried on every request at high QPS vs a cache in front: query cache, pre-aggregated tables, ElastiCache for Valkey and DynamoDB (cache-aside and as the serving store), for ad-hoc aggregation, point lookups and a hot dashboard with live inserts | 2026-11-07 (shared autoscaling service; S1 server stats partial) |
| [labs/serving/text-index-log-search](labs/serving/text-index-log-search/) | Substring search on 100 M Korean log rows: which of `LIKE '%…%'`, `position()` and `hasAllTokens` use a text index, bytes read and index size with the `splitByNonAlpha` and `ngrams(3)` tokenizers | 2026-12-16 |

### 🌐 Network (`labs/network/`)

| Lab | What it covers | Last run |
|-----|----------------|----------|
| [labs/network/warehouse-single-endpoint](labs/network/warehouse-single-endpoint/) | One address for the read-write and read-only services of a warehouse: endpoints pick the service by TLS SNI, so DNS (Cloud Map, CNAME) or L4 retargeting cannot switch; a TLS-terminating nginx (HTTP 8443 + native 9440) can; stopping and starting the read-only service through the Cloud API | 2026-12-08 (public endpoints; PrivateLink not run) |

### 🔗 Related repositories

| Repository | What it is |
|---|---|
| [litkhai/clickhouse-hols](https://github.com/litkhai/clickhouse-hols) | Core ClickHouse hands-on labs |

### ✅ Repository checks

Current state and what still needs a re-run: [STATUS.md](STATUS.md).

```bash
git config core.hooksPath .githooks
python3 .github/scripts/check_links.py
./.github/scripts/check_syntax.sh
python3 tools/labs_json.py --check
```

`docs/labs.json` lists the labs whose `lab.yaml` sets `web: true`, for the notes site, which
fetches it from `main`. Keys and categories: [`tools/lab.schema.md`](tools/lab.schema.md).
After changing a `lab.yaml`, run `python3 tools/labs_json.py` and commit the file.

### 📝 License

[MIT](LICENSE). Labs install ClickHouse and other software at run time under their own licences.

---

## 한국어

ClickHouse Cloud와 연동할 AWS 쪽 인프라를 Terraform으로 구성하는 실습(Confluent Kafka, MinIO·Glue 데이터 레이크, 보안 S3 접근)과, 아무것도 만들지 않고 Usage Cost API만 읽는 빌링 실습, Aurora 내장 DuckDB와 pg_clickhouse, ClickPipes CDC 뒤 KMS 보호 값 복호화를 다루는 Postgres 실습, S3 위 Hive ORC 테이블을 EMR과 나란히 ClickHouse Cloud로 서빙하는 레이크 실습, RDS MariaDB를 ClickPipes CDC 소스로 쓰는 MySQL / MariaDB 실습, ClickHouse Cloud 직접 질의와 앞단 캐시를 비교하는 서빙 실습, warehouse 서비스들을 주소 하나로 쓰는 네트워크 실습입니다.

> 이 저장소는 [litkhai/clickhouse-hols](https://github.com/litkhai/clickhouse-hols)의 `pre-split-2026-10` 태그 시점에서 히스토리와 함께 분리했습니다. 원래 저장소에 있던 마지막 버전: https://github.com/litkhai/clickhouse-hols/tree/pre-split-2026-10

이 실습들은 archive하지 않고 유지하지만, 대부분 2025년 말 이후 다시 실행하지 않았습니다. 각 실습 README 맨 위의 **마지막 검증 배너**에는 확인하지 않은 것도 적혀 있으니 `apply` 전에 먼저 읽으세요. ⚠️는 마지막 ClickHouse Cloud 실행이 실패한 실습입니다.

### 📨 Kafka (`labs/kafka/`)

| 실습 | 내용 | 마지막 실행 |
|-----|----------------|----------|
| [labs/kafka/terraform-confluent-aws](labs/kafka/terraform-confluent-aws/) | Terraform으로 AWS에 Confluent Platform 구성 | 2025-11-20 |
| [labs/kafka/terraform-confluent-aws-nlb-ssl](labs/kafka/terraform-confluent-aws-nlb-ssl/) | NLB SSL 종료를 적용한 Confluent | 2025-11-20 |
| [labs/kafka/terraform-confluent-aws-connect-sink](labs/kafka/terraform-confluent-aws-connect-sink/) | ClickHouse Sink Connector 연동 | 2025-11-24 |

### 🏞 레이크 (`labs/lake/`)

| 실습 | 내용 | 마지막 실행 |
|-----|----------------|----------|
| [labs/lake/terraform-minio-on-aws](labs/lake/terraform-minio-on-aws/) | Terraform으로 AWS에 MinIO 구성 | 2025-11-16 |
| [labs/lake/terraform-glue-s3-chc-integration](labs/lake/terraform-glue-s3-chc-integration/) | ClickHouse Cloud + AWS Glue 카탈로그 | 2025-11-17 |
| [labs/lake/hive-orc-s3-serving](labs/lake/hive-orc-s3-serving/) | S3 위 Hive 카탈로그 ORC 테이블(Glue 메타스토어)을 ClickHouse Cloud로 읽고 서빙(`s3()`, MergeTree, explode MV, refreshable MV), 같은 explode·BI 쿼리를 EMR Spark로, 시간과 비용 | 2026-11-25 |
| [labs/lake/polaris-iceberg-write](labs/lake/polaris-iceberg-write/) | ClickHouse가 Apache Polaris REST 카탈로그를 거쳐 Iceberg 테이블에 쓰기(`DataLakeCatalog`, `INSERT … SELECT`): KST 하루 = 파티션 하나, 내보낼 때 개인정보 삭제, `ALTER … DELETE`로 재실행, PyIceberg로 확인. 로컬 Docker와 ClickHouse Cloud + EC2 | 2026-12-16 |
| [labs/lake/athena-duckdb-clickhouse](labs/lake/athena-duckdb-clickhouse/) | TPC-DS 파생 SF100에서 Amazon Athena DuckDB 엔진(preview)·엔진 v3, Aurora `aurora_analytics`, ClickHouse Cloud(MergeTree, Iceberg 직접 읽기): 배치, 동시 1·8·32 대시보드, 무거운 질의 동시 실행, 혼합 부하, 비용과 손익분기 | 2026-12-25 |

### 🪣 S3 (`labs/s3/`)

| 실습 | 내용 | 마지막 실행 |
|-----|----------------|----------|
| [labs/s3/terraform-chc-secures3-aws](labs/s3/terraform-chc-secures3-aws/) | Terraform 기반 보안 S3 통합 | 2025-11-30 |
| [labs/s3/terraform-chc-secures3-aws-direct-attach](labs/s3/terraform-chc-secures3-aws-direct-attach/) | 버킷 정책 직접 연결 방식 S3 통합 | 2025-12-05 ⚠️ |
| [labs/s3/masking-on-load](labs/s3/masking-on-load/) | S3 적재 중 민감 행 마스킹: ClickPipes + MV(Terraform), 적재 후 `UPDATE`, `INSERT … SELECT FROM s3()` | 2026-10-12 |

### 💳 빌링 (`labs/billing/`)

| 실습 | 내용 | 마지막 실행 |
|-----|----------------|----------|
| [labs/billing/usage-cost](labs/billing/usage-cost/) | Usage Cost API: `service`·`datawarehouse`·`clickpipe` 항목이 무엇을 청구하는지, 데이터베이스·사용자별 배분 | 2026-10-02 |

### 🐘 Postgres (`labs/postgres/`)

| 실습 | 내용 | 마지막 실행 |
|-----|----------------|----------|
| [labs/postgres/aurora-analytics-pg-clickhouse](labs/postgres/aurora-analytics-pg-clickhouse/) | db.t4g에서 Aurora PostgreSQL `aurora_analytics`(내장 DuckDB), 비슷한 크기의 pg_clickhouse → ClickHouse Cloud, TPC-DS 파생 SF1·SF10·SF100, Glue + Iceberg | 2026-10-09 (일부: SF1, SF10, SF100, Glue + Iceberg 위 SF10; 대상 A·B·E·P) |
| [labs/postgres/kms-decrypt-cdc](labs/postgres/kms-decrypt-cdc/) | jsonb 안의 KMS 보호 AES-256-CBC 값, Aurora PostgreSQL 16 → ClickPipes CDC → ClickHouse Cloud에서 복호화: KMS를 부르는 실행형 UDF vs ClickHouse에 둔 키, 접근·장애·비용 | 2026-11-04 (단계별 실행, IAM 사용자 경로 미실행) |
| [labs/postgres/clickpipes-kms-decrypt-refresh](labs/postgres/clickpipes-kms-decrypt-refresh/) | 암호문만 적재하는 ClickPipes Postgres CDC, 파이프 옆 refreshable MV에서 복호화: KMS 키를 안에 두는 UDF(자격 증명은 Cloud egress IP에서만) vs 키 딕셔너리. CDC는 기다리지 않고 장애는 스스로 복구 | 2026-11-04 |
| [labs/postgres/clickpipes-decrypt-api-refresh](labs/postgres/clickpipes-decrypt-api-refresh/) | 같은 파이프와 refreshable MV에서 UDF가 KMS 대신 애플리케이션의 배치 복호화 API(Cloud egress IP + 토큰)를 부른다: 컬럼별 키와 버전, 고정 IV, 암호문으로 남기는 속성, 암호문 일치 조회, API 장애 | 2026-11-11 |
| [labs/postgres/decrypt-api-initial-load](labs/postgres/decrypt-api-initial-load/) | 스냅샷 뒤 첫 refresh 리허설: 암호문 100만 행을 UDF로 호출 한도가 있는 mock 복호화 API에 보내기(로컬). CPU · `max_threads` · UDF worker별 적재 시간, calls/s, p95, 429/500, 재시도, CDC 지연 | 2026-12-13 |

### 🐬 MySQL / MariaDB (`labs/mysql/`)

| 실습 | 내용 | 마지막 실행 |
|-----|----------------|----------|
| [labs/mysql/rds-mariadb-clickpipes-cdc](labs/mysql/rds-mariadb-clickpipes-cdc/) | ClickPipes MySQL CDC 소스로서의 RDS MariaDB: 파라미터 그룹, 권한, 네트워크, 생성 호출이 검사하는 것 — binlog 보관 72시간, 소스 타입과 엔진, `SLAVE MONITOR` | 2026-11-10 (손으로 단계 실행, `01-rds.sh`·`99-destroy.sh`는 파일로 미실행) |

### ⚡ 서빙 (`labs/serving/`)

| 실습 | 내용 | 마지막 실행 |
|-----|----------------|----------|
| [labs/serving/direct-vs-cache](labs/serving/direct-vs-cache/) | 높은 QPS에서 요청마다 ClickHouse Cloud에 질의 vs 앞단 캐시: 쿼리 캐시, 사전 집계 테이블, ElastiCache for Valkey·DynamoDB(cache-aside와 서빙 저장소), 애드혹 집계·포인트 조회·실시간 적재 중인 대시보드 | 2026-11-07 (공유 오토스케일링 서비스, S1 서버 통계 일부) |
| [labs/serving/text-index-log-search](labs/serving/text-index-log-search/) | 한국어 로그 1억 행의 부분 문자열 검색: `LIKE '%…%'`, `position()`, `hasAllTokens` 중 무엇이 텍스트 인덱스를 쓰는지, `splitByNonAlpha`·`ngrams(3)` 토크나이저별 읽는 양과 인덱스 크기 | 2026-12-16 |

### 🌐 네트워크 (`labs/network/`)

| 실습 | 내용 | 마지막 실행 |
|-----|----------------|----------|
| [labs/network/warehouse-single-endpoint](labs/network/warehouse-single-endpoint/) | warehouse의 쓰기·읽기 전용 서비스를 주소 하나로: 엔드포인트가 TLS SNI로 서비스를 고르므로 DNS(Cloud Map, CNAME)·L4로는 전환이 안 되고, TLS 종단 nginx(HTTP 8443 + native 9440)로는 됨. Cloud API로 읽기 전용 서비스 중지·시작 | 2026-12-08 (공개 엔드포인트, PrivateLink 실행 안 함) |

### 🔗 관련 저장소

| 저장소 | 설명 |
|---|---|
| [litkhai/clickhouse-hols](https://github.com/litkhai/clickhouse-hols) | ClickHouse 핵심 실습 |

### ✅ 저장소 검사

현재 상태와 재실행이 필요한 항목: [STATUS.md](STATUS.md).

```bash
git config core.hooksPath .githooks
python3 .github/scripts/check_links.py
./.github/scripts/check_syntax.sh
python3 tools/labs_json.py --check
```

`docs/labs.json`에는 `lab.yaml`에 `web: true`가 있는 실습만 담기며, 노트 사이트가 `main`에서
가져갑니다. 키와 분류는 [`tools/lab.schema.md`](tools/lab.schema.md). `lab.yaml`을 바꾼 뒤
`python3 tools/labs_json.py`를 실행하고 그 파일을 커밋하세요.

### 📝 라이선스

[MIT](LICENSE). 실습이 실행 시점에 설치하는 소프트웨어는 각자의 라이선스를 따릅니다.
