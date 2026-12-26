resource "cloudflare_dns_record" "mail_a" {
  zone_id = data.cloudflare_zone.stephane_klein_info.id
  name    = "mail.stephane-klein.info"
  type    = "A"
  content = "176.142.86.141"
  ttl     = 300
  proxied = false
  comment = "Maddy receive-only mail server (public IPv4 of nuc-i7-gen11)"
}

resource "cloudflare_dns_record" "mail_mx" {
  zone_id  = data.cloudflare_zone.stephane_klein_info.id
  name     = "mail.stephane-klein.info"
  type     = "MX"
  content  = "mail.stephane-klein.info"
  priority = 10
  ttl      = 300
  comment  = "Maddy receive-only mail server (SMTP on port 25)"
}
