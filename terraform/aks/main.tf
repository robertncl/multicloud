# Subscription, tenant and client come from ARM_* variables; auth is OIDC.
provider "azurerm" {
  features {}

  # Registration needs subscription-wide rights the deploy identity lacks.
  resource_provider_registrations = "none"
}

data "azurerm_client_config" "current" {}

data "azurerm_resource_group" "aks" {
  name = var.resource_group_name
}

data "azurerm_user_assigned_identity" "aks" {
  name                = var.cluster_identity_name
  resource_group_name = var.resource_group_name
}

locals {
  name = "${var.cluster_name}-${var.environment}-aks"
  tags = {
    Project     = var.cluster_name
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}

resource "azurerm_virtual_network" "aks" {
  name                = "${local.name}-vnet"
  location            = var.location
  resource_group_name = data.azurerm_resource_group.aks.name
  address_space       = ["10.10.0.0/16"]
  tags                = local.tags
}

resource "azurerm_subnet" "nodes" {
  name                 = "nodes"
  resource_group_name  = data.azurerm_resource_group.aks.name
  virtual_network_name = azurerm_virtual_network.aks.name
  address_prefixes     = ["10.10.0.0/20"]
}

resource "azurerm_kubernetes_cluster" "aks" {
  name                = local.name
  location            = var.location
  resource_group_name = data.azurerm_resource_group.aks.name
  dns_prefix          = local.name
  kubernetes_version  = var.kubernetes_version
  sku_tier            = var.environment == "production" ? "Standard" : "Free"

  private_cluster_enabled = length(var.api_authorized_cidrs) == 0

  dynamic "api_server_access_profile" {
    for_each = length(var.api_authorized_cidrs) > 0 ? [1] : []
    content {
      authorized_ip_ranges = var.api_authorized_cidrs
    }
  }

  # Entra ID is the only way in: no shared admin certificate exists.
  local_account_disabled            = true
  role_based_access_control_enabled = true
  azure_active_directory_role_based_access_control {
    tenant_id              = data.azurerm_client_config.current.tenant_id
    admin_group_object_ids = var.admin_group_object_ids
    azure_rbac_enabled     = false
  }

  oidc_issuer_enabled       = true
  workload_identity_enabled = true
  azure_policy_enabled      = true
  run_command_enabled       = false

  automatic_upgrade_channel = "patch"
  node_os_upgrade_channel   = "NodeImage"

  default_node_pool {
    name                 = "default"
    vm_size              = var.node_type
    vnet_subnet_id       = azurerm_subnet.nodes.id
    auto_scaling_enabled = true
    node_count           = var.node_count
    min_count            = var.min_nodes
    max_count            = var.max_nodes

    upgrade_settings {
      max_surge = "10%"
    }
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [data.azurerm_user_assigned_identity.aks.id]
  }

  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    network_data_plane  = "cilium"
    network_policy      = "cilium"
    pod_cidr            = "10.244.0.0/16"
    service_cidr        = "10.11.0.0/16"
    dns_service_ip      = "10.11.0.10"
  }

  # Nodes come only from the pool declared above.
  node_provisioning_profile {
    mode = "Manual"
  }

  oms_agent {
    log_analytics_workspace_id = azurerm_log_analytics_workspace.aks.id
  }

  tags = local.tags

  lifecycle {
    ignore_changes = [default_node_pool[0].node_count]
  }
}

resource "azurerm_log_analytics_workspace" "aks" {
  name                = "${local.name}-logs"
  location            = var.location
  resource_group_name = data.azurerm_resource_group.aks.name
  sku                 = "PerGB2018"
  retention_in_days   = 365
  tags                = local.tags
}

resource "azurerm_monitor_diagnostic_setting" "aks" {
  name                       = "control-plane-audit"
  target_resource_id         = azurerm_kubernetes_cluster.aks.id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.aks.id

  dynamic "enabled_log" {
    for_each = toset(["kube-apiserver", "kube-audit-admin", "kube-controller-manager", "kube-scheduler", "guard"])
    content {
      category = enabled_log.value
    }
  }
}
