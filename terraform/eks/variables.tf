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

variable "region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "node_type" {
  description = "Instance type. m6i and newer encrypt traffic between instances in hardware"
  type        = string
  default     = "m6i.large"
}

variable "cluster_role_arn" {
  description = "EKS control plane role, from terraform/bootstrap/aws"
  type        = string
}

variable "node_role_arn" {
  description = "Node role, from terraform/bootstrap/aws"
  type        = string
}

variable "cni_role_arn" {
  description = "VPC CNI Pod Identity role, from terraform/bootstrap/aws"
  type        = string
}

variable "flow_logs_role_arn" {
  description = "VPC flow logs role, from terraform/bootstrap/aws"
  type        = string
}

variable "admin_principal_arns" {
  description = "IAM roles granted cluster admin. Use federated roles, never IAM users"
  type        = list(string)
  default     = []
}

variable "app_deployer_role_arn" {
  description = "CI role that deploys the app, from terraform/bootstrap/aws"
  type        = string
}
