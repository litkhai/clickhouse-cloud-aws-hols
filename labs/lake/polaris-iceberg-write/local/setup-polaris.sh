#!/usr/bin/env bash
# Creates the Polaris catalog `lake` on s3://lake (RustFS, STS on = vended credentials),
# a principal `clickhouse` with catalog_admin-level content rights, and writes its client
# id/secret to local/.polaris-client (gitignored).
set -euo pipefail
cd "$(dirname "$0")"
P=http://localhost:8181
H=(-H 'Polaris-Realm: POLARIS' -H 'Content-Type: application/json')
TOKEN=$(curl -fsS "$P/api/catalog/v1/oauth/tokens" --user root:s3cr3t -H 'Polaris-Realm: POLARIS' \
  -d grant_type=client_credentials -d scope=PRINCIPAL_ROLE:ALL | jq -r .access_token)
A=(-H "Authorization: Bearer $TOKEN")

curl -fsS "${A[@]}" "${H[@]}" "$P/api/management/v1/catalogs" -d '{
  "catalog": {"name": "lake", "type": "INTERNAL", "readOnly": false,
    "properties": {"default-base-location": "s3://lake"},
    "storageConfigInfo": {"storageType": "S3", "allowedLocations": ["s3://lake"],
      "endpoint": "http://rustfs:9000", "endpointInternal": "http://rustfs:9000",
      "pathStyleAccess": true, "region": "us-west-2"}}}' && echo "catalog lake created"

# principal + roles
curl -fsS "${A[@]}" "${H[@]}" "$P/api/management/v1/principals" -d '{"principal": {"name": "clickhouse"}}' > .polaris-client
curl -fsS "${A[@]}" "${H[@]}" "$P/api/management/v1/principal-roles" -d '{"principalRole": {"name": "ch_writer"}}'
curl -fsS "${A[@]}" "${H[@]}" -X PUT "$P/api/management/v1/principals/clickhouse/principal-roles" -d '{"principalRole": {"name": "ch_writer"}}'
curl -fsS "${A[@]}" "${H[@]}" "$P/api/management/v1/catalogs/lake/catalog-roles" -d '{"catalogRole": {"name": "lake_writer"}}'
curl -fsS "${A[@]}" "${H[@]}" -X PUT "$P/api/management/v1/catalogs/lake/catalog-roles/lake_writer/grants" -d '{"type": "catalog", "privilege": "CATALOG_MANAGE_CONTENT"}'
curl -fsS "${A[@]}" "${H[@]}" -X PUT "$P/api/management/v1/principal-roles/ch_writer/catalog-roles/lake" -d '{"catalogRole": {"name": "lake_writer"}}'
chmod 600 .polaris-client
echo "principal clickhouse: client id $(jq -r .credentials.clientId .polaris-client)"
