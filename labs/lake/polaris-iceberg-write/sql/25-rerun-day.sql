-- Re-running one KST day (Airflow retry). Without a cleanup the second INSERT appends the same rows
-- again. ClickHouse 26.8 refuses ALTER TABLE ... DROP PARTITION on this table
-- ("Table engine IcebergS3 doesn't support partitioning"), so the day is removed with a row-level
-- DELETE (Iceberg v2 position delete files) before 20-daily-export.sql runs again.
ALTER TABLE polaris.`logs.daily_export` DELETE WHERE dt = {day:Date}
SETTINGS allow_database_iceberg = 1, allow_insert_into_iceberg = 1;
