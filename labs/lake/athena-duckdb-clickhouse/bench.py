#!/usr/bin/env python3
"""Run TPC-DS-derived queries on Athena (DuckDB engine / engine version 3) and ClickHouse Cloud, straight to each engine.

    uv run --python 3.12 --with boto3 --with clickhouse-connect bench.py batch --target AD|A3|CI|CM --sf N [--runs 3]
    uv run ...                                            bench.py load  --target AD|A3|CI|CM|E --sf N --conc 1,8,32
    uv run ...                                            bench.py heavy --target ... --conc 4,8 --requests 16,32
    uv run ...                                            bench.py mixed --target ... --dash 16 --analysts 4 --seconds 180

AD  Athena, DuckDB engine (workgroup ATHENA_WORKGROUP_DUCKDB)    Iceberg tables in the Glue catalog
A3  Athena engine version 3 (workgroup ATHENA_WORKGROUP)         the same tables
CI  ClickHouse Cloud                                             the same files, IcebergS3 tables (database ice_sf<N>)
CM  ClickHouse Cloud                                             MergeTree tables (database sf<N>)
E: the Aurora batch is run by run.py of ../../postgres/aurora-analytics-pg-clickhouse; the result hash is its summarize().

usage: fills dpu / dpu_ms of the AD rows afterwards: GetQueryExecution returns DpuCount and DpuConsumedInMillis only some time
after the query has succeeded (absent 6 s after, present two minutes after; 2026-12-25).
batch: 103 queries, concurrency 1. Run 0 is the first run (ClickHouse: SYSTEM DROP caches first; Athena has no cache control,
so it is only the first time this query text runs), then runs 1..N-1; a failed run 0 skips the rest.
load:  the DASH queries round-robin, a fixed number of requests per concurrency level, closed loop, one connection per worker.
Rewrites (nothing else is changed): AD/A3 table names get the _sf<N> suffix of the Glue tables; A3 only: date arithmetic,
date literals, GROUPING() in ORDER BY and avg(decimal); A3/CI/CM: division as double (float_div); CI/CM use the ClickHouse dialect of the same query set.
heavy: the same with the HEAVY queries.   mixed: dashboard users alone, then together with analysts who loop over HEAVY.
seconds is the client's wall time. Athena is polled every 100 ms; engine_ms / queue_ms / dpu / dpu_ms / scanned_bytes are
what GetQueryExecution reports.
"""
import argparse, concurrent.futures as cf, csv, datetime as dt, itertools, os, re, sys, threading, time
from decimal import Decimal

HERE = os.path.dirname(os.path.abspath(__file__))
OLD = os.path.join(HERE, "..", "..", "postgres", "aurora-analytics-pg-clickhouse")
sys.path.insert(0, OLD)
from run import WORK_DIR, OUT_DIR, list_queries, load_config, need, summarize  # noqa: E402

FIELDS = ["ts", "target", "sf", "mode", "conc", "query", "run", "seconds", "status", "rows", "result_hash", "col_sums",
          "engine_ms", "queue_ms", "dpu", "dpu_ms", "scanned_bytes", "query_id", "error"]
# short reporting queries: one fact table with dimensions, TOP 100
DASH = "query03 query07 query19 query42 query43 query52 query55 query68 query73 query98".split()
# complex queries, chosen by shape before any SF100 timing was seen (2026-12-25): each joins two or three sales channels, or sales
# with returns or inventory, with CTEs used several times
HEAVY = "query04 query11 query14_1 query23_1 query64 query72 query78 query95".split()
TABLES = ("call_center catalog_page catalog_returns catalog_sales customer customer_address customer_demographics date_dim "
          "household_demographics income_band inventory item promotion reason ship_mode store store_returns store_sales "
          "time_dim warehouse web_page web_returns web_sales web_site").split()
CACHES = ["FILESYSTEM CACHE", "MARK CACHE", "UNCOMPRESSED CACHE", "PAGE CACHE", "ICEBERG METADATA CACHE",
          "PARQUET METADATA CACHE", "QUERY CONDITION CACHE", "QUERY CACHE"]


# SQL-standard semantics; the settings the ClickHouse project uses for its own TPC-DS runs
# (tpcds-scripts engines/clickhouse/reference/upstream-settings.json)
CH_SETTINGS = {"join_use_nulls": 1, "group_by_use_nulls": 1, "union_default_mode": "DISTINCT", "intersect_default_mode": "DISTINCT",
               "joined_subquery_requires_alias": 0}


