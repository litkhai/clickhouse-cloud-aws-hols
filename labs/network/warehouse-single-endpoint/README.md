# One address for the services of a warehouse — SNI and a TLS-terminating proxy

> **Run on 2026-12-08** (`01` → `04` → `99`, ClickHouse Cloud 26.8.1 in `ap-northeast-2`, one warehouse with a
> read-write service and a read-only service, public endpoints, nginx 1.27 in Docker on a Mac). Record:
> [RUN-2026-12-08.md](RUN-2026-12-08.md). Not run: private endpoint (PrivateLink), AWS Cloud Map itself,
> stopping the read-write service.
>
> **2026-12-08 실행**(`01` → `04` → `99`, `ap-northeast-2`의 ClickHouse Cloud 26.8.1, 읽기·쓰기 서비스와 읽기 전용
> 서비스가 있는 warehouse 하나, 공개 엔드포인트, Mac의 Docker에서 nginx 1.27). 기록:
> [RUN-2026-12-08.md](RUN-2026-12-08.md). 실행 안 함: private endpoint(PrivateLink), AWS Cloud Map 자체, 쓰기
> 서비스 중지.

[English](#english) | [한국어](#한국어)

## English

With compute-compute separation, a warehouse has several services over the same data, and each service has its
own endpoint. Teams that split BI reads onto a read-only service often want **one address** for their
applications, and to move that address between services — for example to the read-write service at night,
when the read-only service is stopped. Putting an internal DNS name (AWS Cloud Map, a CNAME) or an L4 proxy in
front does not work; this lab shows why, and what does.

```
 client ── https://analytics.example.internal:18443 ──┐        ┌─► read-write service  (SNI = its host)
        └─ native  analytics.example.internal:19440 ──┤ nginx ─┤
                                                      │ (TLS)  └─► read-only service   (SNI = its host)
                             one name, one certificate┘   target chosen in nginx.conf, switched by reload
```

### What it shows

| Step | Script | Checks |
|---|---|---|
| 1 | `01-sni-check.sh` | Both services resolve to the same IPs. A TLS handshake with another name in SNI, or with no SNI (by IP), is reset — HTTPS 8443 and native 9440. A wrong `Host` header alone does not matter. The read-only host name sent to an IP taken from the read-write name reaches the read-only service: the IP does not pick the service, SNI does |
| 2 | `02-proxy-up.sh` | nginx with a self-signed certificate for `PROXY_NAME`, terminating TLS and opening a new TLS connection upstream with SNI = the service's host (`proxy_ssl_name`), for HTTP (`http`) and native (`stream`) |
| 3 | `03-switch.sh rw\|ro` | Rewrites the target, reloads nginx, checks over HTTP and native that the expected service answers (by `hostName()`) |
| 4 | `04-stop-read.sh` (optional) | Proxy → read-write; stops the read-only service through the Cloud API (`PATCH …/services/{id}/state`), checks the read-write service still answers and that the stopped service resets the TLS handshake; starts it again and times both |
| 99 | `99-destroy.sh` | Removes the container and `out/`. The services are left as they are |

### Requirements

- A ClickHouse Cloud warehouse with a read-write service and a read-only service (add a read-only service to the
  warehouse in the console: [Warehouses](https://clickhouse.com/docs/cloud/reference/warehouses)). The same user and password work on both.
- Your IP in both services' IP access lists.
- Docker, `curl`, `openssl`, `dig`, `clickhouse client` (native check).
- For step 4 only: an OpenAPI key with rights to the service, the organization id and the read-only service id.
  Starting the read-only service again bills its compute until it idles.

```bash
cp env.example .env      # fill in, mode 600
./01-sni-check.sh
./02-proxy-up.sh         # target = read-write
./03-switch.sh ro
./03-switch.sh rw
./04-stop-read.sh        # optional
./99-destroy.sh
```

Each check prints `PASS` or `FAIL`; a script exits non-zero if any check failed.

### Notes

- **The client must trust the proxy's certificate.** The proxy presents its own certificate for `PROXY_NAME`; in
  a real deployment issue it from your internal CA (or ACM Private CA) and distribute that CA to clients. The lab
  uses a self-signed certificate: curl gets `--cacert`, and `clickhouse client`, which has no CA flag, runs with
  `--accept-invalid-certificate` for that hop only. The proxy itself verifies the ClickHouse Cloud certificate.
- **`proxy_ssl_verify_depth`** defaults to 1 in nginx, which fails on the Cloud certificate chain
  (`unable to get local issuer certificate`). The template sets 4.
- **Switching is a config reload.** Connections already open stay on the old target until they close; new ones go
  to the new target.
- A stopped service and a wrong SNI fail the same way (TLS reset), so the error alone does not tell them apart.
- Instead of stopping the read-only service at night, the proxy can point at the read-write service and leave the
  read-only service idle: with no queries it idles, and the first query wakes it.

## 한국어

compute-compute 분리를 쓰면 warehouse 하나에 같은 데이터를 보는 서비스가 여럿 생기고, 서비스마다 엔드포인트가
따로 있습니다. BI 조회를 읽기 전용 서비스로 떼어 낸 팀은 애플리케이션용 **주소 하나**를 두고, 그 주소가 가리키는
서비스를 바꾸고 싶어 합니다. 예를 들어 읽기 전용 서비스를 내리는 밤에는 쓰기 서비스로 보내는 식입니다. 앞에
사내 DNS 이름(AWS Cloud Map, CNAME)이나 L4 프록시를 두는 방식으로는 되지 않습니다. 이 실습은 그 이유와 되는
방법을 보여 줍니다.

```
 클라이언트 ── https://analytics.example.internal:18443 ──┐        ┌─► 쓰기 서비스      (SNI = 그 서비스 호스트)
           └─ native  analytics.example.internal:19440 ──┤ nginx ─┤
                                                         │ (TLS)  └─► 읽기 전용 서비스 (SNI = 그 서비스 호스트)
                                이름 하나, 인증서 하나 ──┘   대상은 nginx.conf에서 고르고 reload로 바꿈
```

### 보여 주는 것

| 단계 | 스크립트 | 확인 내용 |
|---|---|---|
| 1 | `01-sni-check.sh` | 두 서비스가 같은 IP로 풀립니다. SNI에 다른 이름을 넣거나 SNI 없이(IP로) 접속하면 TLS 핸드셰이크가 끊깁니다(HTTPS 8443, native 9440 모두). `Host` 헤더만 다른 것은 상관없습니다. 쓰기 서비스 이름에서 얻은 IP로 읽기 전용 서비스 이름을 보내면 읽기 전용 서비스가 응답합니다. 서비스를 고르는 것은 IP가 아니라 SNI입니다 |
| 2 | `02-proxy-up.sh` | `PROXY_NAME`용 자체 서명 인증서로 TLS를 끝내고, 서비스 호스트 이름을 SNI로(`proxy_ssl_name`) 새 TLS 연결을 여는 nginx. HTTP(`http`)와 native(`stream`) 모두 |
| 3 | `03-switch.sh rw\|ro` | 대상을 바꾸고 nginx를 reload한 뒤, HTTP와 native로 기대한 서비스가 응답하는지 `hostName()`으로 확인합니다 |
| 4 | `04-stop-read.sh`(선택) | 프록시를 쓰기 서비스로 돌리고, Cloud API(`PATCH …/services/{id}/state`)로 읽기 전용 서비스를 내립니다. 쓰기 서비스가 계속 응답하는지, 내려간 서비스는 TLS 핸드셰이크가 끊기는지 확인하고, 다시 켜면서 두 동작의 시간을 잽니다 |
| 99 | `99-destroy.sh` | 컨테이너와 `out/`을 지웁니다. 서비스는 그대로 둡니다 |

### 준비

- 쓰기 서비스와 읽기 전용 서비스가 있는 ClickHouse Cloud warehouse(콘솔에서 warehouse에 읽기 전용 서비스를 추가:
  [Warehouses](https://clickhouse.com/docs/cloud/reference/warehouses)).
  두 서비스에서 같은 사용자·비밀번호를 씁니다.
- 두 서비스의 IP 허용 목록에 내 IP.
- Docker, `curl`, `openssl`, `dig`, `clickhouse client`(native 확인용).
- 4단계만: 서비스 권한이 있는 OpenAPI 키, 조직 ID, 읽기 전용 서비스 ID. 읽기 전용 서비스를 다시 켜면 유휴로
  들어갈 때까지 compute 비용이 납니다.

```bash
cp env.example .env      # 채우고 mode 600
./01-sni-check.sh
./02-proxy-up.sh         # 대상 = 쓰기 서비스
./03-switch.sh ro
./03-switch.sh rw
./04-stop-read.sh        # 선택
./99-destroy.sh
```

확인마다 `PASS`나 `FAIL`을 출력하고, 하나라도 실패하면 스크립트가 0이 아닌 값으로 끝납니다.

### 참고

- **클라이언트가 프록시 인증서를 신뢰해야 합니다.** 프록시는 `PROXY_NAME`용 자체 인증서를 내밉니다. 실제 구성에서는
  사내 CA(또는 ACM Private CA)로 발급하고 그 CA를 클라이언트에 배포합니다. 실습은 자체 서명 인증서를 씁니다. curl은
  `--cacert`를 쓰고, CA 옵션이 없는 `clickhouse client`는 이 구간에서만 `--accept-invalid-certificate`로 실행합니다.
  ClickHouse Cloud 인증서는 프록시가 검증합니다.
- **`proxy_ssl_verify_depth`** 는 nginx 기본값이 1이라 Cloud 인증서 체인 검증에 실패합니다
  (`unable to get local issuer certificate`). 템플릿은 4로 둡니다.
- **전환은 설정 reload입니다.** 이미 열린 연결은 닫힐 때까지 이전 대상에 남고, 새 연결이 새 대상으로 갑니다.
- 내려간 서비스와 잘못된 SNI는 같은 방식(TLS 끊김)으로 실패하므로, 오류만으로는 둘을 구분할 수 없습니다.
- 밤에 읽기 전용 서비스를 내리는 대신 프록시만 쓰기 서비스로 돌리고 읽기 전용 서비스는 유휴로 둘 수도 있습니다.
  조회가 없으면 유휴로 들어가고, 첫 조회에 다시 깨어납니다.
