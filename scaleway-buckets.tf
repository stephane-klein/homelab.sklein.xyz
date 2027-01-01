resource "scaleway_object_bucket" "cnpg_backups" {
  name   = "homelab-cnpg-backups"
  region = "fr-par"
  tags = {
    managed-by = "opentofu"
    purpose    = "cloudnative-pg-backups"
  }
}

resource "scaleway_object_bucket" "forgejo_backups" {
  name   = "homelab-forgejo-backups"
  region = "fr-par"
  tags = {
    managed-by = "opentofu"
    purpose    = "forgejo-backups"
  }
}

resource "scaleway_object_bucket" "nextcloud_backups" {
  name   = "homelab-nextcloud-backups"
  region = "fr-par"
  tags = {
    managed-by = "opentofu"
    purpose    = "nextcloud-backups"
  }
}

resource "scaleway_object_bucket" "actual_budget_backups" {
  name   = "homelab-actual-budget-backups"
  region = "fr-par"
  tags = {
    managed-by = "opentofu"
    purpose    = "actual-budget-backups"
  }
}

resource "scaleway_object_bucket" "artifact_backups" {
  name   = "homelab-artifact-backups"
  region = "fr-par"
  tags = {
    managed-by = "opentofu"
    purpose    = "artifact-backups"
  }
}

resource "scaleway_object_bucket" "meerkat_backups" {
  name   = "homelab-meerkat-backups"
  region = "fr-par"
  tags = {
    managed-by = "opentofu"
    purpose    = "meerkat-backups"
  }
}
