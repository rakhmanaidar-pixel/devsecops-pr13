provider "aws" {
  region = "eu-central-1"
  default_tags {
    tags = { Owner = "platform", Environment = "training" }
  }
}
variable "db_password" {
  type = string
  sensitive = true
}
variable "kms_key_arn" { type = string }
variable "log_bucket" { type = string }
variable "replica_bucket_arn" { type = string }
variable "replication_role_arn" { type = string }
variable "db_monitoring_role_arn" { type = string }
variable "db_subnet_group" { type = string }
variable "private_subnet_id" { type = string }
variable "vpc_id" { type = string }
resource "aws_s3_bucket" "docs" {
  bucket = "college-docs-prod"
}
resource "aws_s3_bucket_public_access_block" "docs" {
  bucket = aws_s3_bucket.docs.id
  block_public_acls = true
  ignore_public_acls = true
  block_public_policy = true
  restrict_public_buckets = true
}
resource "aws_s3_bucket_versioning" "docs" {
  bucket = aws_s3_bucket.docs.id
  versioning_configuration { status = "Enabled" }
}
resource "aws_s3_bucket_server_side_encryption_configuration" "docs" {
  bucket = aws_s3_bucket.docs.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "aws:kms"
      kms_master_key_id = var.kms_key_arn
    }
  }
}
resource "aws_s3_bucket_logging" "docs" {
  bucket = aws_s3_bucket.docs.id
  target_bucket = var.log_bucket
  target_prefix = "docs/"
}
resource "aws_s3_bucket_lifecycle_configuration" "docs" {
  bucket = aws_s3_bucket.docs.id
  rule {
    id = "old-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration { noncurrent_days = 365 }
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
  }
}
resource "aws_s3_bucket_replication_configuration" "docs" {
  depends_on = [aws_s3_bucket_versioning.docs]
  bucket = aws_s3_bucket.docs.id
  role = var.replication_role_arn
  rule {
    id = "backup"
    status = "Enabled"
    destination { bucket = var.replica_bucket_arn }
  }
}
resource "aws_security_group" "web" {
  name = "web-sg"
  description = "Private web tier"
  vpc_id = var.vpc_id
  ingress {
    description = "Administration from management network"
    from_port = 22
    to_port = 22
    protocol = "tcp"
    cidr_blocks = ["10.0.5.0/24"]
  }
  ingress {
    description = "HTTPS from internal load balancer network"
    from_port = 443
    to_port = 443
    protocol = "tcp"
    cidr_blocks = ["10.0.0.0/16"]
  }
  egress {
    description = "Internal HTTPS"
    from_port = 443
    to_port = 443
    protocol = "tcp"
    cidr_blocks = ["10.0.0.0/16"]
  }
  egress {
    description = "Internal MySQL"
    from_port = 3306
    to_port = 3306
    protocol = "tcp"
    cidr_blocks = ["10.0.0.0/16"]
  }
}
resource "aws_db_instance" "main" {
  engine = "mysql"
  engine_version = "8.0"
  instance_class = "db.t3.micro"
  allocated_storage = 20
  username = "portal_owner"
  password = var.db_password
  publicly_accessible = false
  storage_encrypted = true
  kms_key_id = var.kms_key_arn
  db_subnet_group_name = var.db_subnet_group
  backup_retention_period = 7
  skip_final_snapshot = false
  final_snapshot_identifier = "college-docs-final"
  deletion_protection = true
  auto_minor_version_upgrade = true
  multi_az = true
  copy_tags_to_snapshot = true
  performance_insights_enabled = true
  performance_insights_kms_key_id = var.kms_key_arn
  iam_database_authentication_enabled = true
  enabled_cloudwatch_logs_exports = ["audit","error","general","slowquery"]
  monitoring_interval = 60
  monitoring_role_arn = var.db_monitoring_role_arn
}
resource "aws_instance" "web" {
  ami = "ami-0abcdef1234567890"
  instance_type = "t3.micro"
  subnet_id = var.private_subnet_id
  associate_public_ip_address = false
  vpc_security_group_ids = [aws_security_group.web.id]
  monitoring = true
  ebs_optimized = true
  iam_instance_profile = "college-web-minimal"
  metadata_options {
    http_tokens = "required"
    http_put_response_hop_limit = 1
  }
  root_block_device {
    encrypted = true
    kms_key_id = var.kms_key_arn
  }
}

resource "aws_s3_bucket_notification" "docs" {
  bucket = aws_s3_bucket.docs.id
  eventbridge = true
}
