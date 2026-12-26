# Run once per subscription by an administrator (see docs/SETUP.md). Creates the
# keyless GitHub trust, state storage, resource groups and role assignments, so
# that no CI identity can grant itself access.

variable "github_repository" {
  description = "owner/name of the repository trusted to deploy"
  type        = string
  default     = "robertncl/multicloud"
}

variable "cluster_name" {
  type    = string
  default = "multicloud-cluster"
}

variable "location" {
  type    = string
  default = "eastus"
}

variable "environments" {
  description = "Environments hosted in this subscription. Prefer a separate one for production"
  type        = set(string)
  default     = ["development", "staging", "production"]
}

variable "state_storage_account_name" {
  description = "Globally unique name for the Terraform state storage account"
  type        = string
}

# Subscription comes from ARM_SUBSCRIPTION_ID.
provider "azurerm" {
  features {}
  storage_use_azuread = true
}

data "azurerm_client_config" "current" {}

locals {
  ci = {
    for pair in setproduct(["tf-plan", "tf-apply", "app"], var.environments) :
    "${pair[0]}-${pair[1]}" => { kind = pair[0], env = pair[1] }
  }

  # Contributor cannot create role assignments.
  ci_roles = merge(
    { for env in var.environments : "tf-plan-${env}/Reader" => { ci = "tf-plan-${env}", env = env, role = "Reader" } },
    { for env in var.environments : "tf-apply-${env}/Contributor" => { ci = "tf-apply-${env}", env = env, role = "Contributor" } },
    { for env in var.environments : "app-${env}/User" => { ci = "app-${env}", env = env, role = "Azure Kubernetes Service Cluster User Role" } },
  )
}

resource "azurerm_resource_group" "ci" {
  name     = "${var.cluster_name}-ci"
  location = var.location
}

resource "azurerm_resource_group" "aks" {
  for_each = var.environments

  name     = "${var.cluster_name}-${each.value}-aks-rg"
  location = var.location
}

# AKS control plane identity: manages load balancers and routes in its group.
resource "azurerm_user_assigned_identity" "cluster" {
  for_each = var.environments

  name                = "${var.cluster_name}-${each.value}-aks"
  location            = var.location
  resource_group_name = azurerm_resource_group.aks[each.value].name
}

resource "azurerm_role_assignment" "cluster_network" {
  for_each = var.environments

  scope                = azurerm_resource_group.aks[each.value].id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.cluster[each.value].principal_id
}

######## CI identities, usable only from the matching GitHub environment

resource "azurerm_user_assigned_identity" "ci" {
  for_each = local.ci

  name                = "${var.cluster_name}-github-${each.key}"
  location            = var.location
  resource_group_name = azurerm_resource_group.ci.name
}

resource "azurerm_federated_identity_credential" "ci" {
  for_each = local.ci

  name                      = "github"
  user_assigned_identity_id = azurerm_user_assigned_identity.ci[each.key].id
  issuer                    = "https://token.actions.githubusercontent.com"
  audience                  = ["api://AzureADTokenExchange"]
  subject                   = "repo:${var.github_repository}:environment:${each.value.kind}-aks-${each.value.env}"
}

resource "azurerm_role_assignment" "ci" {
  for_each = local.ci_roles

  scope                = azurerm_resource_group.aks[each.value.env].id
  role_definition_name = each.value.role
  principal_id         = azurerm_user_assigned_identity.ci[each.value.ci].principal_id
}

# Refreshing these two resources calls actions that Reader does not include.
resource "azurerm_role_definition" "plan" {
  for_each = var.environments

  name  = "${var.cluster_name}-${each.value}-terraform-plan"
  scope = azurerm_resource_group.aks[each.value].id

  permissions {
    actions = [
      "Microsoft.ContainerService/managedClusters/listClusterUserCredential/action",
      "Microsoft.OperationalInsights/workspaces/sharedKeys/action",
    ]
  }
}

resource "azurerm_role_assignment" "plan" {
  for_each = var.environments

  scope              = azurerm_resource_group.aks[each.value].id
  role_definition_id = azurerm_role_definition.plan[each.value].role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.ci["tf-plan-${each.value}"].principal_id
}

######## Terraform state

resource "azurerm_storage_account" "state" {
  name                            = var.state_storage_account_name
  location                        = var.location
  resource_group_name             = azurerm_resource_group.ci.name
  account_tier                    = "Standard"
  account_replication_type        = "GRS"
  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  shared_access_key_enabled       = false
  allow_nested_items_to_be_public = false
  default_to_oauth_authentication = true

  blob_properties {
    versioning_enabled = true
    delete_retention_policy {
      days = 30
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_storage_container" "state" {
  for_each = var.environments

  name                  = each.value
  storage_account_id    = azurerm_storage_account.state.id
  container_access_type = "private"
}

resource "azurerm_role_assignment" "state" {
  for_each = { for key, id in local.ci : key => id if id.kind != "app" }

  scope                = azurerm_storage_container.state[each.value.env].id
  role_definition_name = each.value.kind == "tf-apply" ? "Storage Blob Data Contributor" : "Storage Blob Data Reader"
  principal_id         = azurerm_user_assigned_identity.ci[each.key].principal_id
}

output "github_environment_variables" {
  description = "Variables to set on each GitHub environment"
  value = {
    for key, id in local.ci : "${id.kind}-aks-${id.env}" => merge(
      {
        AZURE_CLIENT_ID       = azurerm_user_assigned_identity.ci[key].client_id
        AZURE_TENANT_ID       = data.azurerm_client_config.current.tenant_id
        AZURE_SUBSCRIPTION_ID = data.azurerm_client_config.current.subscription_id
        AZURE_RESOURCE_GROUP  = azurerm_resource_group.aks[id.env].name
      },
      id.kind == "app" ? {} : {
        TF_STATE_STORAGE_ACCOUNT     = azurerm_storage_account.state.name
        TF_VAR_CLUSTER_IDENTITY_NAME = azurerm_user_assigned_identity.cluster[id.env].name
      }
    )
  }
}

output "app_deployer_object_ids" {
  description = "DEPLOYER_NAME for scripts/render-platform.sh, by environment"
  value       = { for env in var.environments : env => azurerm_user_assigned_identity.ci["app-${env}"].principal_id }
}
