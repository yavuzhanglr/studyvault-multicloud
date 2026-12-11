
variable "aws_region" {
  description = "AWS region for StudyVault infrastructure"
  type        = string
  default     = "eu-north-1"
}

variable "project_name" {
  description = "Project identifier"
  type        = string
  default     = "studyvault"
}
