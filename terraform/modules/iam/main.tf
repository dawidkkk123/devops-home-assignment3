# Stub: GCP service account for payment API with minimal permissions (e.g. Secret Manager secretAccessor).
# Workload Identity: Kubernetes SA -> GCP SA binding (google_service_account_iam_member for workloadIdentityUser).
# Output: GSA email for pipeline/Helm.

# Add: google_service_account, google_project_iam_member (secretmanager.secretAccessor),
#      google_service_account_iam_member (workloadIdentityUser) for the K8s SA.
# Create K8s SA and annotate in Helm or separate manifest.

# GCP Service Account
resource "google_service_account" "payment_api" {
  project      = var.project_id
  account_id   = var.gsa_name
  display_name = "Payment API Workload Identity SA"
}

data "google_secret_manager_secret" "api_key" {
  project   = var.project_id
  secret_id = var.secret_id
}

# Minimal permission: secretAccessor on this ONE secret only
resource "google_secret_manager_secret_iam_member" "accessor" {
  project   = var.project_id
  secret_id = data.google_secret_manager_secret.api_key.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.payment_api.email}"
}

# Workload Identity binding: KSA -> GCP SA
resource "google_service_account_iam_member" "workload_identity" {
  service_account_id = google_service_account.payment_api.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${var.project_id}.svc.id.goog[${var.namespace}/${var.ksa_name}]"
}

resource "kubernetes_namespace" "payment_api" {
  metadata {
    name   = var.namespace
    labels = { "app.kubernetes.io/managed-by" = "terraform" }
  }
}

# Create K8s SA and annotate for Workload Identity
resource "kubernetes_service_account" "payment_api" {
  metadata {
    name      = var.ksa_name
    namespace = kubernetes_namespace.payment_api.metadata[0].name
    annotations = {
      "iam.gke.io/gcp-service-account" = google_service_account.payment_api.email
    }
  }
  depends_on = [google_service_account_iam_member.workload_identity]
}

# Allow node pool default SA to pull images from Artifact Registry
data "google_compute_default_service_account" "default" {
  project = var.project_id
}

resource "google_project_iam_member" "ar_reader" {
  project = var.project_id
  role    = "roles/artifactregistry.reader"
  member  = "serviceAccount:${data.google_compute_default_service_account.default.email}"
}