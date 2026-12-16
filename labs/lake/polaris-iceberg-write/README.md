# Write Iceberg tables from ClickHouse through an Apache Polaris REST catalog — KST daily partitions

> **Last run: 2026-12-16** — Local: ClickHouse 26.8.39.19 (OSS image), Apache Polaris 1.9.1, RustFS 1.0.0-beta.8, PyIceberg 0.10.0; `local/run.sh` end to end ([`results/local-run.txt`](results/local-run.txt)). Cloud: ClickHouse Cloud 26.8.1.969 (an existing service, AWS `ap-northeast-2`), Polaris 1.9.1 in Docker on one EC2 t4g.medium, one S3 bucket, `cloud/01-infra.sh` → `03-run.sh` ([`results/cloud-run.txt`](results/cloud-run.txt), SQL console screenshots in [`results/img/`](results/img/)). The `objects` listing at the end of the Cloud run failed because the AWS session had expired; the PyIceberg read after it ran. `99-destroy.sh` is written but its run is not recorded here.
>
> **마지막 실행: 2026-12-16** — 로컬: ClickHouse 26.8.39.19(OSS 이미지), Apache Polaris 1.9.1, RustFS 1.0.0-beta.8, PyIceberg 0.10.0. `local/run.sh`를 끝까지 실행했다([`results/local-run.txt`](results/local-run.txt)). Cloud: ClickHouse Cloud 26.8.1.969(기존 서비스, AWS `ap-northeast-2`), EC2 t4g.medium 한 대의 Docker에 띄운 Polaris 1.9.1, S3 버킷 하나. `cloud/01-infra.sh` → `03-run.sh`([`results/cloud-run.txt`](results/cloud-run.txt), SQL 콘솔 화면은 [`results/img/`](results/img/)). Cloud 실행 끝의 `objects` 목록은 AWS 세션이 만료돼 실패했고, 그 뒤의 PyIceberg 읽기는 실행됐다. `99-destroy.sh`는 작성했지만 실행 기록은 여기 없다.

