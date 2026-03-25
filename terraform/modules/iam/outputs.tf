output "gsa_email" {
  value = google_service_account.payment_api.email
}

output "ksa_name" {
  value = kubernetes_service_account.payment_api.metadata[0].name
}

output "namespace" {
  value = kubernetes_namespace.payment_api.metadata[0].name
}