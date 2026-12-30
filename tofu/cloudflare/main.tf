locals {
  net = yamldecode(file("${path.module}/../../network.yaml")).network

  # Where a record can point. Public names resolve to the router, which
  # forwards 443 to the compose host's public Caddy; tailnet names resolve to a
  # Caddy IP reachable over the LAN and the Tailscale subnet route.
  targets = {
    public          = local.net.public_ip
    compose_tailnet = local.net.service_ips.compose_tailnet
    infra_tailnet   = local.net.hosts.infra
    trading_tailnet = local.net.hosts.trading
  }
}

resource "cloudflare_dns_record" "service" {
  for_each = var.records

  zone_id = var.zone_id
  name    = "${each.key}.mpdavis.com"
  type    = "A"
  content = local.targets[each.value]
  # 1 is Cloudflare's "auto" TTL.
  ttl     = 1
  proxied = false
  comment = "Managed by OpenTofu (${each.value})"
}

resource "cloudflare_dns_record" "mail" {
  for_each = var.mail_records

  zone_id  = var.zone_id
  name     = "${each.value.name}.mpdavis.com"
  type     = each.value.type
  content  = each.value.content
  priority = each.value.priority
  ttl      = 1
  proxied  = false
  comment  = "Managed by OpenTofu (mail: ${each.key})"
}
