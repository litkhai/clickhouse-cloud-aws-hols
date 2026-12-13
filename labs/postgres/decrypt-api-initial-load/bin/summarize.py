#!/usr/bin/env python3
"""Summarize the mock API's request log: epoch_s, rows, status, latency_ms, attempt."""
import statistics
import sys

rows = [l.strip().split(",") for l in open(sys.argv[1]) if l.strip()]
if not rows:
    print("api: no requests"); sys.exit()
t = [float(r[0]) for r in rows]
span = max(t) - min(t) or 1
ok = [r for r in rows if r[2] == "200"]
lat = sorted(float(r[3]) for r in ok)
p = lambda q: lat[min(len(lat) - 1, int(q * len(lat)))] if lat else 0
# Peak concurrency of successful calls, from (end - latency, end) intervals.
ev = []
for r in ok:
    end = float(r[0]); ev += [(end - float(r[3]) / 1000, 1), (end, -1)]
cur = peak = 0
for _, d in sorted(ev):
    cur += d; peak = max(peak, cur)
print(f"api_calls={len(rows)} ok={len(ok)} http429={sum(r[2] == '429' for r in rows)} http500={sum(r[2] == '500' for r in rows)} "
      f"retries={sum(int(r[4]) > 1 for r in rows)} span_s={span:.1f} calls_per_s={len(rows) / span:.1f} ok_per_s={len(ok) / span:.1f} "
      f"rows_ok={sum(int(r[1]) for r in ok)} p50_ms={p(0.5):.0f} p95_ms={p(0.95):.0f} p99_ms={p(0.99):.0f} "
      f"throttle_pct={100 * sum(r[2] == '429' for r in rows) / len(rows):.1f} peak_concurrency={peak}")
