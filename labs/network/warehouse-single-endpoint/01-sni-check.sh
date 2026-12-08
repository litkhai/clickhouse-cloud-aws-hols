#!/usr/bin/env bash
# How a ClickHouse Cloud endpoint picks the service: same IPs, selected by TLS SNI.
. "$(dirname "$0")/_lib.sh"
FAKE="$PROXY_NAME"
rw_ips=$(dig +short "$CH_RW_HOST" | sort | tr '\n' ' '); ro_ips=$(dig +short "$CH_RO_HOST" | sort | tr '\n' ' ')
echo "read-write IPs: $rw_ips"; echo "read-only  IPs: $ro_ips"
[ "$rw_ips" = "$ro_ips" ] && pass "both services resolve to the same IPs" || echo "INFO  the services resolve to different IPs"
IP=$(dig +short "$CH_RW_HOST" | head -1)

RW_SVC=$(direct "$CH_RW_HOST" | svc_of); RO_SVC=$(direct "$CH_RO_HOST" | svc_of)
echo "read-write answers as $RW_SVC-*, read-only as $RO_SVC-*"
echo "$RW_SVC $RO_SVC" > "$OUT/services"

# 1. SNI = another name (what a client sends when it dials a Cloud Map / CNAME / proxy name)
r=$(curl -sS -m 20 -o /dev/null -w '%{http_code}' -u "$CH_USER:$CH_PASSWORD" "https://$FAKE:8443/?query=SELECT%201" \
    --connect-to "$FAKE:8443:$CH_RW_HOST:8443" 2>&1 || true); echo "  $r"
case "$r" in *"(35)"*) pass "HTTPS with SNI=$FAKE: TLS handshake reset";; *) fail "HTTPS with SNI=$FAKE: $r";; esac
r=$(echo | openssl s_client -connect "$CH_RW_HOST:9440" -servername "$FAKE" 2>&1 | grep -c 'BEGIN CERTIFICATE' || true)
[ "$r" = 0 ] && pass "native 9440 with SNI=$FAKE: no certificate, connection reset" || fail "native 9440 with SNI=$FAKE got a certificate"

# 2. no SNI at all (connect by IP)
r=$(curl -sS -m 20 -k -o /dev/null -w '%{http_code}' "https://$IP:8443/" 2>&1 || true); echo "  $r"
case "$r" in *"(35)"*) pass "HTTPS by IP (no SNI): TLS handshake reset";; *) fail "HTTPS by IP: $r";; esac

# 3. SNI right, Host header wrong: the Host header does not matter
r=$(curl -sS -m 90 -u "$CH_USER:$CH_PASSWORD" -H "Host: $FAKE" "https://$CH_RW_HOST:8443/?query=SELECT%20hostName()" | svc_of)
[ "$r" = "$RW_SVC" ] && pass "SNI=read-write, Host=$FAKE: read-write answers" || fail "SNI right, Host wrong: $r"

# 4. read-only name sent to an IP taken from the read-write name: SNI wins, not the IP
r=$(curl -sS -m 90 -u "$CH_USER:$CH_PASSWORD" --resolve "$CH_RO_HOST:8443:$IP" "https://$CH_RO_HOST:8443/?query=SELECT%20hostName()" | svc_of)
[ "$r" = "$RO_SVC" ] && pass "SNI=read-only on the read-write IP: read-only answers (DNS/L4 retargeting cannot switch services)" || fail "SNI=read-only on read-write IP: $r"
exit $FAILED
