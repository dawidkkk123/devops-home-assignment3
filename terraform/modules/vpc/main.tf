# Stub: VPC with secondary ranges for GKE (pods + services).
# Required: Private Google Access, at least two subnets.
# Output: network name, subnets, secondary ranges for use by GKE module.

# Add: google_compute_network, google_compute_subnetwork with secondary_ranges.
# Output: network, subnets, secondary_range_pods, secondary_range_services.

resource "google_compute_network" "vpc" {
  project                 = var.project_id
  name                    = var.network_name
  auto_create_subnetworks = false
  routing_mode            = "REGIONAL"
}

# Primary subnet – GKE nodes live here
resource "google_compute_subnetwork" "primary" {
  project                  = var.project_id
  name                     = "${var.network_name}-nodes"
  region                   = var.region
  network                  = google_compute_network.vpc.id
  ip_cidr_range            = "10.0.0.0/20"
  private_ip_google_access = true

  secondary_ip_range {
    range_name    = "pods"
    ip_cidr_range = "10.4.0.0/14"
  }

  secondary_ip_range {
    range_name    = "services"
    ip_cidr_range = "10.8.0.0/20"
  }
}

# Secondary subnet – staging / second environment
resource "google_compute_subnetwork" "secondary" {
  project                  = var.project_id
  name                     = "${var.network_name}-staging"
  region                   = var.region
  network                  = google_compute_network.vpc.id
  ip_cidr_range            = "10.16.0.0/20"
  private_ip_google_access = true
}

# Cloud Router + NAT – private nodes need egress for image pulls
resource "google_compute_router" "router" {
  project = var.project_id
  name    = "${var.network_name}-router"
  region  = var.region
  network = google_compute_network.vpc.id
}

resource "google_compute_router_nat" "nat" {
  project                            = var.project_id
  name                               = "${var.network_name}-nat"
  router                             = google_compute_router.router.name
  region                             = var.region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"
  log_config {
    enable = true
    filter = "ERRORS_ONLY"
  }
}

resource "google_compute_firewall" "allow_internal" {
  project   = var.project_id
  name      = "${var.network_name}-allow-internal"
  network   = google_compute_network.vpc.name
  direction = "INGRESS"
  priority  = 1000

  allow { protocol = "tcp" }
  allow { protocol = "udp" }
  allow { protocol = "icmp" }

  source_ranges = ["10.0.0.0/20", "10.4.0.0/14", "10.8.0.0/20"]
}

resource "google_compute_firewall" "allow_health_checks" {
  project   = var.project_id
  name      = "${var.network_name}-allow-hc"
  network   = google_compute_network.vpc.name
  direction = "INGRESS"
  priority  = 1000

  allow {
    protocol = "tcp"
    ports    = ["8080", "10256"]
  }

  # Google health-check probe ranges
  source_ranges = ["35.191.0.0/16", "130.211.0.0/22"]
}