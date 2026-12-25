terraform {
  required_version = ">= 1.4"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      purpose = "athena-duckdb-clickhouse-lab"
      owner   = var.owner
      ttl     = var.ttl
    }
  }
}

data "aws_availability_zones" "available" {
  state = "available"
}

data "aws_caller_identity" "current" {
  count = var.enable_glue ? 1 : 0
}

# AL2023 arm64 AMI from the public SSM parameter (latest at apply time)
data "aws_ssm_parameter" "al2023_arm64" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

locals {
  name = "athena-duckdb-lab"

  engine_major   = split(".", var.aurora_engine_version)[0]
  is_serverless  = var.aurora_instance_class == "db.serverless"
  cluster_params = merge({ "aurora_analytics.enabled" = "true" }, var.extra_cluster_parameters)

  # ---- Glue catalog + Iceberg variant (enable_glue). Names come from the lab prefix: lowercase, "_" only.
  glue_db_base     = replace(lower(local.name), "/[^a-z0-9_]/", "_")
  glue_parquet_db  = "${local.glue_db_base}_parquet"
  glue_iceberg_db  = "${local.glue_db_base}_iceberg"
  account_id       = try(data.aws_caller_identity.current[0].account_id, "")
  glue_arn_prefix  = "arn:aws:glue:${var.aws_region}:${local.account_id}"
  glue_catalog_arn = "${local.glue_arn_prefix}:catalog"
  # A Glue permission is checked on the catalog, the database and the table (Athena user guide,
  # "Configure access to databases and tables in the AWS Glue Data Catalog", read 2026-10-09).
  glue_resources = tolist(concat(
    [local.glue_catalog_arn],
    [for d in [local.glue_parquet_db, local.glue_iceberg_db] : "${local.glue_arn_prefix}:database/${d}"],
    [for d in [local.glue_parquet_db, local.glue_iceberg_db] : "${local.glue_arn_prefix}:table/${d}/*"],
  ))
  # Read side, for the Aurora role and the ClickHouse Cloud role (Aurora docs "Working with foreign tables":
  # glue:GetTable + glue:GetTables; GetDatabase / GetDatabases added by the lab's spec)
  glue_read_statements = var.enable_glue ? [
    {
      Sid      = "GlueRead"
      Effect   = "Allow"
      Action   = ["glue:GetTable", "glue:GetTables", "glue:GetDatabase", "glue:GetDatabases"]
      Resource = local.glue_resources
    }
  ] : []

}

# ---------------------------------------------------------------- Network

resource "aws_vpc" "this" {
  cidr_block           = "10.42.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = local.name }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = { Name = local.name }
}

# One public subnet (first AZ) for both EC2s
resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.this.id
  cidr_block              = "10.42.0.0/24"
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true

  tags = { Name = "${local.name}-public" }
}

# Three private subnets (three AZs) for the DB subnet group: db.r8gd.2xlarge had capacity in ap-northeast-1d only (2026-12-25)
resource "aws_subnet" "private" {
  count = 3

  vpc_id            = aws_vpc.this.id
  cidr_block        = "10.42.${10 + count.index}.0/24"
  availability_zone = data.aws_availability_zones.available.names[count.index]

  tags = { Name = "${local.name}-private-${count.index}" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }

  tags = { Name = "${local.name}-public" }
}

# No NAT gateway: the private subnets reach S3 through the gateway endpoint only
resource "aws_route_table" "private" {
  vpc_id = aws_vpc.this.id

  tags = { Name = "${local.name}-private" }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "private" {
  count = 3

  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private.id
}

# aurora_analytics reads S3 from the DB instance in a private subnet: it needs a gateway endpoint
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.public.id, aws_route_table.private.id]

  tags = { Name = "${local.name}-s3" }
}

# ---------------------------------------------------------------- Security groups

