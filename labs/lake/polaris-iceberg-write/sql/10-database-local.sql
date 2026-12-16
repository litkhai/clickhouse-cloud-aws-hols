-- Local run: DataLakeCatalog database over the Polaris REST catalog, S3 = RustFS.
-- Storage access uses static keys (vended_credentials = 0) and an explicit storage_endpoint:
-- with Polaris-vended credentials, ClickHouse 26.8 got HTTP 404 reading the metadata file from RustFS
-- although the same vended credentials read it with the AWS CLI (results/local-run.txt).
SET allow_database_iceberg = 1;
CREATE DATABASE polaris
ENGINE = DataLakeCatalog({polaris_uri:String})
SETTINGS catalog_type = 'rest',
         catalog_credential = {credential:String},
         warehouse = 'lake',
         auth_scope = 'PRINCIPAL_ROLE:ALL',
         oauth_server_uri = {oauth_uri:String},
         storage_endpoint = {storage_endpoint:String},
         vended_credentials = 0,
         aws_access_key_id = {s3_key:String},
         aws_secret_access_key = {s3_secret:String};
