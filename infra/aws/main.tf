
resource "random_id" "app_bucket_suffix" {
  byte_length = 4
}

# DynamoDB table for tasks and uploaded file metadata
resource "aws_dynamodb_table" "studyvault" {
  name         = "studyvault-data"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "PK"
  range_key    = "SK"

  attribute {
    name = "PK"
    type = "S"
  }

  attribute {
    name = "SK"
    type = "S"
  }

  ttl {
    attribute_name = "expiresAt"
    enabled        = true
  }

  tags = {
    Project = "StudyVault"
    Demo    = "pipeline-run"
  }
}

# Private S3 bucket for uploaded study materials
resource "aws_s3_bucket" "uploads" {
  bucket = "studyvault-uploads-${random_id.app_bucket_suffix.hex}"

  tags = {
    Project = "StudyVault"
    Purpose = "Uploaded study materials"
  }
}

resource "aws_s3_bucket_public_access_block" "uploads" {
  bucket = aws_s3_bucket.uploads.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "uploads" {
  bucket = aws_s3_bucket.uploads.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_cors_configuration" "uploads" {
  bucket = aws_s3_bucket.uploads.id

  cors_rule {
    allowed_headers = ["*"]
    allowed_methods = ["POST", "GET", "HEAD"]
    allowed_origins = distinct([var.studyvault_frontend_origin, "http://localhost:5173"])
    expose_headers  = ["ETag"]
    max_age_seconds = 3000
  }
}
