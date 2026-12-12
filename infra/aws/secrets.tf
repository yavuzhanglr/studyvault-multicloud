
resource "aws_secretsmanager_secret" "task_encryption" {
  name                    = "studyvault/task-encryption-key"
  description             = "Encryption key for StudyVault task content"
  recovery_window_in_days = 7

  tags = {
    Project   = "StudyVault"
    ManagedBy = "Terraform"
  }
}

output "task_encryption_secret_arn" {
  description = "ARN of the StudyVault task encryption secret"
  value       = aws_secretsmanager_secret.task_encryption.arn
}
