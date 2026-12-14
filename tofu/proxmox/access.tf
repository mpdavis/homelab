# Read-only API access for the devbox (docs/devbox.md#homelab-access). A token
# rather than SSH: root on either node reaches the VMs' disks, and with them the
# Bitwarden token doco-cd keeps on each Docker host.

resource "proxmox_virtual_environment_user" "devbox" {
  user_id = "devbox@pve"
  comment = "Read-only API access for the devbox; docs/devbox.md"
}

# The user exists only to hold this token, so the token takes the user's ACL
# instead of carrying a second, identical one.
resource "proxmox_user_token" "devbox" {
  user_id               = proxmox_virtual_environment_user.devbox.user_id
  token_name            = "investigate"
  comment               = "Read-only API access for the devbox; docs/devbox.md"
  privileges_separation = false
}

# PVEAuditor reads node, guest, storage and task state. It cannot open a console
# or read files through the guest agent (VM.GuestAgent.FileRead), either of
# which would reach that same token.
resource "proxmox_acl" "devbox" {
  user_id   = proxmox_virtual_environment_user.devbox.user_id
  role_id   = "PVEAuditor"
  path      = "/"
  propagate = true
}

output "devbox_proxmox_token" {
  description = "PROXMOX_TOKEN for the devbox playbook: tofu output -raw devbox_proxmox_token"
  value       = "${proxmox_user_token.devbox.id}=${proxmox_user_token.devbox.value}"
  sensitive   = true
}
