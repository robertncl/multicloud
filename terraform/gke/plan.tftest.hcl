# Plans against a mock provider: needs no credentials.
mock_provider "google" {}

variables {
  google_project_id    = "example-123456"
  node_service_account = "nodes@example-123456.iam.gserviceaccount.com"
  secrets_kms_key      = "projects/example-123456/locations/us-east1/keyRings/r/cryptoKeys/k"
}

run "api_is_private_by_default" {
  command = plan

  assert {
    condition     = google_container_cluster.gke.private_cluster_config[0].enable_private_endpoint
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
