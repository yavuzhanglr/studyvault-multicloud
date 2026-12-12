variable "subscription_id" {
  description = "Azure subscription ID"
  type        = string
}

variable "location" {
  description = "Azure deployment region"
  type        = string
  default     = "swedencentral"
}

variable "resource_group_name" {
  description = "StudyVault Azure resource group"
  type        = string
  default     = "studyvault-azure-rg"
}

variable "website_deployer_object_id" {
  description = "Microsoft Entra object ID of the developer account used for manual website uploads"
  type        = string
}