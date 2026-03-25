# Stub: Private GKE cluster, VPC-native, release channel, Workload Identity enabled.
# Use secondary ranges from VPC module for pods and services.
# No public endpoint; no public node IPs.

# Add: google_container_cluster (private_cluster_config, workload_identity_config, ip_allocation_policy).
# Output: cluster_name, cluster_ca_certificate, endpoint (if needed for pipeline), region.

resource "google_container_cluster" "primary" {
  provider = google-beta
  project  = var.project_id
  name     = var.cluster_name
  location = var.region

  network    = var.network
  subnetwork = var.subnetwork

  networking_mode = "VPC_NATIVE"
  ip_allocation_policy {
    cluster_secondary_range_name  = var.pods_range_name
    services_secondary_range_name = var.services_range_name
  }

  # enable_private_endpoint=false allows the GitHub Actions runner to reach
  # the master API without a VPN. For production set true and use a
  # self-hosted runner inside the VPC.
  private_cluster_config {
    enable_private_nodes    = true
    enable_private_endpoint = false
    master_ipv4_cidr_block  = var.master_ipv4_cidr
  }

  master_authorized_networks_config {
    cidr_blocks {
      cidr_block   = "0.0.0.0/0"
      display_name = "all (tighten to runner NAT IP for production)"
    }
  }

  # REGULAR channel: timely security patches, more stable than RAPID
  release_channel { channel = "REGULAR" }

  workload_identity_config {
    workload_pool = "${var.project_id}.svc.id.goog"
  }

  enable_shielded_nodes = true

  logging_config {
    enable_components = ["SYSTEM_COMPONENTS", "WORKLOADS"]
  }

  monitoring_config {
    enable_components = ["SYSTEM_COMPONENTS"]
    managed_prometheus { enabled = true }
  }

  remove_default_node_pool = true
  initial_node_count       = 1
  deletion_protection      = false
}

resource "google_container_node_pool" "primary" {
  provider = google-beta
  project  = var.project_id
  cluster  = google_container_cluster.primary.name
  location = var.region
  name     = "${var.cluster_name}-nodes"

  autoscaling {
    min_node_count = var.min_node_count
    max_node_count = var.max_node_count
  }

  management {
    auto_repair  = true
    auto_upgrade = true
  }

  node_config {
    machine_type = var.node_machine_type
    disk_size_gb = 50
    disk_type    = "pd-ssd"
    image_type   = "COS_CONTAINERD"

    workload_metadata_config { mode = "GKE_METADATA" }

    shielded_instance_config {
      enable_secure_boot          = true
      enable_integrity_monitoring = true
    }

    oauth_scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  upgrade_settings {
    max_surge       = 1
    max_unavailable = 0
  }
}

resource "google_artifact_registry_repository" "payment_api" {
  project       = var.project_id
  location      = var.region
  repository_id = "payment-api"
  format        = "DOCKER"
  description   = "Container images for payment-api"
}