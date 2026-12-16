#!/usr/bin/env bash
# Polaris on EC2: catalog `lake` on s3://<bucket> with credential vending from the storage role,
# principal `clickhouse` (CATALOG_MANAGE_CONTENT through ch_writer → lake_writer), namespace `logs`.
set -euo pipefail
cd "$(dirname "$0")"; source .env; source .state
P=http://$POLARIS_IP:8181
until curl -fsS -o /dev/null --max-time 5 "$P/api/catalog/v1/oauth/tokens" --user "root:$POLARIS_ROOT_SECRET" \
      -H 'Polaris-Realm: POLARIS' -d grant_type=client_credentials -d scope=PRINCIPAL_ROLE:ALL; do echo "waiting for Polaris"; sleep 10; done
H=(-H 'Polaris-Realm: POLARIS' -H 'Content-Type: application/json')
TOKEN=$(curl -fsS "$P/api/catalog/v1/oauth/tokens" --user "root:$POLARIS_ROOT_SECRET" -H 'Polaris-Realm: POLARIS' \
  -d grant_type=client_credentials -d scope=PRINCIPAL_ROLE:ALL | jq -r .access_token)
A=(-H "Authorization: Bearer $TOKEN")
curl -fsS "${A[@]}" "${H[@]}" "$P/api/management/v1/catalogs" -d "{
  \"catalog\": {\"name\": \"lake\", \"type\": \"INTERNAL\", \"readOnly\": false,
    \"properties\": {\"default-base-location\": \"s3://$BUCKET\"},
    \"storageConfigInfo\": {\"storageType\": \"S3\", \"allowedLocations\": [\"s3://$BUCKET\"],
      \"roleArn\": \"$STORAGE_ROLE_ARN\", \"region\": \"$AWS_REGION\"}}}" | jq -c '{name, storage: .storageConfigInfo | {storageType, roleArn, region}}'
curl -fsS "${A[@]}" "${H[@]}" "$P/api/management/v1/principals" -d '{"principal": {"name": "clickhouse"}}' > .polaris-client
chmod 600 .polaris-client
curl -fsS "${A[@]}" "${H[@]}" "$P/api/management/v1/principal-roles" -d '{"principalRole": {"name": "ch_writer"}}' >/dev/null
curl -fsS "${A[@]}" "${H[@]}" -X PUT "$P/api/management/v1/principals/clickhouse/principal-roles" -d '{"principalRole": {"name": "ch_writer"}}'
curl -fsS "${A[@]}" "${H[@]}" "$P/api/management/v1/catalogs/lake/catalog-roles" -d '{"catalogRole": {"name": "lake_writer"}}' >/dev/null
curl -fsS "${A[@]}" "${H[@]}" -X PUT "$P/api/management/v1/catalogs/lake/catalog-roles/lake_writer/grants" -d '{"type": "catalog", "privilege": "CATALOG_MANAGE_CONTENT"}'
curl -fsS "${A[@]}" "${H[@]}" -X PUT "$P/api/management/v1/principal-roles/ch_writer/catalog-roles/lake" -d '{"catalogRole": {"name": "lake_writer"}}'
CID=$(jq -r .credentials.clientId .polaris-client); CS=$(jq -r .credentials.clientSecret .polaris-client)
T=$(curl -fsS "$P/api/catalog/v1/oauth/tokens" --user "$CID:$CS" -H 'Polaris-Realm: POLARIS' -d grant_type=client_credentials -d scope=PRINCIPAL_ROLE:ALL | jq -r .access_token)
curl -fsS -H "Authorization: Bearer $T" -H 'Content-Type: application/json' "$P/api/catalog/v1/lake/namespaces" -d '{"namespace":["logs"]}'; echo
echo "principal clickhouse ready (client id $CID)"
