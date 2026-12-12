
# =========================================================
# 1. Deployment identity
# =========================================================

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

# Main branch can authenticate as the deployment identity.
resource "azurerm_federated_identity_credential" "github_actions" {
  name = "studyvault-github-main"

  user_assigned_identity_id = azurerm_user_assigned_identity.github_actions.id

  issuer = "https://token.actions.githubusercontent.com"

  audience = [
    "api://AzureADTokenExchange"
  ]

  subject = "repo:yavuzhanglr@80209192/studyvault-multicloud@1492764023:ref:refs/heads/main"
}

# Manage StudyVault infrastructure in the resource group.
resource "azurerm_role_assignment" "github_actions_contributor" {
  scope                = azurerm_resource_group.studyvault.id
  role_definition_name = "Contributor"

  principal_id   = azurerm_user_assigned_identity.github_actions.principal_id
  principal_type = "ServicePrincipal"

  skip_service_principal_aad_check = true
}

# Allow Terraform to manage required RBAC assignments
# inside the StudyVault resource group.
resource "azurerm_role_assignment" "github_actions_rbac_admin" {
  scope                = azurerm_resource_group.studyvault.id
  role_definition_name = "Role Based Access Control Administrator"

  principal_id   = azurerm_user_assigned_identity.github_actions.principal_id
  principal_type = "ServicePrincipal"

  skip_service_principal_aad_check = true
}

# Allow frontend uploads to the Azure static website.
resource "azurerm_role_assignment" "github_actions_storage" {
  scope                = azurerm_storage_account.website.id
  role_definition_name = "Storage Blob Data Contributor"

  principal_id   = azurerm_user_assigned_identity.github_actions.principal_id
  principal_type = "ServicePrincipal"

  skip_service_principal_aad_check = true
}


# =========================================================
# 2. Pull-request plan identity
# =========================================================

resource "azurerm_user_assigned_identity" "github_actions_plan" {
  name                = "studyvault-github-actions-plan"
  resource_group_name = azurerm_resource_group.studyvault.name
  location            = azurerm_resource_group.studyvault.location

  tags = {
    project    = "StudyVault"
    managed_by = "Terraform"
    purpose    = "GitHub Actions Terraform plan"
  }
}

# Only pull_request workflows can authenticate as this identity.
resource "azurerm_federated_identity_credential" "github_actions_plan" {
  name = "studyvault-github-pull-request"

  user_assigned_identity_id = azurerm_user_assigned_identity.github_actions_plan.id

  issuer = "https://token.actions.githubusercontent.com"

  audience = [
    "api://AzureADTokenExchange"
  ]

  subject = "repo:yavuzhanglr@80209192/studyvault-multicloud@1492764023:pull_request"
}

# Read-only access to StudyVault Azure infrastructure.
resource "azurerm_role_assignment" "github_actions_plan_reader" {
  scope                = azurerm_resource_group.studyvault.id
  role_definition_name = "Reader"

  principal_id   = azurerm_user_assigned_identity.github_actions_plan.principal_id
  principal_type = "ServicePrincipal"

  skip_service_principal_aad_check = true
}


# =========================================================
# 3. Outputs
# =========================================================

output "github_actions_client_id" {
  description = "Client ID for the GitHub Actions deployment identity"
  value       = azurerm_user_assigned_identity.github_actions.client_id
}

output "github_actions_principal_id" {
  description = "Principal ID of the GitHub Actions deployment identity"
  value       = azurerm_user_assigned_identity.github_actions.principal_id
}

output "github_actions_identity_id" {
  description = "Resource ID of the GitHub Actions deployment identity"
  value       = azurerm_user_assigned_identity.github_actions.id
}

output "github_actions_plan_client_id" {
  description = "Client ID for the GitHub Actions Terraform plan identity"
  value       = azurerm_user_assigned_identity.github_actions_plan.client_id
}

output "github_actions_plan_principal_id" {
  description = "Principal ID of the GitHub Actions Terraform plan identity"
  value       = azurerm_user_assigned_identity.github_actions_plan.principal_id
}
