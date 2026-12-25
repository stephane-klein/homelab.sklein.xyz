data "cloudflare_zone" "stephane_klein_info" {
  filter = {
    name = "stephane-klein.info"
  }
}

resource "cloudflare_dns_record" "prosody_a" {
  zone_id = data.cloudflare_zone.stephane_klein_info.id
  name    = "xmpp.stephane-klein.info"
  type    = "A"
  content = "176.142.86.141"
  ttl     = 300
  proxied = false
  comment = "Prosody XMPP server (traefik-public IPv4)"
}

resource "cloudflare_dns_record" "prosody_aaaa" {
  zone_id = data.cloudflare_zone.stephane_klein_info.id
  name    = "xmpp.stephane-klein.info"
  type    = "AAAA"
  content = "2001:861:8b91:6620::1000"
  ttl     = 300
  proxied = false
  comment = "Prosody XMPP server (traefik-public IPv6)"
}

resource "cloudflare_dns_record" "prosody_xmpps_client_srv" {
  zone_id = data.cloudflare_zone.stephane_klein_info.id
  name    = "_xmpps-client._tcp.xmpp.stephane-klein.info"
  type    = "SRV"
  ttl     = 300
  # The API returns priority both at top level and in data.
  # Setting it in both places avoids a permanent diff.
  priority = 0
  comment  = "Prosody direct TLS on port 443 (traefik-public)"
  data = {
    priority = 0
    weight   = 5
    port     = 443
    target   = "xmpp.stephane-klein.info"
  }
}
