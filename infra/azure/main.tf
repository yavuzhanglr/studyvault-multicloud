# Get the identity currently authenticated with Azure CLI.
data "azurerm_client_config" "current" {}

# Generate a suffix to ensure a globally unique storage name.
resource "random_string" "suffix" {
  length  = 6
  special = false
  upper   = false
  lower   = true
  numeric = true
}

# ------------------------------------------------
# Resource group
# ------------------------------------------------

resource "azurerm_resource_group" "studyvault" {
  name     = var.resource_group_name
  location = var.location

  tags = {
    project     = "StudyVault"
    environment = "development"
    managed_by  = "Terraform"
  }
}

# ------------------------------------------------
# Azure Storage Account
# ------------------------------------------------

resource "azurerm_storage_account" "website" {
  depends_on = [
    azurerm_role_assignment.website_deployer
  ]
  name = "studyvaultweb${random_string.suffix.result}"

  resource_group_name = azurerm_resource_group.studyvault.name
  location            = azurerm_resource_group.studyvault.location

  account_kind             = "StorageV2"
  account_tier             = "Standard"
  account_replication_type = "LRS"

  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false
  local_user_enabled              = false
  default_to_oauth_authentication = true
  public_network_access_enabled   = true

  tags = {
    project     = "StudyVault"
    environment = "development"
    managed_by  = "Terraform"
  }
}

# ------------------------------------------------
# Static Website Hosting
# ------------------------------------------------

resource "azurerm_storage_account_static_website" "website" {
  storage_account_id = azurerm_storage_account.website.id

  index_document     = "index.html"
  error_404_document = "index.html"
}

# ------------------------------------------------
# Allow the current Azure user to deploy website files
# ------------------------------------------------

resource "azurerm_role_assignment" "website_deployer" {
  scope                = azurerm_resource_group.studyvault.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = data.azurerm_client_config.current.object_id
}