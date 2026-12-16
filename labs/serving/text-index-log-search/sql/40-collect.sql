SELECT
  query_id,
  formatDateTime(event_time, '%Y-%m-%dT%H:%i:%SZ', 'UTC') AS event_time_utc,
  hostName() AS replica,
  read_rows,
  read_bytes,
  formatReadableSize(read_bytes) AS read_size,
  query_duration_ms,
  ProfileEvents['SelectedParts'] AS sel_parts,
  ProfileEvents['SelectedMarks'] AS sel_marks,
  ProfileEvents['SelectedMarksTotal'] AS sel_marks_total,
  result_rows
FROM clusterAllReplicas(default, system.query_log)
WHERE type = 'QueryFinish' AND query_id LIKE concat('ti\\_%\\_', {tag:String}) AND event_date = today()
ORDER BY event_time
FORMAT TSVWithNames
