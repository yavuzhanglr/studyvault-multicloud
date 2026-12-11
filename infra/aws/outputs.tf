
output "dynamodb_table_name" {
  description = "StudyVault DynamoDB table"
  value       = aws_dynamodb_table.studyvault.name
}

output "uploads_bucket_name" {
  description = "Private S3 uploads bucket"
  value       = aws_s3_bucket.uploads.bucket
}

output "uploads_bucket_arn" {
  description = "ARN of the private S3 uploads bucket"
  value       = aws_s3_bucket.uploads.arn
}

output "aws_region" {
  description = "AWS deployment region"
  value       = var.aws_region
}
