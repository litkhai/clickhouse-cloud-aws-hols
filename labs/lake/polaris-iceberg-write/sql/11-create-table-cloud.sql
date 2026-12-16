-- ClickHouse Cloud: create the Iceberg table in Polaris. The first metadata file is written with the
-- lab's storage role, assumed by the ClickHouse Cloud service role (extra_credentials(role_arn = ...)).
SET allow_database_iceberg = 1, write_full_path_in_iceberg_metadata = 1;
CREATE TABLE polaris.`logs.daily_export`
(
  ts      DateTime64(6),
  dt      Date,
  service String,
  level   String,
  message String
)
ENGINE = IcebergS3({location:String}, extra_credentials(role_arn = {role_arn:String}))
PARTITION BY dt;
