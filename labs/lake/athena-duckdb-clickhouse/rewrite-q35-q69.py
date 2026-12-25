#!/usr/bin/env python3
"""query35 and query69 on ClickHouse MergeTree with the correlated EXISTS written as IN; the answers are compared with R.

    uv run --python 3.12 --with boto3 --with clickhouse-connect rewrite-q35-q69.py

In the MergeTree schema c_customer_sk is Int64 and the fact table keys are Nullable(Int64). The two types differ, so the plan
of the correlated EXISTS (26.8.1.1107) joins without the key equality and filters afterwards. In the Iceberg tables both are
Nullable and the plan is an ordinary equality join. IN does not depend on that. Not part of the batch results.
"""
import argparse, csv, os, re
import bench
from run import OUT_DIR, load_config, summarize

ch = bench.ClickHouse(load_config(), argparse.Namespace(target="CM", sf=100, timeout=100))
with open(os.path.join(OUT_DIR, "R", "sf100-correctness.csv")) as f:
    ref = {r["query"]: r["result_hash"] for r in csv.DictReader(f)}
pat = re.compile(r"(NOT )?EXISTS \(\s*SELECT \*\s*(FROM [\s\S]*?WHERE) \(c\.c_customer_sk = (\w+)\)\s*AND", re.I)
for q in ("query35", "query69"):
    sql, n = pat.subn(lambda m: "c.c_customer_sk %sIN (SELECT %s %s %s IS NOT NULL AND" % ("NOT " if m[1] else "", m[3], m[2], m[3]), ch.sql(q))
    s, rows, _ = ch.run(sql)
    print("%s: %d subqueries rewritten, %.1f s, same answer as R: %s" % (q, n, s, summarize(rows)[0] == ref[q]))
