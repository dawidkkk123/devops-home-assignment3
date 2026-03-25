# Cloud Monitoring uptime check on /health endpoint
resource "google_monitoring_uptime_check_config" "health" {
  project      = var.project_id
  display_name = "payment-api /health"
  timeout      = "10s"
  period       = "60s"

  http_check {
    path         = "/health"
    port         = 80
    use_ssl      = false
    validate_ssl = false
  }

  monitored_resource {
    type = "uptime_url"
    labels = {
      project_id = var.project_id
      host       = var.uptime_check_host
    }
  }
}

# Notification channel (email) – wire up PagerDuty/Slack for real use
resource "google_monitoring_notification_channel" "email" {
  project      = var.project_id
  display_name = "On-Call Email"
  type         = "email"
  labels = {
    email_address = var.alert_email
  }
}

# Alert policy: fires when uptime check fails
resource "google_monitoring_alert_policy" "uptime_failure" {
  project      = var.project_id
  display_name = "payment-api: uptime check failure"
  combiner     = "OR"
  enabled      = true

  conditions {
    display_name = "Uptime check failed"
    condition_threshold {
      filter = join(" AND ", [
        "metric.type=\"monitoring.googleapis.com/uptime_check/check_passed\"",
        "resource.type=\"uptime_url\"",
        "metric.label.check_id=\"${google_monitoring_uptime_check_config.health.uptime_check_id}\"",
      ])
      comparison      = "COMPARISON_LT"
      threshold_value = 1
      duration        = "60s"
      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_NEXT_OLDER"
        cross_series_reducer = "REDUCE_COUNT_FALSE"
        group_by_fields      = ["resource.label.host"]
      }
    }
  }

  notification_channels = [google_monitoring_notification_channel.email.name]
  alert_strategy { auto_close = "1800s" }
}

# Alert policy: fires when 5xx error rate exceeds 5% over 5 minutes
resource "google_monitoring_alert_policy" "high_error_rate" {
  project      = var.project_id
  display_name = "payment-api: high 5xx error rate (>5%)"
  combiner     = "OR"
  enabled      = true

  conditions {
    display_name = "5xx rate > 5%"
    condition_threshold {
      filter = join(" AND ", [
        "metric.type=\"loadbalancing.googleapis.com/https/request_count\"",
        "resource.type=\"https_lb_rule\"",
        "metric.label.response_code_class=\"500\"",
      ])
      comparison      = "COMPARISON_GT"
      threshold_value = 0.05
      duration        = "300s"
      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_RATE"
        cross_series_reducer = "REDUCE_SUM"
      }
    }
  }

  notification_channels = [google_monitoring_notification_channel.email.name]
  alert_strategy { auto_close = "1800s" }
}