def strip_sql(s):
    return "\n".join(l for l in s.split("\n") if not l.lstrip().startswith("--")).strip().rstrip(";").strip()


def athena_sql(s, sf, v3):
    # a table name only where a table can stand: after FROM / JOIN / a comma, not after a dot, not an output alias
    pat = re.compile(r"((?:\bfrom|\bjoin|,)\s*\(?\s*)(%s)\b(?!\s*[.(])" % "|".join(TABLES), re.I)

    def table(m):
        t = m.group(2)
        # after a comma it is a table only inside a FROM list, not in a SELECT list (query49 item, query51 web_sales)
        head, n = m.string[:m.start(2)], 1
        while n:  # drop closed subqueries, then keep the innermost open one
            head, n = re.subn(r"\([^()]*\)", "", head)
        kw = re.findall(r"\b(select|from|join|where|by|having)\b", head.rsplit("(", 1)[-1], re.I)
        if m.group(1)[0] == "," and kw[-1].lower() not in ("from", "join"):
            return m.group(0)
        rest = m.string[m.end():]
        alias = re.match(r"\s+(?:as\s+)?(?!where\b|group\b|order\b|join\b|left\b|right\b|full\b|inner\b|cross\b|on\b|union\b"
                         r"|limit\b|having\b|intersect\b|except\b)[a-z_]\w*", rest, re.I)
        return m.group(1) + "%s_sf%d" % (t, sf) + ("" if alias else " " + t)
    s = pat.sub(table, s)
    if v3:
        def day(m):
            y, mo, d = m.group(1).split("-")
            return "date_add('day', %s%s, date '%s-%02d-%02d')" % (m.group(2) if m.group(2) == "-" else "", m.group(3), y, int(mo), int(d))
        s = re.sub(r"\(\s*cast\('([\d-]+)' as date\)\s*([+-])\s*(\d+)\s*\)", day, s, flags=re.I)
        s = re.sub(r"cast\('(\d+)-(\d+)-(\d+)' as date\)",
                   lambda m: "date '%s-%02d-%02d'" % (m.group(1), int(m.group(2)), int(m.group(3))), s, flags=re.I)
        s = re.sub(r"d1\.d_date \+ 5\b", "date_add('day', 5, d1.d_date)", s)
        # date column against a bare string
        s = re.sub(r"(?<!date )(?<!as )'(\d{4})-(\d{1,2})-(\d{1,2})'",
                   lambda m: "date '%s-%02d-%02d'" % (m.group(1), int(m.group(2)), int(m.group(3))), s, flags=re.I)
        # GROUPING() is not allowed in ORDER BY: use the output column that holds the same sum
        s = re.sub(r"(case when )grouping\(\w+\)\s*\+\s*grouping\(\w+\)( = 0 then \w+ end\s*,)", r"\1lochierarchy\2", s, flags=re.I)
        # avg(decimal) keeps the input scale
        s = re.sub(r"\bavg\s*\(", "avg(1e0 * ", s, flags=re.I)
        s = float_div(s)
    return s


def float_div(s):
    """a / b as a double: Athena v3 divides integers as integers and, like ClickHouse, cuts a decimal quotient to a fixed scale."""
    return "".join(p if i % 2 else re.sub(r"\s*/", " * 1e0 /", p) for i, p in enumerate(re.split(r"('[^']*')", s)))


class Failed(Exception):
    def __init__(self, status, msg, **stats):
        super().__init__(msg)
        self.status, self.stats = status, stats


