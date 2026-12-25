#!/usr/bin/env python3
"""Summaries of out/*.csv.   python3 report.py --sf N [--loads]
Answers: result hash against R (run.py --target R). Common set = queries every listed target finished in every run.
Cost: list prices of ap-northeast-1 read 2026-12-25 (PRICES). Athena per query from what GetQueryExecution reports;
ClickHouse and Aurora = hourly price x wall time of the runs (they are billed by the hour, busy or not)."""
import argparse, csv, datetime as dt, json, math, os, statistics as st
OUT = os.environ.get("LAB_OUT", os.path.join(os.path.dirname(os.path.abspath(__file__)), "out"))
PRICES = {"dpu_h": 0.35, "tb": 5.0, "ch_h": 8 * 0.38563, "aurora_h": 1.502}  # ClickHouse: Scale, 2 x 32 GiB = 8 units


def rd(p):
    return list(csv.DictReader(open(p, newline=""))) if os.path.isfile(p) else []


def cost(t, r):
    s = float(r["seconds"] or 0)
    if t == "AD":
        return float(r["dpu_ms"] or 0) / 3.6e6 * PRICES["dpu_h"]
    if t == "A3":  # rounded up to the MB, 10 MB minimum; failed queries are not charged
        mb = max(10, math.ceil(float(r["scanned_bytes"] or 0) / 1e6))
        return (mb / 1e6 * PRICES["tb"]) if r["status"] != "error" else 0
    return s / 3600 * PRICES["aurora_h" if t == "E" else "ch_h"]


def batch(sf):
    d = {t: rd("%s/batch-%s-sf%d.csv" % (OUT, t, sf)) for t in ("AD", "A3", "CI", "CM")}
    e = rd("%s/E/sf%d-scale-ice.csv" % (OUT, sf))
    d["E"] = [dict(r, run="0" if r["run_type"] == "cold" else r["iter"]) for r in e if r["status"] != "skipped"]
    return {t: v for t, v in d.items() if v}


def close(a, b):
    try:
        x, y = json.loads(a), json.loads(b)
        return len(x) == len(y) and all((u is None) == (v is None) and (u is None or abs(float(u) - float(v)) <= max(.05, 1e-6 * abs(float(v)))) for u, v in zip(x, y))
    except ValueError:
        return False


def gm(v):
    return math.exp(sum(math.log(max(x, 1e-3)) for x in v) / len(v)) if v else float("nan")


def main():
    p = argparse.ArgumentParser(); p.add_argument("--sf", type=int, required=True); p.add_argument("--loads", action="store_true")
    p.add_argument("--targets", default="AD,A3,E,CI,CM")
    p.add_argument("--ch-units", type=int, default=8, help="ClickHouse compute units of 8 GiB in the service: 8 = 2 x 32 GiB, 30 = 2 x 120 GiB")
    a = p.parse_args()
    PRICES["ch_h"] = a.ch_units * 0.38563
    ref = {r["query"]: r for r in rd("%s/R/sf%d-correctness.csv" % (OUT, a.sf))}
    d = {t: v for t, v in batch(a.sf).items() if t in a.targets.split(",")}
    print("target | asked | ok | timeout | oom | error | same as R | other answer")
    for t, rows in d.items():
        f = {r["query"]: r for r in rows if r["run"] == "0"}
        c = lambda s: sum(r["status"] == s for r in f.values())  # noqa: E731
        bad = [q for q, r in f.items() if r["status"] == "ok" and ref.get(q, {}).get("status") == "ok" and r["result_hash"] != ref[q]["result_hash"]]
        print(t, len(f), c("ok"), c("timeout"), c("oom"), c("error"), c("ok") - len(bad), " ".join(
            "%s(%s/%s%s)" % (q[5:], f[q]["rows"], ref[q]["rows"], " sums=" if close(f[q]["col_sums"], ref[q]["col_sums"]) else "") for q in bad), sep=" | ")
        for q, r in f.items():
            if r["status"] != "ok":
                print("   ", q, r["status"], r["seconds"], r["error"][:150])
    ok = [{q for q in {r["query"] for r in rows} if all(r["status"] == "ok" for r in rows if r["query"] == q)} for rows in d.values()]
    common = set.intersection(*ok) if ok else set()
    print("\ncommon set: %d queries\ntarget | first total s | first geomean | repeat total s (median of repeats) | repeat geomean | first $ | repeat $" % len(common))
    for t, rows in d.items():
        A = {q: [r for r in rows if r["query"] == q] for q in common}
        f = [float(r["seconds"]) for v in A.values() for r in v if r["run"] == "0"]
        w = [st.median([float(r["seconds"]) for r in v if r["run"] != "0"] or [float("nan")]) for v in A.values()]
        cf = sum(cost(t, r) for v in A.values() for r in v if r["run"] == "0")
        cw = sum(st.median([cost(t, r) for r in v if r["run"] != "0"] or [0]) for v in A.values())
        print(t, "%.0f" % sum(f), "%.2f" % gm(f), "%.0f" % sum(w), "%.2f" % gm(w), "%.3f" % cf, "%.3f" % cw, sep=" | ")
    if a.loads:
        for mode, groups in (("load", None), ("heavy", None), ("mixed", ("dash", "heavy"))):
            print("\n%s: target | %s | ok/all | wall s | q/s | p50 | p95 | $ per 1000 queries | $ per hour at this rate" % (
                mode, "analysts, user kind" if groups else "conc"))
            for t in a.targets.split(","):
                rows = rd("%s/%s-%s-sf%d.csv" % (OUT, mode, t, a.sf))
                for c in sorted({int(r["conc"]) for r in rows}):
                    R = [r for r in rows if int(r["conc"]) == c]
                    b = [dt.datetime.fromisoformat(r["ts"]).timestamp() for r in R]
                    wall = max(x + float(r["seconds"]) for x, r in zip(b, R)) - min(b)
                    # Athena: the queries themselves; the others: the machine for as long as the phase took
                    k = sum(cost(t, r) for r in R) if t[0] == "A" else wall / 3600 * PRICES["aurora_h" if t == "E" else "ch_h"]
                    done = sum(r["status"] == "ok" for r in R)
                    for g in groups or ("",):
                        G = [r for r in R if r["run"].startswith(g)]
                        s = sorted(float(r["seconds"]) for r in G if r["status"] == "ok")
                        if G:
                            print(t, ("%d %s" % (c, g)).strip(), "%d/%d" % (len(s), len(G)), "%.1f" % wall, "%.2f" % (len(s) / wall),
                                  "%.2f" % st.median(s) if s else "-", "%.2f" % s[int(.95 * len(s))] if s else "-",
                                  "%.2f" % (k / done * 1000) if done and not groups else "", "%.2f" % (k / wall * 3600), sep=" | ")


main()
