output "setup_key_nuc_i3_gen5" {
  value       = netbird_setup_key.nuc_i3_gen5.key
  sensitive   = true
  description = "Netbird setup key for nuc-i3-gen5 ISO builds"
}

output "setup_key_nuc_i7_gen11" {
  value       = netbird_setup_key.nuc_i7_gen11.key
  sensitive   = true
  description = "Netbird setup key for nuc-i7-gen11 ISO builds"
}

output "setup_key_incus_server1" {
  value       = netbird_setup_key.incus_server1.key
  sensitive   = true
  description = "Netbird setup key for incus-server1 ISO builds"
}

output "cnpg_backups_bucket_name" {
  value       = scaleway_object_bucket.cnpg_backups.name
  description = "Object Storage bucket for CNPG backups"
}

output "forgejo_backups_bucket_name" {
  value       = scaleway_object_bucket.forgejo_backups.name
  description = "Object Storage bucket for Forgejo backups"
}

output "setup_key_dummy1" {
  value       = netbird_setup_key.dummy1.key
  sensitive   = true
  description = "Netbird setup key for dummy1"
}

output "setup_key_incus" {
  value       = netbird_setup_key.incus.key
  sensitive   = true
  description = "Netbird setup key for incus machines"
}

output "setup_key_homelab_servers" {
  value       = netbird_setup_key.homelab_servers.key
  sensitive   = true
  description = "Netbird setup key for homelab servers"
}

output "setup_key_sarah_framework_12" {
  value       = netbird_setup_key.sarah_framework_12.key
  sensitive   = true
  description = "Netbird setup key for sarah-framework-12"
}

output "setup_key_sarah_fairphone" {
  value       = netbird_setup_key.sarah_fairphone.key
  sensitive   = true
  description = "Netbird setup key for sarah-fairphone"
}
