resource "netbird_dns_zone" "nuc_i7_gen11" {
  name                 = "nuc-i7-gen11"
  domain               = "nuc-i7-gen11.homelab.stephane-klein.info"
  enabled              = true
  enable_search_domain = false
  distribution_groups = [
    netbird_group.homelab_servers.id,
    netbird_group.user_devices.id,
  ]
}

resource "netbird_dns_record" "k3s_api" {
  zone_id = netbird_dns_zone.nuc_i7_gen11.id
  name    = "k3s.nuc-i7-gen11.homelab.stephane-klein.info"
  type    = "CNAME"
  content = "nuc-i7-gen11.homelab.stephane-klein.info"
  ttl     = 300
}

resource "netbird_dns_zone" "sklein_internal" {
  name                 = "sklein internal"
  domain               = "sklein.internal"
  enabled              = true
  enable_search_domain = false
  distribution_groups = [
    netbird_group.homelab_servers.id,
    netbird_group.user_devices.id,
    netbird_group.dev_devices.id,
    # The Forgejo Actions runner LXC instance (on incus-server1) needs to
    # resolve *.sklein.internal (forgejo.sklein.internal) over Netbird.
    netbird_group.incus.id,
    netbird_group.sarah_fairphone.id,
  ]
}

resource "netbird_dns_record" "wildcard_ingress" {
  zone_id = netbird_dns_zone.sklein_internal.id
  name    = "*.sklein.internal"
  type    = "CNAME"
  content = "nuc-i7-gen11.homelab.stephane-klein.info"
  ttl     = 300
}

resource "netbird_dns_record" "api_hindsight" {
  zone_id = netbird_dns_zone.sklein_internal.id
  name    = "api.hindsight.sklein.internal"
  type    = "CNAME"
  content = "nuc-i7-gen11.homelab.stephane-klein.info"
  ttl     = 300
}

resource "netbird_dns_record" "staging_notes" {
  zone_id = netbird_dns_zone.sklein_internal.id
  name    = "staging.notes.sklein.internal"
  type    = "CNAME"
  content = "nuc-i7-gen11.homelab.stephane-klein.info"
  ttl     = 300
}

# Local XMPP clients (Hermes agents) resolve the Prosody hostname to the
# internal Traefik websecure entrypoint on the Netbird IP. This avoids the
# Bbox IPv4 NAT hairpin and does not depend on public IPv6.
resource "netbird_dns_zone" "prosody_chat" {
  name                 = "prosody chat"
  domain               = "xmpp.stephane-klein.info"
  enabled              = true
  enable_search_domain = false
  distribution_groups = [
    netbird_group.dev_devices.id,
    netbird_group.incus.id,
  ]
}

resource "netbird_dns_record" "prosody_chat" {
  zone_id = netbird_dns_zone.prosody_chat.id
  name    = "xmpp.stephane-klein.info"
  type    = "A"
  content = "100.91.106.71"
  ttl     = 300
}

# Local IMAP MCP clients (on the devbox and Hermes hosts) resolve the internal
# Maddy hostname through the Netbird *.sklein.internal wildcard. The internal
# Traefik serves the SNI route on its Netbird IP with the homelab-ca
# certificate. The old mail.stephane-klein.info split-DNS override is gone.
