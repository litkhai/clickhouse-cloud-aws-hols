#!/usr/bin/env bash
# Start nginx on this machine as the single address, pointing at the read-write service.
. "$(dirname "$0")/_lib.sh"
openssl req -x509 -newkey rsa:2048 -nodes -days 7 -subj "/CN=$PROXY_NAME" \
  -addext "subjectAltName=DNS:$PROXY_NAME" -keyout "$OUT/proxy.key" -out "$OUT/proxy.crt" 2>/dev/null
docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
docker run -d --name "$CONTAINER" -p "$HTTP_PORT:8443" -p "$NATIVE_PORT:9440" "$NGINX_IMAGE" >/dev/null
docker cp "$OUT/proxy.crt" "$CONTAINER:/etc/nginx/proxy.crt"
docker cp "$OUT/proxy.key" "$CONTAINER:/etc/nginx/proxy.key"
./03-switch.sh rw
