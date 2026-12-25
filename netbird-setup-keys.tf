resource "netbird_setup_key" "nuc_i3_gen5" {
  name                   = "nuc-i3-gen5.homelab.stephane-klein.info"
  expiry_seconds         = 604800 # 7 days
  type                   = "reusable"
  allow_extra_dns_labels = true
  auto_groups            = [netbird_group.homelab_servers.id]
  ephemeral              = false
  usage_limit            = 1
}

resource "netbird_setup_key" "nuc_i7_gen11" {
  name                   = "nuc-i7-gen11.homelab.stephane-klein.info"
  expiry_seconds         = 604800 # 7 days
  type                   = "reusable"
  allow_extra_dns_labels = true
  auto_groups            = [netbird_group.homelab_servers.id]
  ephemeral              = false
  usage_limit            = 1
}

resource "netbird_setup_key" "incus_server1" {
  name                   = "incus-server1.homelab.stephane-klein.info"
  expiry_seconds         = 604800 # 7 days
  type                   = "reusable"
  allow_extra_dns_labels = true
  auto_groups            = [netbird_group.homelab_servers.id]
  ephemeral              = false
  usage_limit            = 1
}

resource "netbird_setup_key" "dummy1" {
  name                   = "dummy1.dev.sklein.internal"
  expiry_seconds         = 0 # unlimited
  type                   = "reusable"
  allow_extra_dns_labels = true
  auto_groups            = [netbird_group.dev_devices.id]
  ephemeral              = false
  usage_limit            = 0 # unlimited
}

resource "netbird_setup_key" "incus" {
  name                   = "incus"
  expiry_seconds         = 0 # unlimited
  type                   = "reusable"
  allow_extra_dns_labels = true
  auto_groups            = [netbird_group.incus.id]
  ephemeral              = false
  usage_limit            = 0 # unlimited
}

resource "netbird_setup_key" "homelab_servers" {
  name                   = "homelab-servers"
  expiry_seconds         = 0 # unlimited
  type                   = "reusable"
  allow_extra_dns_labels = true
  auto_groups            = [netbird_group.homelab_servers.id]
  ephemeral              = false
  usage_limit            = 0 # unlimited
}

resource "netbird_setup_key" "sarah_framework_12" {
  name                   = "sarah-framework-12.homelab.stephane-klein.info"
  expiry_seconds         = 0 # unlimited
  type                   = "reusable"
  allow_extra_dns_labels = true
  auto_groups            = [netbird_group.user_devices.id]
  ephemeral              = false
  usage_limit            = 0 # unlimited
}

resource "netbird_setup_key" "sarah_fairphone" {
  name                   = "sarah-fairphone.homelab.stephane-klein.info"
  expiry_seconds         = 0 # unlimited
  type                   = "reusable"
  allow_extra_dns_labels = true
  auto_groups            = [netbird_group.sarah_fairphone.id]
  ephemeral              = false
  usage_limit            = 0 # unlimited
}
