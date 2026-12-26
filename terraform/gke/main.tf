provider "google" {
  project = var.google_project_id
  region  = var.region

  default_labels = {
    environment = var.environment
    managed_by  = "terraform"
  }
}

locals {
  name = "${var.cluster_name}-${var.environment}-gke"
}

resource "google_container_cluster" "gke" {
  name     = local.name
  location = var.region

  remove_default_node_pool = true
  initial_node_count       = 1
  min_master_version       = var.kubernetes_version
  deletion_protection      = var.environment == "production"

  network    = google_compute_network.gke.id
  subnetwork = google_compute_subnetwork.gke.id

  ip_allocation_policy {
    cluster_secondary_range_name  = "pods"
    services_secondary_range_name = "services"
  }

  private_cluster_config {
    enable_private_nodes    = true
    enable_private_endpoint = length(var.api_authorized_cidrs) == 0
    master_ipv4_cidr_block  = "172.16.0.0/28"
  }

  # With no entries, only the cluster's own subnet can reach the API.
  master_authorized_networks_config {
    dynamic "cidr_blocks" {
      for_each = var.api_authorized_cidrs
      content {
        cidr_block = cidr_blocks.value
      }
    }
  }

  master_auth {
    client_certificate_config {
      issue_client_certificate = false
    }
  }

  # Dataplane V2 enforces NetworkPolicy; pod traffic between nodes is encrypted.
  datapath_provider            = "ADVANCED_DATAPATH"
  in_transit_encryption_config = "IN_TRANSIT_ENCRYPTION_INTER_NODE_TRANSPARENT"

  workload_identity_config {
    workload_pool = "${var.google_project_id}.svc.id.goog"
  }

  database_encryption {
    state    = "ENCRYPTED"
    key_name = var.secrets_kms_key
  }

  release_channel {
    channel = "REGULAR"
  }

  security_posture_config {
    mode               = "BASIC"
    vulnerability_mode = "VULNERABILITY_BASIC"
  }

  logging_config {
    enable_components = ["SYSTEM_COMPONENTS", "WORKLOADS", "APISERVER", "SCHEDULER", "CONTROLLER_MANAGER"]
  }

  # Applies to the temporary default pool, which would otherwise start with
  # the over-privileged Compute Engine default service account.
  node_config {
    service_account = var.node_service_account
    machine_type    = var.node_type
  }

  resource_labels = {
    environment = var.environment
    managed_by  = "terraform"
  }

  lifecycle {
    ignore_changes = [node_config]
  }
}

resource "google_container_node_pool" "gke_nodes" {
  name     = "${var.environment}-nodes"
  location = google_container_cluster.gke.location
  cluster  = google_container_cluster.gke.name

  # Regional cluster: counts are per zone, so total limits are used instead.
  initial_node_count = 1

  autoscaling {
    total_min_node_count = var.min_nodes
    total_max_node_count = var.max_nodes
  }

  node_config {
    machine_type    = var.node_type
    image_type      = "COS_CONTAINERD"
    service_account = var.node_service_account
    # Access is limited by the service account's IAM roles.
    oauth_scopes = ["https://www.googleapis.com/auth/cloud-platform"]

    workload_metadata_config {
      mode = "GKE_METADATA"
    }

    shielded_instance_config {
      enable_secure_boot          = true
      enable_integrity_monitoring = true
    }

    metadata = {
      disable-legacy-endpoints = "true"
    }

    labels = {
      env = var.environment
    }
  }

  management {
    auto_repair  = true
    auto_upgrade = true
  }
}

resource "google_compute_network" "gke" {
  name                    = "${local.name}-vpc"
  auto_create_subnetworks = false
}

resource "google_compute_subnetwork" "gke" {
  name                     = "${local.name}-subnet"
  ip_cidr_range            = "10.20.0.0/20"
  region                   = var.region
  network                  = google_compute_network.gke.id
  private_ip_google_access = true

  secondary_ip_range {
    range_name    = "pods"
    ip_cidr_range = "10.24.0.0/14"
  }

  secondary_ip_range {
    range_name    = "services"
    ip_cidr_range = "10.28.0.0/20"
  }

  log_config {
    aggregation_interval = "INTERVAL_5_SEC"
    flow_sampling        = 0.5
    metadata             = "INCLUDE_ALL_METADATA"
  }
}

# Private nodes need NAT to pull images from ghcr.io.
resource "google_compute_router" "gke" {
  name    = "${local.name}-router"
  region  = var.region
  network = google_compute_network.gke.id
}

resource "google_compute_router_nat" "gke" {
  name                               = "${local.name}-nat"
  router                             = google_compute_router.gke.name
  region                             = var.region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"

  log_config {
    enable = true
    filter = "ERRORS_ONLY"
  }
}
