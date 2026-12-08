#!/usr/bin/env bash
# Point the proxy at the read-write (rw) or read-only (ro) service and check who answers.
. "$(dirname "$0")/_lib.sh"
case "${1:-}" in rw) T=$CH_RW_HOST;; ro) T=$CH_RO_HOST;; *) echo "usage: $0 rw|ro"; exit 2;; esac
[ -f "$OUT/services" ] || echo "$(direct "$CH_RW_HOST" | svc_of) $(direct "$CH_RO_HOST" | svc_of)" > "$OUT/services"
read -r RW_SVC RO_SVC < "$OUT/services"; [ "$1" = rw ] && WANT=$RW_SVC || WANT=$RO_SVC
sed -e "s/__TARGET__/$T/g" -e "s/__PROXY_NAME__/$PROXY_NAME/g" nginx.conf.tmpl > "$OUT/nginx.conf"
# docker cp, not a bind mount: a replaced file on a bind mount can go unseen by the container.
docker cp "$OUT/nginx.conf" "$CONTAINER:/etc/nginx/nginx.conf"
docker exec "$CONTAINER" nginx -t -q
docker exec "$CONTAINER" nginx -s reload 2>/dev/null
sleep 2
h=$(via_http | svc_of); n=$(via_native | svc_of)
[ "$h" = "$WANT" ] && pass "HTTP   $PROXY_NAME:$HTTP_PORT -> $1 ($h)" || fail "HTTP   -> $1: got '$h', want $WANT"
[ "$n" = "$WANT" ] && pass "native $PROXY_NAME:$NATIVE_PORT -> $1 ($n)" || fail "native -> $1: got '$n', want $WANT"
exit $FAILED