# Generator / client EC2
resource "aws_security_group" "ec2" {
  name_prefix = "${local.name}-ec2-"
  description = "Generator EC2: no inbound, reached with SSM"
  vpc_id      = aws_vpc.this.id

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_egress_rule" "ec2_all" {
  security_group_id = aws_security_group.ec2.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# Aurora
resource "aws_security_group" "aurora" {
  name_prefix = "${local.name}-aurora-"
  description = "Aurora: 5432 from the generator only"
  vpc_id      = aws_vpc.this.id

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "aurora_pg" {
  security_group_id            = aws_security_group.aurora.id
  description                  = "PostgreSQL from the generator"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.ec2.id
}

# aurora_analytics reads S3 from the instance (via the gateway endpoint), so it needs egress
resource "aws_vpc_security_group_egress_rule" "aurora_all" {
  security_group_id = aws_security_group.aurora.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# ---------------------------------------------------------------- S3

resource "aws_s3_bucket" "data" {
  bucket_prefix = "athena-duckdb-lab-"
  force_destroy = true # destroy.sh makes the user type the bucket name first
}

resource "aws_s3_bucket_server_side_encryption_configuration" "data" {
  bucket = aws_s3_bucket.data.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "data" {
  bucket = aws_s3_bucket.data.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# ---------------------------------------------------------------- IAM

# Aurora reads Parquet with aurora_analytics (feature name AuroraAnalytics, trust rds.amazonaws.com,
# minimum s3:GetObject + s3:ListBucket for a directory location; AWS docs read 2026-10-09)
resource "aws_iam_role" "aurora_s3" {
  name_prefix = "${local.name}-aurora-"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "rds.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "aurora_s3" {
  name = "read-bucket"
  role = aws_iam_role.aurora_s3.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Effect   = "Allow"
          Action   = ["s3:GetObject"]
          Resource = "${aws_s3_bucket.data.arn}/*"
        },
        {
          Effect   = "Allow"
          Action   = ["s3:ListBucket"]
          Resource = aws_s3_bucket.data.arn
        }
      ],
      local.glue_read_statements
    )
  })
}

resource "aws_rds_cluster_role_association" "aurora_analytics" {
  count = var.create_aurora ? 1 : 0

  db_cluster_identifier = aws_rds_cluster.this[0].id
  feature_name          = "AuroraAnalytics"
  role_arn              = aws_iam_role.aurora_s3.arn

  depends_on = [aws_iam_role_policy.aurora_s3]
}

# Role ClickHouse Cloud assumes to read the same bucket (optional: needs the service's role ARN)
resource "aws_iam_role" "chc_s3" {
  count = var.chc_iam_role_arn != "" ? 1 : 0

  name_prefix = "${local.name}-chc-"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { AWS = var.chc_iam_role_arn }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "chc_s3" {
  count = var.chc_iam_role_arn != "" ? 1 : 0

  name = "read-bucket"
  role = aws_iam_role.chc_s3[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Effect   = "Allow"
          Action   = ["s3:GetObject"]
          Resource = "${aws_s3_bucket.data.arn}/*"
        },
        {
          Effect   = "Allow"
          Action   = ["s3:ListBucket"]
          Resource = aws_s3_bucket.data.arn
        }
      ],
      local.glue_read_statements
    )
  })
}

