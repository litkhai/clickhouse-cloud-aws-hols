#!/usr/bin/env bash
# Deletes everything 01-infra.sh created (reads cloud/.state). Drop the ClickHouse database first (03-run.sh cleanup).
set -uo pipefail
cd "$(dirname "$0")"; source .env; export AWS_REGION; source .state
aws ec2 terminate-instances --instance-ids "$INSTANCE" >/dev/null && aws ec2 wait instance-terminated --instance-ids "$INSTANCE"
aws ec2 delete-security-group --group-id "$SG"
aws s3 rm "s3://$BUCKET" --recursive --quiet; aws s3api delete-bucket --bucket "$BUCKET"
aws iam delete-role-policy --role-name "$LAB-storage" --policy-name bucket; aws iam delete-role --role-name "$LAB-storage"
aws iam remove-role-from-instance-profile --instance-profile-name "$LAB-ec2" --role-name "$LAB-ec2"
aws iam delete-instance-profile --instance-profile-name "$LAB-ec2"
aws iam delete-role-policy --role-name "$LAB-ec2" --policy-name assume-storage; aws iam delete-role --role-name "$LAB-ec2"
echo "leftovers check:"; aws ec2 describe-instances --filters Name=tag:Name,Values=$LAB Name=instance-state-name,Values=running,pending --query 'Reservations[].Instances[].InstanceId' --output text
aws s3api head-bucket --bucket "$BUCKET" 2>&1 | head -1; aws iam get-role --role-name "$LAB-storage" 2>&1 | head -1
