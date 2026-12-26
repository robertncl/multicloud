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

variable "region" {
  description = "Google Cloud region"
  type        = string
  default     = "us-east1"
}

variable "google_project_id" {
  description = "Google Cloud project ID"
  type        = string
}

variable "node_type" {
  description = "Node machine type"
  type        = string
  default     = "e2-standard-2"
}

variable "node_service_account" {
  description = "Least-privilege node service account, from terraform/bootstrap/gcp"
  type        = string
}

variable "secrets_kms_key" {
  description = "Cloud KMS key for Kubernetes secrets, from terraform/bootstrap/gcp"
  type        = string
}