# Instance profile shared by both EC2s
resource "aws_iam_role" "ec2" {
  name_prefix = "${local.name}-ec2-"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "ec2" {
  name = "lab"
  role = aws_iam_role.ec2.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Sid      = "BucketObjects"
          Effect   = "Allow"
          Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:AbortMultipartUpload"]
          Resource = "${aws_s3_bucket.data.arn}/*"
        },
        {
          Sid      = "BucketList"
          Effect   = "Allow"
          Action   = ["s3:ListBucket", "s3:ListBucketMultipartUploads"]
          Resource = aws_s3_bucket.data.arn
        },
        {
          Sid      = "Metrics"
          Effect   = "Allow"
          Action   = ["cloudwatch:GetMetricData", "cloudwatch:ListMetrics"]
          Resource = "*"
        },
        {
          Sid      = "RdsDescribe"
          Effect   = "Allow"
          Action   = ["rds:Describe*"]
          Resource = "*"
        },
        {
          Sid      = "Pricing"
          Effect   = "Allow"
          Action   = ["pricing:GetProducts"]
          Resource = "*"
        }
      ],
      var.create_aurora ? [
        {
          Sid      = "RebootInstance"
          Effect   = "Allow"
          Action   = ["rds:RebootDBInstance"]
          Resource = aws_rds_cluster_instance.this[0].arn
        },
        {
          Sid      = "AuroraMasterSecret"
          Effect   = "Allow"
          Action   = ["secretsmanager:GetSecretValue"]
          Resource = aws_rds_cluster.this[0].master_user_secret[0].secret_arn
        }
      ] : [],
      var.enable_glue ? [
        {
          Sid    = "AthenaWorkgroup"
          Effect = "Allow"
          Action = [
            "athena:StartQueryExecution", "athena:GetQueryExecution", "athena:GetQueryResults",
            "athena:StopQueryExecution", "athena:GetWorkGroup", "athena:GetQueryResultStream"
          ]
          Resource = ["arn:aws:athena:${var.aws_region}:${local.account_id}:workgroup/${local.name}*"]
        },
        {
          # CREATE EXTERNAL TABLE / CTAS / DROP through Athena, and the reads of the 30-iceberg.sh checks.
          # GetTables, GetPartitions, GetDatabases: Athena user guide, "Configure access to databases and tables
          # in the AWS Glue Data Catalog", read 2026-10-09 (permissions on catalog, database and table).
          Sid    = "GlueDdl"
          Effect = "Allow"
          Action = [
            "glue:CreateTable", "glue:UpdateTable", "glue:DeleteTable", "glue:GetTable", "glue:GetTables",
            "glue:GetPartitions", "glue:GetDatabase", "glue:GetDatabases", "glue:GetCatalog"
          ]
          Resource = local.glue_resources
        },
        {
          # Athena checks the results bucket before it writes. Not confirmed in the docs read on 2026-10-09:
          # remove it if an Athena run shows it is not needed.
          Sid      = "AthenaResultsBucketLocation"
          Effect   = "Allow"
          Action   = ["s3:GetBucketLocation"]
          Resource = [aws_s3_bucket.data.arn]
        }
      ] : []
    )
  })
}

resource "aws_iam_role_policy_attachment" "ec2_ssm" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ec2" {
  name_prefix = "${local.name}-ec2-"
  role        = aws_iam_role.ec2.name
}

# ---------------------------------------------------------------- Glue catalog + Athena (enable_glue)
# The Iceberg variant of the lab (README "Glue catalog and Iceberg (optional)"). Everything here is new:
# turning enable_glue on adds these resources and edits only the IAM policy documents in place.

resource "aws_glue_catalog_database" "parquet" {
  count = var.enable_glue ? 1 : 0

  name        = local.glue_parquet_db
  description = "athena-duckdb lab: external tables over the generated Parquet (staging for the Iceberg CTAS)"
}

resource "aws_glue_catalog_database" "iceberg" {
  count = var.enable_glue ? 1 : 0

  name        = local.glue_iceberg_db
  description = "athena-duckdb lab: Iceberg tables (created by 30-iceberg.sh through Athena)"
}

