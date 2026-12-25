#!/bin/bash
# Delete everything: the ClickHouse Cloud service, then terraform destroy (asks for confirmation; bucket data included).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
[ ! -f .env ] || { set -a; . ./.env; set +a; }
[ ! -f service.env ] || ./01-clickhouse-service.sh delete
terraform -chdir=terraform destroy -var chc_iam_role_arn=arn:aws:iam::000000000000:role/none "$@"
rm -f config.env