class Athena:
    def __init__(self, cfg, a):
        import boto3
        from botocore.config import Config
        need(cfg, "AWS_REGION", "ATHENA_WORKGROUP", "ATHENA_WORKGROUP_DUCKDB", "GLUE_ICEBERG_DB")
        self.c = boto3.client("athena", region_name=cfg["AWS_REGION"], config=Config(retries={"mode": "adaptive", "max_attempts": 10}))
        self.v3 = a.target == "A3"
        self.wg = cfg["ATHENA_WORKGROUP" if self.v3 else "ATHENA_WORKGROUP_DUCKDB"]
        self.db, self.sf, self.timeout = cfg["GLUE_ICEBERG_DB"], a.sf, a.timeout

    def sql(self, q):
        with open(os.path.join(WORK_DIR, "queries", q + ".sql")) as f:
            return athena_sql(strip_sql(f.read()), self.sf, self.v3)

    def cold(self):
        pass

    def run(self, sql, fetch=True):
        t0 = time.monotonic()
        qid = self.c.start_query_execution(QueryString=sql, WorkGroup=self.wg,
                                           QueryExecutionContext={"Catalog": "AwsDataCatalog", "Database": self.db})["QueryExecutionId"]
        stopped = False
        while True:
            e = self.c.get_query_execution(QueryExecutionId=qid)["QueryExecution"]
            st = e["Status"]["State"]
            if st in ("SUCCEEDED", "FAILED", "CANCELLED"):
                break
            if not stopped and time.monotonic() - t0 > self.timeout:
                self.c.stop_query_execution(QueryExecutionId=qid)
                stopped = True
            time.sleep(0.1)
        x = e.get("Statistics", {})
        stats = dict(engine_ms=x.get("EngineExecutionTimeInMillis", ""), queue_ms=x.get("QueryQueueTimeInMillis", ""),
                     dpu=x.get("DpuCount", ""), dpu_ms=x.get("DpuConsumedInMillis", ""),
                     scanned_bytes=x.get("DataScannedInBytes", ""), query_id=qid)
        if st != "SUCCEEDED":
            msg = e["Status"].get("StateChangeReason", st)
            low = msg.lower()
            kind = "timeout" if stopped else "oom" if ("out of memory" in low or "exhausted" in low or "exceeded" in low and "memory" in low) else "error"
            raise Failed(kind, msg, **stats)
        rows = self.rows(qid)
        return time.monotonic() - t0, rows, stats

    def rows(self, qid):
        out, tok = [], None
        while True:
            r = self.c.get_query_results(QueryExecutionId=qid, **({"NextToken": tok} if tok else {}))
            cols = r["ResultSet"]["ResultSetMetadata"]["ColumnInfo"]
            page = [[c.get("VarCharValue") for c in row["Data"]] for row in r["ResultSet"]["Rows"]]
            # header row; Athena appends _1 to repeated names there but not in ColumnInfo
            if tok is None and page and all(re.fullmatch(re.escape(c["Name"]) + r"(_\d+)?", h or "") for h, c in zip(page[0], cols)):
                page = page[1:]
            out += page
            tok = r.get("NextToken")
            if not tok:
                break
        num = [bool(re.match(r"(tiny|small|big|huge|u)?int|decimal|double|float|real", c["Type"].lower())) for c in cols]

        def conv(v, n):
            if v is None or not n:
                return v
            return float(v) if v.lower() in ("nan", "inf", "-inf", "infinity", "-infinity") else Decimal(v)
        return [[conv(v, n) for v, n in zip(row, num)] for row in out]


