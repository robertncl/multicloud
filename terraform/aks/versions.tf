terraform {
  required_version = ">= 1.11"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16"
    }
  }

  # Settings come from -backend-config in the deploy workflow.
  backend "azurerm" {}
}
