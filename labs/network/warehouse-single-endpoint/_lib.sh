# Sourced by every script. Loads ./.env and defines small helpers.
set -euo pipefail
cd "$(dirname "$0")"
[ -f .env ] || { echo "missing .env (copy env.example)"; exit 1; }
set -a; . ./.env; set +a
OUT=out; mkdir -p "$OUT"
CONTAINER=wse-proxy

# service id part of a server hostname: c-orangeaws-ba-92-server-swn9cti-0 -> c-orangeaws-ba-92
svc_of() { sed 's/-server-.*//'; }

# direct query to a service's own endpoint
direct() { curl -sS -m 90 -u "$CH_USER:$CH_PASSWORD" "https://$1:8443/?query=SELECT%20hostName()"; }

# query through the proxy, HTTP and native
via_http() { curl -sS -m 90 --cacert "$OUT/proxy.crt" --resolve "$PROXY_NAME:$HTTP_PORT:127.0.0.1" \
  -u "$CH_USER:$CH_PASSWORD" "https://$PROXY_NAME:$HTTP_PORT/?query=SELECT%20hostName()"; }
# clickhouse client has no flag for a custom CA; the proxy certificate is self-signed, so certificate
# checks are off for this hop only (the proxy itself verifies the ClickHouse Cloud certificate).
via_native() { clickhouse client --host 127.0.0.1 --port "$NATIVE_PORT" --secure --accept-invalid-certificate \
  --user "$CH_USER" --password "$CH_PASSWORD" -q 'SELECT hostName()'; }

pass() { echo "PASS  $*"; }
fail() { echo "FAIL  $*"; FAILED=1; }
FAILED=0
