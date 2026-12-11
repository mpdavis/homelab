# Read-only Grafana for agents on the devbox (docs/devbox.md#homelab-access):
# Viewer queries every log and metric and changes nothing. Hob's and the
# laptop's accounts ("Homelab | Hob", "Homelab | Claude") were made by hand
# before this file and are not managed here.

resource "grafana_service_account" "devbox" {
  name = "Homelab | Devbox"
  role = "Viewer"
}

resource "grafana_service_account_token" "devbox" {
  name               = "devbox"
  service_account_id = grafana_service_account.devbox.id
}

output "devbox_grafana_token" {
  description = "GRAFANA_SERVICE_ACCOUNT_TOKEN for the devbox playbook: tofu output -raw devbox_grafana_token"
  value       = grafana_service_account_token.devbox.key
  sensitive   = true
}
