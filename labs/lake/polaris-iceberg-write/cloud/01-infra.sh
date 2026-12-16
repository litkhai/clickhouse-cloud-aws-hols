#!/usr/bin/env bash
# Creates: S3 bucket, IAM storage role (Polaris vends credentials from it; the ClickHouse Cloud service role may
# assume it too), EC2 instance role + profile, security group (8181 from ClickHouse Cloud ap-northeast-2 egress IPs
# and ADMIN_CIDR), one t4g.medium running Apache Polaris 1.9.1 (in-memory persistence). State → cloud/.state.
set -euo pipefail
cd "$(dirname "$0")"; source .env; export AWS_REGION
ACCT=$(aws sts get-caller-identity --query Account --output text)
BUCKET=$LAB-$ACCT; STORAGE_ROLE=$LAB-storage; EC2_ROLE=$LAB-ec2
st(){ echo "$1=$2" >> .state; }; : > .state; st BUCKET "$BUCKET"; st ACCT "$ACCT"
[[ "$ADMIN_CIDR" == "0.0.0.0/0" || -z "$ADMIN_CIDR" ]] && { echo "ADMIN_CIDR must be a narrow CIDR"; exit 1; }

aws s3api create-bucket --bucket "$BUCKET" --create-bucket-configuration LocationConstraint=$AWS_REGION >/dev/null
aws s3api put-public-access-block --bucket "$BUCKET" --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

# EC2 role (Polaris' identity) — may only assume the storage role
aws iam create-role --role-name $EC2_ROLE --assume-role-policy-document \
  '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"ec2.amazonaws.com"},"Action":"sts:AssumeRole"}]}' >/dev/null
aws iam put-role-policy --role-name $EC2_ROLE --policy-name assume-storage --policy-document \
  "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Action\":\"sts:AssumeRole\",\"Resource\":\"arn:aws:iam::$ACCT:role/$STORAGE_ROLE\"}]}"
aws iam create-instance-profile --instance-profile-name $EC2_ROLE >/dev/null
aws iam add-role-to-instance-profile --instance-profile-name $EC2_ROLE --role-name $EC2_ROLE

# Storage role: trusted by the EC2 role (credential vending) and the ClickHouse Cloud service role (CREATE TABLE path)
aws iam create-role --role-name $STORAGE_ROLE --assume-role-policy-document "{\"Version\":\"2012-10-17\",\"Statement\":[
  {\"Effect\":\"Allow\",\"Principal\":{\"AWS\":\"arn:aws:iam::$ACCT:role/$EC2_ROLE\"},\"Action\":\"sts:AssumeRole\"},
  {\"Effect\":\"Allow\",\"Principal\":{\"AWS\":\"$CH_IAM_ROLE_ARN\"},\"Action\":\"sts:AssumeRole\"}]}" >/dev/null || {
  echo "trust on the EC2 role can fail until IAM propagates; retrying in 15 s"; sleep 15
  aws iam create-role --role-name $STORAGE_ROLE --assume-role-policy-document "{\"Version\":\"2012-10-17\",\"Statement\":[
  {\"Effect\":\"Allow\",\"Principal\":{\"AWS\":\"arn:aws:iam::$ACCT:role/$EC2_ROLE\"},\"Action\":\"sts:AssumeRole\"},
  {\"Effect\":\"Allow\",\"Principal\":{\"AWS\":\"$CH_IAM_ROLE_ARN\"},\"Action\":\"sts:AssumeRole\"}]}" >/dev/null; }
aws iam put-role-policy --role-name $STORAGE_ROLE --policy-name bucket --policy-document "{\"Version\":\"2012-10-17\",\"Statement\":[
  {\"Effect\":\"Allow\",\"Action\":[\"s3:GetObject\",\"s3:PutObject\",\"s3:DeleteObject\"],\"Resource\":\"arn:aws:s3:::$BUCKET/*\"},
  {\"Effect\":\"Allow\",\"Action\":[\"s3:ListBucket\",\"s3:GetBucketLocation\"],\"Resource\":\"arn:aws:s3:::$BUCKET\"}]}"
st STORAGE_ROLE_ARN "arn:aws:iam::$ACCT:role/$STORAGE_ROLE"

# Security group: Polaris 8181 from ClickHouse Cloud egress IPs (ap-northeast-2) and the admin CIDR
VPC=$(aws ec2 describe-vpcs --filters Name=is-default,Values=true --query 'Vpcs[0].VpcId' --output text)
SG=$(aws ec2 create-security-group --group-name $LAB --description "$LAB polaris 8181" --vpc-id "$VPC" --query GroupId --output text)
st SG "$SG"
for ip in $(curl -fsS https://api.clickhouse.cloud/static-ips.json | jq -r ".aws[] | select(.region==\"$AWS_REGION\") | .egress_ips[]"); do
  aws ec2 authorize-security-group-ingress --group-id "$SG" --protocol tcp --port 8181 --cidr "$ip/32" >/dev/null; done
aws ec2 authorize-security-group-ingress --group-id "$SG" --protocol tcp --port 8181 --cidr "$ADMIN_CIDR" >/dev/null

BOOT=$(openssl rand -hex 16); st POLARIS_ROOT_SECRET "$BOOT"
AMI=$(aws ssm get-parameter --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64 --query Parameter.Value --output text)
cat > .userdata <<UD
#!/bin/bash
dnf install -y docker && systemctl enable --now docker
docker run -d --name polaris --restart unless-stopped -p 8181:8181 -p 8182:8182 \
  -e AWS_REGION=$AWS_REGION -e POLARIS_BOOTSTRAP_CREDENTIALS=POLARIS,root,$BOOT \
  -e polaris.realm-context.realms=POLARIS -e quarkus.otel.sdk.disabled=true apache/polaris:1.9.1
UD
sleep 10  # instance profile propagation
IID=$(aws ec2 run-instances --image-id "$AMI" --instance-type t4g.medium --security-group-ids "$SG" \
  --iam-instance-profile Name=$EC2_ROLE --user-data file://.userdata \
  --metadata-options HttpTokens=required,HttpPutResponseHopLimit=2 \
  --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=$LAB}]" --query 'Instances[0].InstanceId' --output text)
rm -f .userdata; st INSTANCE "$IID"
aws ec2 wait instance-running --instance-ids "$IID"
IP=$(aws ec2 describe-instances --instance-ids "$IID" --query 'Reservations[0].Instances[0].PublicIpAddress' --output text)
st POLARIS_IP "$IP"; chmod 600 .state
echo "Polaris on http://$IP:8181 (starting; ~2 min). bucket s3://$BUCKET"
