output "cluster_name" {
  description = "GKE cluster name"
  value       = module.gke.cluster_name
}

output "cluster_region" {
  description = "GKE cluster region"
  value       = var.region
}

output "gsa_email" {
  description = "GCP service account email (Workload Identity)"
  value       = module.iam.gsa_email
}

output "artifact_registry_repo" {
  description = "Artifact Registry repo URL prefix"
  value       = "${var.region}-docker.pkg.dev/${var.project_id}/payment-api"
}

output "secret_name" {
  description = "Secret Manager secret ID"
  value       = google_secret_manager_secret.api_key.secret_id
}