variable "project_id" {
  description = "GCP project ID"
  type        = string
}

variable "region" {
  description = "Primary GCP region"
  type        = string
  default     = "europe-west1"
}

variable "network_name" {
  type    = string
  default = "payment-api-vpc"
}

variable "cluster_name" {
  type    = string
  default = "payment-api-cluster"
}

variable "master_ipv4_cidr" {
  description = "CIDR for GKE master plane – must not overlap VPC ranges"
  type        = string
  default     = "172.16.0.0/28"
}

variable "node_machine_type" {
  type    = string
  default = "e2-standard-2"
}

variable "min_node_count" {
  type    = number
  default = 1
}

variable "max_node_count" {
  type    = number
  default = 3
}

variable "k8s_namespace" {
  description = "Kubernetes namespace for the payment API"
  type        = string
  default     = "payment-api"
}

variable "ksa_name" {
  description = "Kubernetes service account name"
  type        = string
  default     = "payment-api-sa"
}

variable "gsa_name" {
  description = "GCP service account short name (no @... suffix)"
  type        = string
  default     = "payment-api-sa"
}

variable "secret_id" {
  description = "Secret Manager secret ID – the name, not the value"
  type        = string
  default     = "payment-api-key"
}

variable "uptime_check_host" {
  description = "Hostname for the Cloud Monitoring uptime check"
  type        = string
  default     = "payment-api.example.com"
}

variable "alert_email" {
  description = "Email address for alert notifications"
  type        = string
  default     = "oncall@example.com"
}