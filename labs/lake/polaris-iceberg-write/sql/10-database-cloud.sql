-- ClickHouse Cloud (AWS): DataLakeCatalog database over the Polaris REST catalog.
-- {credential} = '<client id>:<client secret>' of the Polaris principal. Storage access uses the
-- credentials Polaris vends (vended_credentials = 1 is the default). storage_endpoint + force_add_bucket
-- point reads at the bucket's region: without them the read of s3://<bucket>/... was signed for us-east-1
-- (AuthorizationHeaderMalformed ... expecting 'ap-northeast-2'), see results/cloud-run.txt.
SET allow_database_iceberg = 1;
CREATE DATABASE polaris
ENGINE = DataLakeCatalog({polaris_uri:String})
SETTINGS catalog_type = 'rest',
         catalog_credential = {credential:String},
         warehouse = 'lake',
         auth_scope = 'PRINCIPAL_ROLE:ALL',
         oauth_server_uri = {oauth_uri:String},
         storage_endpoint = {storage_endpoint:String},
         force_add_bucket = 1;
