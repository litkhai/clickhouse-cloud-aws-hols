-- One KST day from the MergeTree table into the Polaris-registered Iceberg table.
-- {day:Date} is the KST day. PII (resident number, phone) is removed in the SELECT,
-- so the Iceberg copy never holds it.
INSERT INTO polaris.`logs.daily_export`
SELECT
  ts,
  toDate(ts, 'Asia/Seoul') AS dt,
  service,
  level,
  replaceRegexpAll(replaceRegexpAll(message,
      'rrn=[0-9]{6}-[0-9]{7}', 'rrn=<removed>'),
      'phone=010-[0-9]{4}-[0-9]{4}', 'phone=<removed>') AS message
FROM src.app_log
WHERE ts >= toDateTime64({day:Date}, 3, 'Asia/Seoul')
  AND ts <  toDateTime64({day:Date} + 1, 3, 'Asia/Seoul')
SETTINGS allow_insert_into_iceberg = 1, write_full_path_in_iceberg_metadata = 1;
