#!/usr/bin/env python3
"""api_decrypt_props(tenant_id String, props String) -> String — the UDF of ../clickpipes-decrypt-api-refresh,
with one change for an initial load: HTTP 429 and 5xx are retried with exponential backoff (0.25 s, 0.5 s, 1 s ...
up to `retries` attempts) instead of 3 quick attempts, and each try sends X-Attempt so the API's log counts retries.

ClickHouse starts the script once per block, writes the block's rows to stdin and closes it; the script sends the
rows in batches of `batch`, `workers` batches at a time, and writes one {"result": ...} line per row, in order.
Config: config.json next to this file (api_url, token, batch, workers, retries).
"""
import concurrent.futures
import json
import os
import sys
import time
import urllib.error
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
with open(os.path.join(HERE, "config.json")) as f:
    CFG = json.load(f)
BATCH = int(CFG.get("batch", 500))
WORKERS = int(CFG.get("workers", 4))
RETRIES = int(CFG.get("retries", 8))


def call(chunk):
    body = json.dumps({"rows": [{"tenant": r["tenant_id"], "props": r["props"]} for r in chunk]},
                      ensure_ascii=False).encode()
    last = None
    for attempt in range(1, RETRIES + 1):
        req = urllib.request.Request(CFG["api_url"], data=body, method="POST",
                                     headers={"content-type": "application/json",
                                              "authorization": "Bearer " + CFG["token"],
                                              "x-attempt": str(attempt)})
        try:
            with urllib.request.urlopen(req, timeout=25) as r:
                out = json.load(r)["rows"]
            if len(out) != len(chunk):
                raise RuntimeError(f"decrypt API returned {len(out)} rows for {len(chunk)}")
            return out
        except urllib.error.HTTPError as e:
            if e.code in (401, 403):
                raise RuntimeError(f"decrypt API refused the call: HTTP {e.code}") from None
            last = RuntimeError(f"decrypt API HTTP {e.code}")
        except Exception as e:  # timeouts, connection errors
            last = e
        time.sleep(min(0.25 * 2 ** (attempt - 1), 8))
    raise RuntimeError(f"decrypt API failed after {RETRIES} attempts: {last}")


def main():
    rows = [json.loads(line) for line in sys.stdin if line.strip()]
    chunks = [rows[i:i + BATCH] for i in range(0, len(rows), BATCH)]
    with concurrent.futures.ThreadPoolExecutor(max_workers=min(WORKERS, len(chunks)) or 1) as ex:
        results = list(ex.map(call, chunks))
    w = sys.stdout.write
    for part in results:
        for props in part:
            w(json.dumps({"result": json.dumps(props, ensure_ascii=False)}, ensure_ascii=False) + "\n")
    sys.stdout.flush()


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        print(f"api_decrypt_props: {e}", file=sys.stderr)
        sys.exit(1)
