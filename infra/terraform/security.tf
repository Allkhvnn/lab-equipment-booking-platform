# --- Security groups ---
resource "aws_security_group" "db" {
  name   = "${var.prefix}-sg-db"
  vpc_id = aws_vpc.main.id
  ingress {
    description = "PostgreSQL from app subnets"
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    cidr_blocks = var.app_subnets
  }
  ingress {
    description = "Replication between DB nodes"
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    self        = true
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = { Name = "${var.prefix}-sg-db" }
}

# --- S3 for attachments and backups ---
resource "aws_s3_bucket" "data" {
  bucket        = "${var.prefix}-data-529921977404"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "data" {
  bucket                  = aws_s3_bucket.data.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "data" {
  bucket = aws_s3_bucket.data.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "data" {
  bucket = aws_s3_bucket.data.id
  rule {
    id     = "expire-backups"
    status = "Enabled"
    filter { prefix = "backups/" }
    expiration { days = 7 }
  }
}

# --- DB password in Secrets Manager ---
resource "random_password" "db" {
  length           = 20
  special          = true
  override_special = "#-_"
}

resource "aws_secretsmanager_secret" "db" {
  name                    = "${var.prefix}/db-password"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "db" {
  secret_id     = aws_secretsmanager_secret.db.id
  secret_string = random_password.db.result
}

output "data_bucket"   { value = aws_s3_bucket.data.bucket }
output "db_secret_arn" { value = aws_secretsmanager_secret.db.arn }
