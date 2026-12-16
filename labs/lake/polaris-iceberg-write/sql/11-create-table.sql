-- Create the Iceberg table in Polaris from ClickHouse, partitioned by the KST date column dt
-- (Iceberg partition spec: identity(dt)). {location} is the table location under the catalog's
-- base location; the storage credentials in IcebergS3(...) are used to write the first metadata file.
SET allow_database_iceberg = 1, write_full_path_in_iceberg_metadata = 1;
CREATE TABLE polaris.`logs.daily_export`
(
  ts      DateTime64(6),
  dt      Date,
  service String,
  level   String,
  message String
)
ENGINE = IcebergS3({location:String}, {s3_key:String}, {s3_secret:String})
PARTITION BY dt;
