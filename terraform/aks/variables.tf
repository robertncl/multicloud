variable "cluster_name" {
  description = "Base name; resources are named <cluster_name>-<environment>-<platform>"
  type        = string
  default     = "multicloud-cluster"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,22}[a-z0-9]$", var.cluster_name))
    error_message = "Use 3-24 lowercase letters, digits or hyphens, starting with a letter."
  }
}

variable "environment" {
  description = "Deployment environment"
  type        = string

  validation {
    condition     = contains(["development", "staging", "production"], var.environment)
    error_message = "Must be development, staging or production."
  }
}

variable "kubernetes_version" {
  description = "Kubernetes minor version. Upgrade by changing this in a reviewed pull request"
  type        = string
  default     = "1.36"
}

variable "node_count" {
  description = "Initial number of nodes"
  type        = number
}

variable "min_nodes" {
  description = "Autoscaler minimum"
  type        = number
}

variable "max_nodes" {
  description = "Autoscaler maximum"
  type        = number
}

variable "api_authorized_cidrs" {
  description = "CIDRs allowed to reach the Kubernetes API over the internet. Empty keeps the API private"
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for c in var.api_authorized_cidrs : can(cidrhost(c, 0)) && !endswith(c, "/0")])
    error_message = "Each entry must be a valid CIDR and must not open the API to the whole internet."
  }
}

variable "location" {
  description = "Azure region"
  type        = string
  default     = "eastus"
}

variable "node_type" {
  description = "Node VM size"
  type        = string
  default     = "Standard_D2s_v5"
}

variable "resource_group_name" {
  description = "Existing resource group, from terraform/bootstrap/azure"
  type        = string
}

variable "cluster_identity_name" {
  description = "User-assigned control plane identity, from terraform/bootstrap/azure"
  type        = string
}

variable "admin_group_object_ids" {
  description = "Entra ID groups granted cluster admin. Local accounts are disabled, so at least one is required"
  type        = list(string)

  validation {
    condition     = length(var.admin_group_object_ids) > 0
    error_message = "Provide at least one Entra ID admin group, or nobody can administer the cluster."
  }
}
