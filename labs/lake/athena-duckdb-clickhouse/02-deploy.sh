#!/bin/bash
# terraform apply (asks for confirmation; extra arguments go to terraform), then config.env for the scripts here and
# for the ones of ../../postgres/aurora-analytics-pg-clickhouse (CONFIG_ENV).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
[ ! -f .env ] || { set -a; . ./.env; set +a; }
. ./service.env
terraform -chdir=terraform init -input=false >/dev/null
terraform -chdir=terraform apply -var "chc_iam_role_arn=$CHC_IAM_ROLE_ARN" "$@"
umask 077
{
  terraform -chdir=terraform output -json | jq -r 'to_entries[] | "\(.key)=\(.value.value)"'
  printf 'S3_PREFIX=tpcds\nAURORA_PORT=5432\nAURORA_USER=postgres\nAURORA_DB=postgres\n'
  grep '^CH_' service.env | tr -d "'"
} > config.env
echo "config.env written"
IP=$(sed -n 's/^GENERATOR_PUBLIC_IP=//p' config.env)
[ -z "$IP" ] || ./01-clickhouse-service.sh allow "$IP" "$(curl -fsS https://checkip.amazonaws.com)"