class ClickHouse:
    def __init__(self, cfg, a):
        import clickhouse_connect
        need(cfg, "CH_HOST", "CH_USER", "CH_PASSWORD")
        self.iceberg, self.timeout = a.target == "CI", a.timeout
        self.c = clickhouse_connect.get_client(
            host=cfg["CH_HOST"], port=int(os.environ.get("CH_HTTP_PORT", 8443)), secure=os.environ.get("CH_SECURE", "1") == "1",
            username=cfg["CH_USER"], password=cfg["CH_PASSWORD"], database="%ssf%d" % ("ice_" if self.iceberg else "", a.sf),
            autogenerate_session_id=False, send_receive_timeout=a.timeout + 60, settings={"max_execution_time": a.timeout, **CH_SETTINGS})

    def sql(self, q):
        with open(os.path.join(WORK_DIR, "tpcds-scripts", "engines", "clickhouse", "queries", q + ".sql")) as f:
            s = strip_sql(f.read())
        # DuckDB dsdgen and the DDL name the column _sk (patches/query30.diff of the earlier lab does the same)
        return float_div(re.sub(r"\bc_last_review_date\b", "c_last_review_date_sk", s))

    def cold(self):
        for c in CACHES:
            try:
                self.c.command("SYSTEM DROP %s ON CLUSTER default" % c)
            except Exception as e:  # noqa: BLE001
                if c not in SEEN:
                    SEEN.add(c)
                    print("cold: %s refused: %s" % (c, " ".join(str(e).split())[:160]), flush=True)

    def run(self, sql):
        t0 = time.monotonic()
        try:
            r = self.c.query(sql)
        except Exception as e:  # noqa: BLE001
            m = " ".join(str(e).split())
            raise Failed("timeout" if "TIMEOUT_EXCEEDED" in m or "timed out" in m.lower() else
                         "oom" if "MEMORY_LIMIT" in m or "memory limit" in m.lower() else "error", m)
        s = time.monotonic() - t0
        x = r.summary or {}
        return s, r.result_rows, dict(engine_ms=int(x.get("elapsed_ns", 0)) // 10**6, scanned_bytes=x.get("read_bytes", ""), query_id=r.query_id)


class Aurora:
    """load only: the PostgreSQL text over schema ice_sf<N> (11-aurora-glue.sh); batch is run.py --target E."""
    def __init__(self, cfg, a):
        from run import PgTarget, classify
        self.classify = classify
        self.t = PgTarget(argparse.Namespace(target="E", sf=a.sf, schema="ice_sf%d" % a.sf, timeout=a.timeout), cfg)

    def sql(self, q):
        with open(os.path.join(WORK_DIR, "queries", q + ".sql")) as f:
            return strip_sql(f.read())

    def run(self, sql):
        t0 = time.monotonic()
        try:
            rows = self.t.execute(sql)
        except Exception as e:  # noqa: BLE001
            raise Failed(*self.classify(e))
        return time.monotonic() - t0, rows, {}


SEEN = set()


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("mode", choices=["batch", "load", "heavy", "mixed", "show", "usage"])
    p.add_argument("--target", required=True, choices=["AD", "A3", "CI", "CM", "E"])
    p.add_argument("--sf", type=int, required=True)
    p.add_argument("--runs", type=int, default=3)
    p.add_argument("--timeout", type=int, default=300)
    p.add_argument("--queries", default="all")
    p.add_argument("--conc", default="1,8,32")
    p.add_argument("--requests", default="50,160,320", help="requests per level of --conc")
    p.add_argument("--dash", type=int, default=16, help="mixed: dashboard users")
    p.add_argument("--analysts", type=int, default=4, help="mixed: users running HEAVY")
    p.add_argument("--seconds", type=int, default=180, help="mixed: length of each of the two phases")
    p.add_argument("--resume", action="store_true")
    a = p.parse_args()
    if a.target == "E" and a.mode not in ("load", "heavy", "mixed"):
        p.error("E: load only, batch is run.py --target E of the earlier lab")
    cfg = load_config() if a.mode != "show" else {k: "x" for k in ("AWS_REGION", "ATHENA_WORKGROUP", "ATHENA_WORKGROUP_DUCKDB", "GLUE_ICEBERG_DB")}
    make = lambda: (Aurora if a.target == "E" else Athena if a.target[0] == "A" else ClickHouse)(cfg, a)  # noqa: E731
    t = make()
    if a.mode == "show":
        for q in list_queries(a.queries.split(",")):
            print("-- %s\n%s;\n" % (q, t.sql(q)))
        return
    if a.mode == "usage":
        for m in ("batch", "load", "heavy", "mixed"):
            p = os.path.join(OUT_DIR, "%s-%s-sf%d.csv" % (m, a.target, a.sf))
            if not os.path.isfile(p):
                continue
            with open(p, newline="") as fh:
                rows = list(csv.DictReader(fh))
            todo = [r for r in rows if r["query_id"] and not r["dpu_ms"]]

            def fill(r):
                x = t.c.get_query_execution(QueryExecutionId=r["query_id"])["QueryExecution"]["Statistics"]
                r.update(dpu=x.get("DpuCount", ""), dpu_ms=x.get("DpuConsumedInMillis", ""))
            with cf.ThreadPoolExecutor(8) as ex:
                list(ex.map(fill, todo))
            with open(p + ".tmp", "w", newline="") as fh:
                w = csv.DictWriter(fh, FIELDS)
                w.writeheader()
                w.writerows(rows)
            os.replace(p + ".tmp", p)
            print("%s: %d asked, %d still without DPU" % (p, len(todo), sum(1 for r in todo if not r["dpu_ms"])))
        return
    os.makedirs(OUT_DIR, exist_ok=True)
    path = os.path.join(OUT_DIR, "%s-%s-sf%d.csv" % (a.mode, a.target, a.sf))
    done = {}
    if os.path.isfile(path) and a.resume:
        with open(path) as fh:
            done = {(r["query"], r["run"]): r["status"] for r in csv.DictReader(fh)}
    new = not os.path.isfile(path)
    f = open(path, "a", newline="")
    w = csv.DictWriter(f, FIELDS)
    if new:
        w.writeheader()
    lock = threading.Lock()

    def one(tgt, q, sql, run, conc):
        r = dict.fromkeys(FIELDS, "")
        r.update(ts=dt.datetime.now(dt.timezone.utc).isoformat(timespec="milliseconds"), target=a.target, sf=a.sf, mode=a.mode,
                 conc=conc, query=q, run=run)
        t0 = time.monotonic()
        try:
            s, rows, stats = tgt.run(sql)
            h, n, sums = summarize(rows)
            r.update(seconds="%.3f" % s, status="ok", rows=n, result_hash=h, col_sums=sums, **stats)
        except Exception as e:  # noqa: BLE001 - a failure is a result
            r.update(seconds="%.3f" % (time.monotonic() - t0), status=getattr(e, "status", "error"),
                     error=" ".join(str(e).split())[:400], **getattr(e, "stats", {}))
        with lock:
            w.writerow(r)
            f.flush()
        return r

    if a.mode == "batch":
        for q in list_queries(a.queries.split(",")):
            sql, st = t.sql(q), done.get((q, "0"))
            for run in range(a.runs):
                if (q, str(run)) in done:
                    continue
                if run and st != "ok":
                    break
                if run == 0:
                    t.cold()
                r = one(t, q, sql, run, 1)
                st = r["status"] if run == 0 else st
                print("%-10s run %d %-7s %8s s dpu=%s rows=%s %s" % (q, run, r["status"], r["seconds"], r["dpu"], r["rows"], r["error"][:100]), flush=True)
    elif a.mode == "mixed":
        # the same dashboard users twice: alone, then while the analysts run HEAVY in a loop; conc = the number of analysts
        qs = {k: [(q, t.sql(q)) for q in v] for k, v in (("dash", DASH), ("heavy", HEAVY))}
        for analysts in (0, a.analysts):
            end = time.monotonic() + a.seconds

            def user(kind, u):
                tgt, k, rs = make(), u, []
                while time.monotonic() < end:
                    q, sql = qs[kind][k % len(qs[kind])]
                    rs.append(one(tgt, q, sql, "%s%d-%d" % (kind, u, len(rs)), analysts))
                    k += 1
                return rs
            with cf.ThreadPoolExecutor(a.dash + a.analysts) as ex:
                fs = {k: [ex.submit(user, k, u) for u in range(n)] for k, n in (("heavy", analysts), ("dash", a.dash))}
                for k, v in fs.items():
                    rs = [r for x in v for r in x.result()]
                    ok = sorted(float(r["seconds"]) for r in rs if r["status"] == "ok")
                    if rs:
                        print("analysts %d %-5s: %d/%d ok, p50 %.2f p95 %.2f" % (analysts, k, len(ok), len(rs), ok[len(ok) // 2] if ok else -1,
                                                                             ok[int(len(ok) * .95)] if ok else -1), flush=True)
    else:
        for conc, req in zip(map(int, a.conc.split(",")), map(int, a.requests.split(","))):
            local = threading.local()
            jobs = list(itertools.islice(itertools.cycle([(q, t.sql(q)) for q in (DASH if a.mode == "load" else HEAVY)]), req))

            def job(i):
                if not hasattr(local, "t"):
                    local.t = make()
                return one(local.t, jobs[i][0], jobs[i][1], i, conc)
            t0 = time.monotonic()
            with cf.ThreadPoolExecutor(conc) as ex:
                rs = list(ex.map(job, range(req)))
            el = time.monotonic() - t0
            ok = sorted(float(r["seconds"]) for r in rs if r["status"] == "ok")
            print("conc %d: %d/%d ok, %.1f s, %.2f q/s, p50 %.2f p95 %.2f" % (
                conc, len(ok), req, el, len(ok) / el, ok[len(ok) // 2] if ok else -1, ok[int(len(ok) * .95)] if ok else -1), flush=True)
    f.close()


if __name__ == "__main__":
    main()
