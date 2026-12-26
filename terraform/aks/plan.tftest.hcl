# Plans against a mock provider: needs no credentials.
mock_provider "azurerm" {
  mock_data "azurerm_user_assigned_identity" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/cluster"
    }
  }
  mock_data "azurerm_client_config" {
    defaults = {
      tenant_id = "00000000-0000-0000-0000-000000000002"
    }
  }
}

variables {
  resource_group_name    = "example-rg"
  cluster_identity_name  = "example-identity"
  admin_group_object_ids = ["00000000-0000-0000-0000-000000000001"]
}

run "api_is_private_by_default" {
  command = plan

  assert {
    condition     = azurerm_kubernetes_cluster.aks.private_cluster_enabled && azurerm_kubernetes_cluster.aks.local_account_disabled
    error_message = "The Kubernetes API must be private when no CIDRs are given."
  }
}

run "api_can_be_limited_to_known_networks" {
  command = plan

  variables {
    api_authorized_cidrs = ["203.0.113.0/24"]
  }
}

run "api_cannot_be_opened_to_the_internet" {
  command = plan

  variables {
    api_authorized_cidrs = ["0.0.0.0/0"]
  }

  expect_failures = [var.api_authorized_cidrs]
}
