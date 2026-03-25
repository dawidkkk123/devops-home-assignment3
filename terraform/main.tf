# Stub: Call modules/vpc, modules/gke, modules/iam. Create Secret Manager secret (reference by name only).
# Use variables from terraform.tfvars. Output cluster_name, region, gsa_email for pipeline/Helm.

terraform {
  required_version = ">= 1.7"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = "~> 5.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.27"
    }
  }

  backend "gcs" {}
}

provider "google" {
  project = var.project_id
  region  = var.region
}

provider "google-beta" {
  project = var.project_id
  region  = var.region
}

# Kubernetes provider is configured from GKE cluster outputs.
# On a brand-new project use a two-step apply (see README §2):
#   Step 1: terraform apply -target=module.vpc -target=module.gke -target=google_secret_manager_secret.api_key
#   Step 2: terraform apply
# Subsequent applies (cluster exists) run as a single: terraform apply
data "google_client_config" "default" {}

provider "kubernetes" {
  host                   = "https://${module.gke.cluster_endpoint}"
  token                  = data.google_client_config.default.access_token
  cluster_ca_certificate = base64decode(module.gke.cluster_ca_cert)
}

module "vpc" {
  source       = "./modules/vpc"
  project_id   = var.project_id
  region       = var.region
  network_name = var.network_name
}

module "gke" {
  source              = "./modules/gke"
  project_id          = var.project_id
  region              = var.region
  cluster_name        = var.cluster_name
  network             = module.vpc.network_name
  subnetwork          = module.vpc.subnet_name
  pods_range_name     = module.vpc.pods_range_name
  services_range_name = module.vpc.services_range_name
  master_ipv4_cidr    = var.master_ipv4_cidr
  node_machine_type   = var.node_machine_type
  min_node_count      = var.min_node_count
  max_node_count      = var.max_node_count
}

# google_secret_manager_secret (no secret value; add version separately or via app bootstrap)
# Created BEFORE module.iam so the data source inside iam can resolve it.
# Seed once after Step 1:
#   echo -n "your-key" | gcloud secrets versions add payment-api-key \
#     --project=YOUR_PROJECT --data-file=-
resource "google_secret_manager_secret" "api_key" {
  project   = var.project_id
  secret_id = var.secret_id

  replication {
    auto {}
  }
}

module "iam" {
  source       = "./modules/iam"
  project_id   = var.project_id
  cluster_name = var.cluster_name
  namespace    = var.k8s_namespace
  ksa_name     = var.ksa_name
  gsa_name     = var.gsa_name
  secret_id    = var.secret_id

  depends_on = [
    module.gke,
    google_secret_manager_secret.api_key,
  ]
}