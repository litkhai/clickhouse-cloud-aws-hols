variable "aws_region" {
  description = "Region of every resource. Athena's DuckDB engine (preview) is in us-east-1, us-east-2, us-west-2, eu-west-1 and ap-northeast-1 (AWS docs, read 2026-12-25)"
  type        = string
  default     = "ap-northeast-1"
}

variable "owner" {
  description = "owner tag on every resource"
  type        = string
}

variable "ttl" {
  description = "ttl tag on every resource: the date this lab should be gone"
  type        = string
}

variable "create_aurora" {
  description = "Create the Aurora target"
  type        = bool
  default     = true
}

variable "aurora_engine_version" {
  description = "aurora_analytics needs 17.11+ or 18.6+"
  type        = string
  default     = "18.6"
}

variable "aurora_instance_class" {
  description = "Provisioned class of the Aurora target"
  type        = string
  default     = "db.r8gd.2xlarge"
}

variable "aurora_storage_type" {
  description = "\"\" = Aurora Standard"
  type        = string
  default     = ""
}

variable "serverless_min_acu" {
  type    = number
  default = 0.5
}

variable "serverless_max_acu" {
  type    = number
  default = 8
}

variable "extra_cluster_parameters" {
  type    = map(string)
  default = {}
}

variable "create_generator" {
  type    = bool
  default = true
}

variable "generator_instance_type" {
  type    = string
  default = "m7g.4xlarge"
}

variable "generator_disk_gb" {
  type    = number
  default = 300
}

variable "chc_iam_role_arn" {
  description = "IAM role of the ClickHouse Cloud service (written by 01-clickhouse-service.sh)"
  type        = string
}

variable "enable_glue" {
  description = "Always true here: the lab is about the Glue tables"
  type        = bool
  default     = true
}
