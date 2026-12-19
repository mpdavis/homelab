variable "zone_id" {
  description = "Cloudflare zone for mpdavis.com"
  type        = string
  default     = "417c69f4a937cb189ff4694ab33b555c"
}

variable "records" {
  description = "Hostname (without domain) to target name."
  type        = map(string)
  default = {
    thumbs         = "public"
    audiobookshelf = "public"
    emby           = "public"
    plex           = "public"
    ntfy           = "public"
    status         = "public"
    iam            = "public"
    home           = "compose_tailnet"
    podfetch       = "compose_tailnet"
    gridiron       = "compose_tailnet"
    dispatcharr    = "compose_tailnet"
    teamarr        = "compose_tailnet"
    ecm            = "compose_tailnet"
    qbit           = "compose_tailnet"
    mousehole      = "compose_tailnet"
    prowlarr       = "compose_tailnet"
    listenarr      = "compose_tailnet"
    holyarrs       = "compose_tailnet"
    paperless      = "compose_tailnet"
    ai             = "compose_tailnet"
    trading        = "compose_tailnet"
    kalshi         = "compose_tailnet"
    proxmox        = "infra_tailnet"
    birdnet        = "infra_tailnet"
  }
}

variable "mail_records" {
  description = "Records the outbound mail provider needs to send as trader.mpdavis.com. Keyed by a stable label; name is relative to the zone."
  type = map(object({
    name     = string
    type     = string
    content  = string
    priority = optional(number)
  }))
  # Resend's, from its dashboard (Domains → trader.mpdavis.com). Swapping
  # provider means replacing this map. On a subdomain so the root's MX and SPF
  # stay Google's.
  default = {
    dkim = {
      name    = "resend._domainkey.trader"
      type    = "TXT"
      content = "p=MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCsj8PaggJ7JOb9iKwCJf7qAJiVwnChrGXscMJDLQ9SRzyPQdZOX6it6sg9EH9hlJ0CipaNREV54+LtVefnBiPwBff3W8Gd4xKDugy5FPPa5nfdkKxql4SpWQDd/bBL0+BX7/mQAOAmRwoqQEW/5oq8XuRD8N9z0EmzTV6s0ytIFwIDAQAB"
    }
    # Resend delegates the return-path's MX and SPF through CNAMEs it controls.
    spf-rsend = {
      name    = "rsend.trader"
      type    = "CNAME"
      content = "rsend.forge.rmta.net"
    }
    spf-send = {
      name    = "send.trader"
      type    = "CNAME"
      content = "send.forge.rmta.net"
    }
    # Mirrors the root's policy and Cloudflare reporting address, which live
    # outside Tofu; tighten p= once the reports show only Resend sending.
    dmarc = {
      name    = "_dmarc.trader"
      type    = "TXT"
      content = "v=DMARC1; p=none; rua=mailto:292f93d4608747ffb16ce56463ae2667@dmarc-reports.cloudflare.net"
    }
  }
}
