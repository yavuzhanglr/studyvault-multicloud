
# ---------------------------------------------------------
# 1. User-assigned managed identity for GitHub Actions
# ---------------------------------------------------------

resource "azurerm_user_assigned_identity" "github_actions" {
  name                = "studyvault-github-actions"
  resource_group_name = azurerm_resource_group.studyvault.name
  location            = azurerm_resource_group.studyvault.location

  tags = {
    project    = "StudyVault"
    managed_by = "Terraform"
    purpose    = "GitHub Actions deployment"
  }
}

# ---------------------------------------------------------
# 2. GitHub OIDC federated identity credential
# ---------------------------------------------------------

resource "azurerm_federated_identity_credential" "github_actions" {
  name = "studyvault-github-main"

  user_assigned_identity_id = azurerm_user_assigned_identity.github_actions.id

  issuer = "https://token.actions.githubusercontent.com"

  audience = [
    "api://AzureADTokenExchange"
  ]

  # Restrict authentication to this repository's main branch.
  subject = "repo:yavuzhanglr@80209192/studyvault-multicloud@1492764023:ref:refs/heads/main"
}

# ---------------------------------------------------------
# 3. Allow GitHub Actions to upload frontend files
# ---------------------------------------------------------

resource "azurerm_role_assignment" "github_actions_storage" {
  scope                = azurerm_storage_account.website.id
  role_definition_name = "Storage Blob Data Contributor"

  principal_id   = azurerm_user_assigned_identity.github_actions.principal_id
  principal_type = "ServicePrincipal"

  # The identity is created by this same Terraform configuration.
  skip_service_principal_aad_check = true
}

# ---------------------------------------------------------
# 4. Outputs for GitHub Actions configuration
# ---------------------------------------------------------

output "github_actions_client_id" {
  description = "Client ID for GitHub Actions Azure OIDC login"
  value       = azurerm_user_assigned_identity.github_actions.client_id
}

output "github_actions_principal_id" {
  description = "Principal ID of the GitHub Actions managed identity"
  value       = azurerm_user_assigned_identity.github_actions.principal_id
}

output "github_actions_identity_id" {
  description = "Azure resource ID of the GitHub Actions managed identity"
  value       = azurerm_user_assigned_identity.github_actions.id
}