[English](#english) | [한국어](#한국어)

## English

> **Related notes**: [Writing Iceberg Tables from ClickHouse through Apache Polaris](https://clickhouse.litkhai.dev/en/articles/feature/clickhouse-polaris-iceberg-write/)

A team keeps its logs in ClickHouse and its lake in Iceberg, with Apache Polaris as the catalog. Once a day an orchestrator (Airflow) should copy one Korean-time (KST) day of logs into an Iceberg table, with personal data removed, so that Spark, Trino and PyIceberg can read it through Polaris. This lab does that copy with ClickHouse alone: no Spark job, no file upload step.

### Answer

- **ClickHouse writes to the table through Polaris.** A `DataLakeCatalog` database (`catalog_type = 'rest'`) over Polaris can create the table (`CREATE TABLE … ENGINE = IcebergS3(…) PARTITION BY dt`) and append to it with `INSERT … SELECT`. Each INSERT commits one Iceberg snapshot in Polaris, and other tools read it through Polaris: PyIceberg read the same rows.
- **KST days: store the day as a column.** `dt = toDate(ts, 'Asia/Seoul')` with the partition spec `identity(dt)` gives one partition per KST day (00:00:00 → 23:59:58 KST in the check). An Iceberg `day()` transform on a timestamp would split on UTC days.
- **Personal data is removed in the same statement.** `replaceRegexpAll` in the `SELECT` of the export; the check counts 0 rows with a resident number or phone number left.
- **Re-running a day needs a delete first.** A second INSERT of the same day appends duplicates (86,400 rows for one day). `ALTER TABLE … DROP PARTITION` is refused in 26.8 (`Table engine IcebergS3 doesn't support partitioning`). `ALTER TABLE … DELETE WHERE dt = <day>` works: it commits an `overwrite` snapshot with position deletes, and the next INSERT gives 43,200 rows again, in ClickHouse and in PyIceberg.
- **Settings.** `allow_database_iceberg = 1` for the database, `allow_insert_into_iceberg = 1` and `write_full_path_in_iceberg_metadata = 1` for the writes. On ClickHouse Cloud, the database also needs `storage_endpoint = 'https://s3.<region>.amazonaws.com'` and `force_add_bucket = 1`; without them the read was signed for `us-east-1` and S3 refused it.
- **Network.** ClickHouse Cloud calls Polaris itself. In this lab Polaris has a public address and its security group lets in only the service's egress IPs (from the Cloud API) and one admin IP.

<img src="results/img/02-daily-rows-kst.jpg" width="1512" alt="ClickHouse Cloud SQL console: the check query over polaris.logs.daily_export returns two KST days, 43,200 rows each, first 00:00:00 and last 23:59:58, pii_left 0">

### Architecture

```mermaid
flowchart LR
  SRC["ClickHouse<br/>src.app_log (MergeTree)"] -- "INSERT … SELECT<br/>dt = toDate(ts,'Asia/Seoul')<br/>PII removed" --> DB["DataLakeCatalog<br/>database polaris"]
  DB -- "REST: create, commit" --> POL["Apache Polaris<br/>catalog lake"]
  DB -- "Parquet + metadata" --> S3[("S3<br/>logs/daily_export")]
  POL -- "vended credentials<br/>(storage role)" --> DB
  PY["PyIceberg / Spark / Trino"] -- "loadTable" --> POL
  PY -- "read" --> S3
```

### Steps — local (Docker)

```bash
cd local
./run.sh                       # RustFS + Polaris + ClickHouse; catalog, principal, table, two daily exports, rerun, PyIceberg read
docker compose down -v         # remove everything
```

Locally the database reads and writes RustFS with static keys (`vended_credentials = 0`, see `sql/10-database-local.sql`). The Cloud run uses Polaris-vended credentials.

### Steps — ClickHouse Cloud + AWS

```bash
cd cloud
cp env.example .env            # ClickHouse Cloud host/user/password, the service's IAM role, your admin IP
./01-infra.sh                  # bucket, storage role (trusted by Polaris' EC2 role and the ClickHouse service role), SG, EC2 with Polaris
./02-polaris-setup.sh          # catalog lake (roleArn, region), principal clickhouse, roles, namespace logs
./03-run.sh                    # the SQL files below on the Cloud service, then Polaris loadTable
./03-run.sh cleanup            # drop the ClickHouse databases polaris and src
./99-destroy.sh                # EC2, SG, bucket, roles, instance profile
```

`01-infra.sh` creates paid resources (one t4g.medium, one bucket). `.env`, `.state` and `.polaris-client` stay local (gitignored).

| File | What it does |
|---|---|
| `sql/10-database-*.sql` | `DataLakeCatalog` database over Polaris (`catalog_type = 'rest'`, `warehouse = 'lake'`, OAuth client credentials) |
| `sql/11-create-table*.sql` | the Iceberg table in Polaris, partitioned by `dt` |
| `sql/15-source.sql` | 129,600 source rows (3 KST days, one every 2 s) with fake resident and phone numbers |
| `sql/20-daily-export.sql` | one KST day: `INSERT INTO polaris.\`logs.daily_export\` SELECT … WHERE ts in [day 00:00 KST, day+1 00:00 KST)`, PII removed |
| `sql/25-rerun-day.sql` | `ALTER TABLE … DELETE WHERE dt = <day>` before re-running a day |
| `sql/30-check.sql` | rows per `dt`, first and last time in KST, PII left |
| `verify/verify.py` | PyIceberg through Polaris: format version, partition spec, snapshots, data files, rows |

### Results (2026-12-16)

| Check | Local (26.8.39.19, RustFS) | Cloud (26.8.1.969, S3) |
|---|---|---|
| Table created through Polaris | yes, format v2, spec `identity(dt)` | yes, format v2, spec `identity(dt)` |
| One KST day export (43,200 rows) | 0.24 s, 0.21 s | 0.703 s, 0.881 s |
| Rows per `dt`, KST range, PII left | 43,200 each, 00:00:00–23:59:58, 0 | 43,200 each, 00:00:00–23:59:58, 0 |
| Re-run without cleanup | 86,400 for the day (duplicates) | — |
| `DROP PARTITION` | refused (`NOT_IMPLEMENTED`) | — |
| `DELETE WHERE dt = …` + re-export | 43,200 | 43,200; snapshots `append, append, overwrite, append` |
| PyIceberg through Polaris | 86,400 rows, masked message | 86,400 rows, masked message |

The ClickHouse side of the catalog in the Cloud SQL console, and the table's snapshots:

<img src="results/img/01-linked-catalog.jpg" width="1512" alt="ClickHouse Cloud SQL console sidebar: Linked catalogs, polaris, one table logs.daily_export marked IS3">

<img src="results/img/03-iceberg-history.jpg" width="1512" alt="system.iceberg_history for polaris.logs.daily_export: four snapshots on 2026-12-16 between 08:37:59 and 08:38:02, each the parent of the next">

## 한국어

> **관련 노트**: [ClickHouse에서 Apache Polaris를 거쳐 Iceberg 테이블에 쓰기](https://clickhouse.litkhai.dev/articles/feature/clickhouse-polaris-iceberg-write/)

로그는 ClickHouse에, 레이크는 Iceberg에 두고 카탈로그로 Apache Polaris를 쓰는 팀이 있다. 하루 한 번 오케스트레이터(Airflow)가 한국 시간(KST) 하루치 로그를 개인정보를 지운 채 Iceberg 테이블로 옮기고, Spark·Trino·PyIceberg가 Polaris를 거쳐 그 테이블을 읽게 하려 한다. 이 실습은 그 복사를 ClickHouse만으로 한다. Spark 작업도, 파일 업로드 단계도 없다.

### 답

- **ClickHouse가 Polaris를 거쳐 테이블에 쓴다.** Polaris 위의 `DataLakeCatalog` 데이터베이스(`catalog_type = 'rest'`)에서 테이블을 만들고(`CREATE TABLE … ENGINE = IcebergS3(…) PARTITION BY dt`) `INSERT … SELECT`로 추가한다. INSERT 한 번이 Polaris에 Iceberg 스냅샷 하나를 커밋하고, 다른 도구도 Polaris를 거쳐 읽는다. PyIceberg가 같은 행을 읽었다.
- **KST 날짜는 열로 저장한다.** `dt = toDate(ts, 'Asia/Seoul')`과 파티션 스펙 `identity(dt)`로 KST 하루가 파티션 하나가 된다(점검 결과 KST 00:00:00 → 23:59:58). timestamp에 Iceberg `day()` 변환을 걸면 UTC 날짜로 나뉜다.
- **개인정보는 같은 문장에서 지운다.** 내보내기 `SELECT`의 `replaceRegexpAll`. 점검 쿼리에서 주민번호·전화번호가 남은 행은 0건이다.
- **하루를 다시 돌리려면 먼저 지운다.** 같은 날을 한 번 더 INSERT하면 중복이 붙는다(하루 86,400행). 26.8에서 `ALTER TABLE … DROP PARTITION`은 거부된다(`Table engine IcebergS3 doesn't support partitioning`). `ALTER TABLE … DELETE WHERE dt = <day>`는 된다. position delete로 `overwrite` 스냅샷을 커밋하고, 다음 INSERT 뒤 ClickHouse와 PyIceberg 모두 43,200행이다.
- **설정.** 데이터베이스에 `allow_database_iceberg = 1`, 쓰기에 `allow_insert_into_iceberg = 1`과 `write_full_path_in_iceberg_metadata = 1`. ClickHouse Cloud에서는 데이터베이스에 `storage_endpoint = 'https://s3.<region>.amazonaws.com'`과 `force_add_bucket = 1`도 필요했다. 없으면 읽기 요청이 `us-east-1`로 서명돼 S3가 거부했다.
- **네트워크.** ClickHouse Cloud가 직접 Polaris를 호출한다. 이 실습의 Polaris는 공인 주소를 쓰고, 보안 그룹은 서비스의 egress IP(Cloud API에서 조회)와 관리용 IP 하나만 들인다.

<img src="results/img/02-daily-rows-kst.jpg" width="1512" alt="ClickHouse Cloud SQL 콘솔: polaris.logs.daily_export 점검 쿼리 결과, KST 이틀 각각 43,200행, 첫 시각 00:00:00, 마지막 23:59:58, pii_left 0">

### 구성

위 English 절의 다이어그램과 같다.

### 실행 — 로컬(Docker)

```bash
cd local
./run.sh                       # RustFS + Polaris + ClickHouse. 카탈로그, principal, 테이블, 이틀치 내보내기, 재실행, PyIceberg 읽기
docker compose down -v         # 모두 삭제
```

로컬에서는 데이터베이스가 RustFS를 정적 키로 읽고 쓴다(`vended_credentials = 0`, `sql/10-database-local.sql` 참고). Cloud 실행은 Polaris가 내준 자격 증명을 쓴다.

### 실행 — ClickHouse Cloud + AWS

```bash
cd cloud
cp env.example .env            # ClickHouse Cloud 호스트·사용자·비밀번호, 서비스 IAM role, 관리용 IP
./01-infra.sh                  # 버킷, 스토리지 role(Polaris EC2 role과 ClickHouse 서비스 role이 assume), SG, Polaris를 띄운 EC2
./02-polaris-setup.sh          # 카탈로그 lake(roleArn, region), principal clickhouse, role, 네임스페이스 logs
./03-run.sh                    # 아래 SQL 파일을 Cloud 서비스에서 실행한 뒤 Polaris loadTable
./03-run.sh cleanup            # ClickHouse 데이터베이스 polaris, src 삭제
./99-destroy.sh                # EC2, SG, 버킷, role, instance profile 삭제
```

`01-infra.sh`는 비용이 드는 자원(t4g.medium 한 대, 버킷 하나)을 만든다. `.env`, `.state`, `.polaris-client`는 로컬에만 둔다(gitignore).

파일별 역할은 English 절의 표와 같다.

### 결과 (2026-12-16)

| 점검 | 로컬(26.8.39.19, RustFS) | Cloud(26.8.1.969, S3) |
|---|---|---|
| Polaris를 거친 테이블 생성 | 됨, format v2, 스펙 `identity(dt)` | 됨, format v2, 스펙 `identity(dt)` |
| KST 하루 내보내기(43,200행) | 0.24초, 0.21초 | 0.703초, 0.881초 |
| `dt`별 행 수, KST 범위, 남은 개인정보 | 각 43,200, 00:00:00–23:59:58, 0 | 각 43,200, 00:00:00–23:59:58, 0 |
| 정리 없이 재실행 | 그날 86,400(중복) | — |
| `DROP PARTITION` | 거부(`NOT_IMPLEMENTED`) | — |
| `DELETE WHERE dt = …` 후 재내보내기 | 43,200 | 43,200, 스냅샷 `append, append, overwrite, append` |
| Polaris를 거친 PyIceberg 읽기 | 86,400행, 마스킹된 메시지 | 86,400행, 마스킹된 메시지 |

Cloud SQL 콘솔에서 본 카탈로그와 테이블 스냅샷:

<img src="results/img/01-linked-catalog.jpg" width="1512" alt="ClickHouse Cloud SQL 콘솔 사이드바: Linked catalogs 아래 polaris, IS3 표시가 붙은 테이블 logs.daily_export 하나">

<img src="results/img/03-iceberg-history.jpg" width="1512" alt="polaris.logs.daily_export의 system.iceberg_history: 2026-12-16 08:37:59부터 08:38:02까지 스냅샷 네 개, 각각 다음 스냅샷의 부모">
