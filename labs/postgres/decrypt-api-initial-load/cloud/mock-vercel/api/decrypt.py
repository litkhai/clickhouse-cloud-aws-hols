"""Mock decrypt API as a Vercel Python function, for the Cloud rehearsal (cloud/README in ../README.md).

Same latency model as ../../mock/mock_api.py: 200 ms + 40 us per row, +-15 %, optional FAIL_PCT % of 500s, and
"decrypt" = strip the 'v1:' prefix. No shared concurrency limit: serverless instances scale out, so 429s are not
reproduced here (the local runs cover them). The bearer token comes from the MOCK_TOKEN environment variable.
"""
import json
import os
import random
import time
from http.server import BaseHTTPRequestHandler

BASE_MS = float(os.environ.get("BASE_MS", 200))
PER_ROW_US = float(os.environ.get("PER_ROW_US", 40))
JITTER = float(os.environ.get("JITTER", 15)) / 100
FAIL_PCT = float(os.environ.get("FAIL_PCT", 0))
TOKEN = os.environ.get("MOCK_TOKEN", "")


class handler(BaseHTTPRequestHandler):
    def reply(self, code, obj):
        body = json.dumps(obj, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if not TOKEN or self.headers.get("authorization") != "Bearer " + TOKEN:
            return self.reply(401, {"error": "unauthorized"})
        rows = json.loads(self.rfile.read(int(self.headers.get("content-length", 0))))["rows"]
        time.sleep((BASE_MS / 1000 + PER_ROW_US * len(rows) / 1e6) * (1 + random.uniform(-JITTER, JITTER)))
        if random.random() * 100 < FAIL_PCT:
            return self.reply(500, {"error": "internal"})
        self.reply(200, {"rows": [json.loads(r["props"][3:]) for r in rows]})
