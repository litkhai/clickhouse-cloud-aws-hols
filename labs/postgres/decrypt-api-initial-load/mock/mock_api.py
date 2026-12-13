#!/usr/bin/env python3
"""Mock decrypt API for the initial-load rehearsal.

POST /decrypt {"rows": [{"tenant": ..., "props": ...}]} -> {"rows": [<props as an object>]}

It behaves like a small application API in front of KMS:
  - latency = BASE_MS + PER_ROW_US * rows, +-JITTER %, slept while a slot is held;
  - at most LIMIT requests at once; a request that finds no free slot gets 429 at once (API Gateway throttle style);
  - FAIL_PCT % of requests return 500 (0 by default).
Every request is appended to LOG as: epoch_s, rows, status, latency_ms, attempt (from the X-Attempt header).

Env: PORT (18765) BASE_MS (200) PER_ROW_US (40) JITTER (15) LIMIT (32) FAIL_PCT (0) LOG (requests.csv) TOKEN (lab-token)
"""
import json
import os
import random
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(os.environ.get("PORT", 18765))
BASE_MS = float(os.environ.get("BASE_MS", 200))
PER_ROW_US = float(os.environ.get("PER_ROW_US", 40))
JITTER = float(os.environ.get("JITTER", 15)) / 100
LIMIT = int(os.environ.get("LIMIT", 32))
FAIL_PCT = float(os.environ.get("FAIL_PCT", 0))
TOKEN = os.environ.get("TOKEN", "lab-token")
LOG = open(os.environ.get("LOG", "requests.csv"), "a", buffering=1)
SLOTS = threading.BoundedSemaphore(LIMIT)
LOCK = threading.Lock()


def log(rows, status, ms, attempt):
    with LOCK:
        LOG.write(f"{time.time():.3f},{rows},{status},{ms:.1f},{attempt}\n")


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def reply(self, code, obj):
        body = json.dumps(obj, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        t0 = time.time()
        n = int(self.headers.get("content-length", 0))
        raw = self.rfile.read(n)
        attempt = self.headers.get("x-attempt", "1")
        if self.headers.get("authorization") != "Bearer " + TOKEN:
            log(0, 401, 0, attempt)
            return self.reply(401, {"error": "unauthorized"})
        rows = json.loads(raw)["rows"]
        if not SLOTS.acquire(blocking=False):
            log(len(rows), 429, (time.time() - t0) * 1000, attempt)
            return self.reply(429, {"error": "too many requests"})
        try:
            time.sleep((BASE_MS / 1000 + PER_ROW_US * len(rows) / 1e6) * (1 + random.uniform(-JITTER, JITTER)))
            if random.random() * 100 < FAIL_PCT:
                log(len(rows), 500, (time.time() - t0) * 1000, attempt)
                return self.reply(500, {"error": "internal"})
            # "Decrypt": the lab's ciphertext is 'v1:' + plaintext JSON, so strip the prefix.
            out = [json.loads(r["props"][3:]) for r in rows]
        finally:
            SLOTS.release()
        log(len(rows), 200, (time.time() - t0) * 1000, attempt)
        self.reply(200, {"rows": out})


if __name__ == "__main__":
    srv = ThreadingHTTPServer(("0.0.0.0", PORT), H)
    srv.daemon_threads = True
    print(f"mock decrypt API on :{PORT} limit={LIMIT} base={BASE_MS}ms per_row={PER_ROW_US}us", flush=True)
    srv.serve_forever()