# Aurora reads the catalog from the private subnets: Glue interface endpoint with private DNS
# (AWS docs "Working with foreign tables", read 2026-10-09).
resource "aws_security_group" "glue_endpoint" {
  count = var.enable_glue ? 1 : 0

  name_prefix = "${local.name}-glue-ep-"
  description = "Glue interface endpoint: 443 from the VPC"
  vpc_id      = aws_vpc.this.id

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "glue_endpoint_https" {
  count = var.enable_glue ? 1 : 0

  security_group_id = aws_security_group.glue_endpoint[0].id
  description       = "HTTPS from the VPC"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = aws_vpc.this.cidr_block
}

resource "aws_vpc_endpoint" "glue" {
  count = var.enable_glue ? 1 : 0

  vpc_id              = aws_vpc.this.id
  service_name        = "com.amazonaws.${var.aws_region}.glue"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = slice(aws_subnet.private[*].id, 0, 2)
  security_group_ids  = [aws_security_group.glue_endpoint[0].id]
  private_dns_enabled = true

  tags = { Name = "${local.name}-glue" }
}

resource "aws_athena_workgroup" "this" {
  count = var.enable_glue ? 1 : 0

  name          = local.name
  description   = "CTAS of the Iceberg tables, and the engine version 3 target"
  force_destroy = true

  configuration {
    enforce_workgroup_configuration    = true
    publish_cloudwatch_metrics_enabled = false

    engine_version {
      selected_engine_version = "Athena engine version 3"
    }

    result_configuration {
      output_location = "s3://${aws_s3_bucket.data.bucket}/athena/"

      encryption_configuration {
        encryption_option = "SSE_S3"
      }
    }
  }
}

resource "aws_athena_workgroup" "duckdb" {
  count = var.enable_glue ? 1 : 0

  name          = "${local.name}-duckdb"
  description   = "DuckDB engine (preview) target"
  force_destroy = true

  configuration {
    enforce_workgroup_configuration    = true
    publish_cloudwatch_metrics_enabled = false

    engine_version {
      selected_engine_version = "DuckDB"
    }

    result_configuration {
      output_location = "s3://${aws_s3_bucket.data.bucket}/athena/"

      encryption_configuration {
        encryption_option = "SSE_S3"
      }
    }
  }
}

# ---------------------------------------------------------------- Aurora

resource "aws_db_subnet_group" "this" {
  name_prefix = "${local.name}-"
  description = "Private subnets for the athena-duckdb lab"
  subnet_ids  = aws_subnet.private[*].id
}

resource "aws_rds_cluster_parameter_group" "this" {
  name_prefix = "${local.name}-"
  family      = "aurora-postgresql${local.engine_major}"
  description = "athena-duckdb lab: aurora_analytics.enabled plus extra_cluster_parameters"

  dynamic "parameter" {
    for_each = local.cluster_params

    content {
      name         = parameter.key
      value        = parameter.value
      apply_method = parameter.key == "aurora_analytics.enabled" ? "immediate" : "pending-reboot"
    }
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_rds_cluster" "this" {
  count = var.create_aurora ? 1 : 0

  cluster_identifier = local.name
  engine             = "aurora-postgresql"
  engine_version     = var.aurora_engine_version

  master_username             = "postgres"
  manage_master_user_password = true
  database_name               = "postgres"

  storage_type      = var.aurora_storage_type == "" ? null : var.aurora_storage_type
  storage_encrypted = true

  db_subnet_group_name            = aws_db_subnet_group.this.name
  db_cluster_parameter_group_name = aws_rds_cluster_parameter_group.this.name
  vpc_security_group_ids          = [aws_security_group.aurora.id]

  backup_retention_period = 1
  skip_final_snapshot     = true
  deletion_protection     = false
  apply_immediately       = true

  dynamic "serverlessv2_scaling_configuration" {
    for_each = local.is_serverless ? [1] : []

    content {
      min_capacity = var.serverless_min_acu
      max_capacity = var.serverless_max_acu
    }
  }

}

resource "aws_rds_cluster_instance" "this" {
  count = var.create_aurora ? 1 : 0

  identifier         = "${local.name}-1"
  cluster_identifier = aws_rds_cluster.this[0].id
  engine             = aws_rds_cluster.this[0].engine
  engine_version     = aws_rds_cluster.this[0].engine_version
  instance_class     = var.aurora_instance_class

  db_subnet_group_name = aws_db_subnet_group.this.name

  publicly_accessible          = false
  performance_insights_enabled = false
  monitoring_interval          = 0
  apply_immediately            = true
}

# ---------------------------------------------------------------- Generator EC2

resource "aws_instance" "generator" {
  count = var.create_generator ? 1 : 0

  ami                         = data.aws_ssm_parameter.al2023_arm64.value
  instance_type               = var.generator_instance_type
  subnet_id                   = aws_subnet.public.id
  vpc_security_group_ids      = [aws_security_group.ec2.id]
  iam_instance_profile        = aws_iam_instance_profile.ec2.name
  associate_public_ip_address = true

  root_block_device {
    volume_type = "gp3"
    volume_size = var.generator_disk_gb
  }

  metadata_options {
    http_tokens = "required"
  }

  # The script reads PG_MAJOR from the environment; the first line is the shebang cloud-init needs.
  user_data = join("\n", [
    "#!/bin/bash",
    "export PG_MAJOR=${local.engine_major}",
    file("${path.module}/../../../postgres/aurora-analytics-pg-clickhouse/user-data/generator.sh"),
  ])
  # A user-data or AMI change must not replace the generator in the middle of a run: it holds R's
  # DuckDB database and the run's out/ (lost once on 2026-10-09, when a user-data edit replaced it).
  user_data_replace_on_change = false
  lifecycle {
    ignore_changes = [user_data, ami]
  }

  tags = { Name = "${local.name}-generator" }
}

# ---------------------------------------------------------------- PG front EC2 (pg_clickhouse)

