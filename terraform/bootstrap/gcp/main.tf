# Run once per project by an administrator (see docs/SETUP.md). Creates the
# keyless GitHub trust, state buckets, service accounts and role bindings, so
# that no CI identity can grant itself access.

variable "github_repository" {
  description = "owner/name of the repository trusted to deploy"
  type        = string
  default     = "robertncl/multicloud"
}

variable "google_project_id" {
  type = string
}

variable "region" {
  type    = string
  default = "us-east1"
}

variable "environments" {
  description = "Environments hosted in this project. GKE and network roles are project-wide, so environments sharing a project are not isolated from each other: use one project per environment"
  type        = set(string)

  validation {
    condition     = alltrue([for e in var.environments : contains(["development", "staging", "production"], e)])
    error_message = "Environments must be development, staging or production."
  }
}

provider "google" {
  project = var.google_project_id
  region  = var.region
}

data "google_project" "current" {}

locals {
  short = { development = "dev", staging = "stg", production = "prod" }

  ci = {
    for pair in setproduct(["tf-plan", "tf-apply", "app"], var.environments) :
    "${pair[0]}-${pair[1]}" => { kind = pair[0], env = pair[1] }
  }

  ci_role_kinds = {
    tf-plan  = ["roles/container.clusterViewer", "roles/compute.networkViewer"]
    tf-apply = ["roles/container.clusterAdmin", "roles/compute.networkAdmin"]
    app      = ["roles/container.clusterViewer"]
  }
  ci_roles = merge([
    for key, id in local.ci : {
      for role in local.ci_role_kinds[id.kind] : "${key}/${role}" => { ci = key, role = role }
    }
  ]...)
}

resource "google_project_service" "required" {
  for_each = toset([
    "cloudkms.googleapis.com",
    "compute.googleapis.com",
    "container.googleapis.com",
    "iam.googleapis.com",
    "iamcredentials.googleapis.com",
    "sts.googleapis.com",
  ])

  service            = each.value
  disable_on_destroy = false
}

######## CI identities, usable only from the matching GitHub environment

resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = "github"
  depends_on                = [google_project_service.required]
}

resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github"
  attribute_condition                = "assertion.repository == '${var.github_repository}'"
  attribute_mapping = {
    "google.subject"       = "assertion.sub"
    "attribute.repository" = "assertion.repository"
  }
  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

resource "google_service_account" "ci" {
  for_each = local.ci

  account_id   = "github-${each.value.kind}-${local.short[each.value.env]}"
  display_name = "GitHub Actions ${each.key}"
}

resource "google_service_account_iam_member" "ci" {
  for_each = local.ci

  service_account_id = google_service_account.ci[each.key].name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principal://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/subject/repo:${var.github_repository}:environment:${each.value.kind}-gke-${each.value.env}"
}

resource "google_project_iam_member" "ci" {
  for_each = local.ci_roles

  project = var.google_project_id
  role    = each.value.role
  member  = google_service_account.ci[each.value.ci].member
}

######## Node identity

resource "google_service_account" "node" {
  for_each = var.environments

  account_id   = "gke-node-${local.short[each.value]}"
  display_name = "GKE nodes ${each.value}"
}

resource "google_project_iam_member" "node" {
  for_each = var.environments

  project = var.google_project_id
  role    = "roles/container.defaultNodeServiceAccount"
  member  = google_service_account.node[each.value].member
}

resource "google_service_account_iam_member" "node_user" {
  for_each = var.environments

  service_account_id = google_service_account.node[each.value].name
  role               = "roles/iam.serviceAccountUser"
  member             = google_service_account.ci["tf-apply-${each.value}"].member
}

######## Kubernetes secrets encryption

resource "google_kms_key_ring" "gke" {
  name       = "gke-secrets"
  location   = var.region
  depends_on = [google_project_service.required]
}

resource "google_kms_crypto_key" "gke" {
  for_each = var.environments

  name            = each.value
  key_ring        = google_kms_key_ring.gke.id
  rotation_period = "7776000s"

  lifecycle {
    prevent_destroy = true
  }
}

resource "google_kms_crypto_key_iam_member" "gke" {
  for_each = var.environments

  crypto_key_id = google_kms_crypto_key.gke[each.value].id
  role          = "roles/cloudkms.cryptoKeyEncrypterDecrypter"
  member        = "serviceAccount:service-${data.google_project.current.number}@container-engine-robot.iam.gserviceaccount.com"
}

######## Terraform state

resource "google_storage_bucket" "state" {
  for_each = var.environments

  name                        = "${var.google_project_id}-tfstate-${each.value}"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  versioning {
    enabled = true
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "google_storage_bucket_iam_member" "state" {
  for_each = { for key, id in local.ci : key => id if id.kind != "app" }

  bucket = google_storage_bucket.state[each.value.env].name
  role   = each.value.kind == "tf-apply" ? "roles/storage.objectAdmin" : "roles/storage.objectViewer"
  member = google_service_account.ci[each.key].member
}

output "github_environment_variables" {
  description = "Variables to set on each GitHub environment"
  value = {
    for key, id in local.ci : "${id.kind}-gke-${id.env}" => merge(
      {
        GCP_PROJECT_ID                 = var.google_project_id
        GCP_REGION                     = var.region
        GCP_SERVICE_ACCOUNT            = google_service_account.ci[key].email
        GCP_WORKLOAD_IDENTITY_PROVIDER = google_iam_workload_identity_pool_provider.github.name
      },
      id.kind == "app" ? {} : {
        TF_STATE_BUCKET             = google_storage_bucket.state[id.env].name
        TF_VAR_NODE_SERVICE_ACCOUNT = google_service_account.node[id.env].email
        TF_VAR_SECRETS_KMS_KEY      = google_kms_crypto_key.gke[id.env].id
      }
    )
  }
}
