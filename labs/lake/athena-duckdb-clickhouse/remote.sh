#!/bin/bash
# Run things on the generator with SSM (no inbound port).
#   ./remote.sh push                copy this lab and the earlier one (scripts + config.env) to /opt/lab, through the bucket
#   ./remote.sh run '<command>'     run in this lab's directory on the generator, wait, print the output
#   ./remote.sh bg <name> '<cmd>'   start it detached; log in out/<name>.log, exit code in out/<name>.rc
#   ./remote.sh pull                copy out/ back
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
[ ! -f .env ] || { set -a; . ./.env; set +a; }
cfg() { sed -n "s/^$1=//p" config.env; }
REGION=$(cfg AWS_REGION); BUCKET=$(cfg BUCKET); ID=$(cfg GENERATOR_ID)
export AWS_DEFAULT_REGION=$REGION
L=/opt/lab/labs/lake/athena-duckdb-clickhouse
ENVS="export HOME=/root AWS_DEFAULT_REGION=$REGION CONFIG_ENV=$L/config.env LAB_OUT=$L/out LAB_WORK=$L/work OLD=/opt/lab/labs/postgres/aurora-analytics-pg-clickhouse"
ssm() {
  local cid st
  cid=$(aws ssm send-command --instance-ids "$ID" --document-name AWS-RunShellScript --query Command.CommandId --output text \
    --parameters "$(jq -n --arg c "$1" '{commands:[$c],executionTimeout:["3600"]}')")
  while :; do
    sleep 2
    st=$(aws ssm get-command-invocation --command-id "$cid" --instance-id "$ID" --query Status --output text 2>/dev/null || echo Pending)
    case "$st" in Pending|InProgress|Delayed) ;; *) break ;; esac
  done
  aws ssm get-command-invocation --command-id "$cid" --instance-id "$ID" --query '[StandardOutputContent,StandardErrorContent]' --output text
  [ "$st" = Success ]
}
case "${1:-}" in
  push)
    T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
    COPYFILE_DISABLE=1 tar --no-xattrs -czf "$T/lab.tgz" -C ../../.. --exclude .terraform --exclude 'terraform.*' --exclude out --exclude work --exclude .env --exclude service.env \
      labs/lake/athena-duckdb-clickhouse labs/postgres/aurora-analytics-pg-clickhouse
    aws s3 cp --only-show-errors "$T/lab.tgz" "s3://$BUCKET/setup/lab.tgz"
    ssm "mkdir -p /opt/lab $L/out && cd /opt/lab && aws s3 cp --only-show-errors s3://$BUCKET/setup/lab.tgz - | tar xz && chmod 600 $L/config.env"
    aws s3 rm --only-show-errors "s3://$BUCKET/setup/lab.tgz" ;;
  run) ssm "$ENVS; cd $L; $2" ;;
  bg) ssm "$ENVS; cd $L; mkdir -p out; rm -f out/$2.rc; nohup setsid bash -c $(printf %q "$3; echo \$? > $L/out/$2.rc") > out/$2.log 2>&1 < /dev/null & echo started" ;;
  pull)
    ssm "$ENVS; cd $L; aws s3 sync --only-show-errors out s3://$BUCKET/setup/out"
    aws s3 sync --only-show-errors "s3://$BUCKET/setup/out" out ;;
  *) sed -n '2,6p' "$0"; exit 2 ;;
esac
