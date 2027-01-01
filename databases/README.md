# Managed databases

Index of the PostgreSQL databases managed in this homelab, all provisioned by
the [CloudNativePG](https://cloudnative-pg.io/) operator (`cnpg-system`
namespace, `mise run deploy-cnpg`).

## General rule: `databases/<db>/`

Each **shared/autonomous** database lives in its own self-contained directory
under `databases/<db>/` (helmfile, values, deploy/destroy scripts, mise tasks
namespaced `//databases/<db>:<task>`, README). Secrets such as S3 backup
credentials are created by `scripts/deploy.sh` with `kubectl create secret`
after `helmfile apply` (so Helm does not delete them on upgrade).

| Database | Node | Purpose | Backup |
|---|---|---|---|
| [`memex`](./memex/) | `nuc-i3-gen5` | backs https://memex.sklein.xyz | CNPG nightly S3 (`homelab-cnpg-backups/memex/`, 30 d) |

## Exception: app-private databases in `apps/<app>/`

A database that is an **internal detail of a single app** is colocated inside
that app's self-contained directory instead of under `databases/` — the
database is not a shared resource, so it does not get its own top-level
directory.

Today there are four cases:

- **Forgejo** (see `apps/forgejo/README.md`): its CNPG cluster
  (`forgejo-cluster`, namespace `forgejo`, node `nuc-i7-gen11`) is declared as
  the first release of `apps/forgejo/helmfile.yaml`, with backup and ops
  scripts under `apps/forgejo/scripts/`. Forgejo's git repositories are backed
  up weekly by a CronJob, see `apps/forgejo/backup/cronjob-backup.yaml`.
- **The Artifact** (see `apps/the-artifact/README.md`): its CNPG cluster
  (`the-artifact-cluster`, namespace `the-artifact`, node `nuc-i3-gen5`) is the
  first release of `apps/the-artifact/helmfile.yaml`, followed by the RustFS
  bucket that holds the published pages.
- **Hindsight** (see [`apps/hindsight/README.md`](../apps/hindsight/README.md)):
  its CNPG cluster (`hindsight-cnpg-cluster`, namespace `hindsight`, node
  `nuc-i7-gen11`) is the first release of `apps/hindsight/helmfile.yaml`, with
  logical backup CronJob and backup/restore scripts under `apps/hindsight/`.
- **Kaneo** (see [`apps/kaneo/README.md`](../apps/kaneo/README.md)): its CNPG
  cluster (`kaneo-cluster`, namespace `kaneo`, node `nuc-i7-gen11`) is the
  first release of `apps/kaneo/helmfile.yaml`. No backup for now (evaluation
  deployment against Nextcloud Deck).

If a database starts being shared by several apps, migrate it into a
`databases/<db>/` directory (as was done for `memex`).
