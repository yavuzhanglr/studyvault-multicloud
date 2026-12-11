output "resource_group_name" {
  description = "StudyVault Azure resource group"
  value       = azurerm_resource_group.studyvault.name
}

output "storage_account_name" {
  description = "Azure frontend storage account"
  value       = azurerm_storage_account.website.name
}

output "website_url" {
  description = "Public StudyVault frontend URL"
  value       = azurerm_storage_account.website.primary_web_endpoint
}

output "website_container" {
  description = "Azure static website container"
  value       = "$web"
}