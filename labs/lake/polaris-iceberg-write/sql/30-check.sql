-- Read back through the catalog: rows per KST day, time range in KST, PII left (must be 0).
SELECT dt,
       count() AS rows,
       toTimezone(min(ts), 'Asia/Seoul') AS first_kst,
       toTimezone(max(ts), 'Asia/Seoul') AS last_kst,
       countIf(match(message, 'rrn=[0-9]|phone=010-[0-9]')) AS pii_left
FROM polaris.`logs.daily_export`
GROUP BY dt ORDER BY dt
SETTINGS allow_database_iceberg = 1;
