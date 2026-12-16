"""Read the table from the Polaris side with PyIceberg: snapshots, partition spec, data files per partition."""
import json, os, sys
from pyiceberg.catalog import load_catalog

cat = load_catalog("polaris", **{
    "type": "rest",
    "uri": os.environ["POLARIS_URI"],
    "credential": os.environ["POLARIS_CREDENTIAL"],
    "scope": "PRINCIPAL_ROLE:ALL",
    "warehouse": "lake",
    "header.X-Iceberg-Access-Delegation": "vended-credentials",
})
t = cat.load_table("logs.daily_export")
print("format-version:", t.metadata.format_version)
print("partition spec:", t.spec())
print("snapshots:")
for s in t.snapshots():
    print(" ", s.snapshot_id, s.timestamp_ms, s.summary.operation if s.summary else None,
          {k: v for k, v in (s.summary.additional_properties if s.summary else {}).items()
           if k in ("added-data-files", "added-records", "total-records", "changed-partition-count")})
print("data files:")
for task in t.scan().plan_files():
    f = task.file
    print(" ", f.partition, f.record_count, f.file_path)
arrow = t.scan(selected_fields=("dt", "message")).to_arrow()
print("rows via pyiceberg:", arrow.num_rows)
print("sample message:", arrow.column("message")[0].as_py())
