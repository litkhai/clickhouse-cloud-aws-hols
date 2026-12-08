#!/usr/bin/env bash
# Remove the proxy container and generated files. The ClickHouse Cloud services are left as they are.
. "$(dirname "$0")/_lib.sh"
docker rm -f "$CONTAINER" >/dev/null 2>&1 && echo "removed $CONTAINER" || echo "no $CONTAINER"
rm -rf "$OUT"
