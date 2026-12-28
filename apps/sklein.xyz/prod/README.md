# Production sklein.xyz

This directory deploys the production <https://sklein.xyz> site and its
companion services on k3s.

- Main site and aliases:
  - <https://sklein.xyz>
  - <https://stephane-klein.info>
  - <https://garden.stephane-klein.info>
  - <https://cv.stephane-klein.info>
- Companion sites:
  - <https://stats.sklein.xyz> (GoatCounter)
  - <https://archives.sklein.xyz>
  - <https://data.sklein.xyz>
- Access: public Traefik (`traefik-public` class) and Let's Encrypt
  certificates from `letsencrypt-public`.
- The `gibbon-replay-server` service is excluded. `replay.sklein.xyz` stays on
  triton.
- The old instance on triton stays active until the DNS cutover.

## Layout

- `../chart/` — Helm chart for the webapp, nginx, GoatCounter, archives, data
  and Ingress resources.
- `values-cnpg.yaml` — CloudNativePG PostgreSQL 16 cluster and S3 backup.
- `values.yaml` — production settings and Ingress annotations.
- `helmfile.yaml` — releases `sklein-xyz-cluster` and `sklein-xyz` in namespace
  `sklein-xyz`.
- `fnox.toml` — Gopass references for the GoatCounter password, CNPG backup
  credentials and Forgejo registry token.
- `scripts/` — lifecycle scripts: deploy, diff, status and destroy.
- `mise.toml` — lifecycle tasks, invoked as
  `mise run //apps/sklein.xyz/prod:<task>`.
- `runbook/initial-migration/` — one-shot migration runbook, its own mise file
  and its own scripts.

## Prerequisites

- The k3s nodes can pull from `forgejo.sklein.internal`.
- `traefik-public`, `external-dns`, the CloudNativePG operator and the
  `letsencrypt-public` ClusterIssuer are running.
- The Cloudflare API token can edit the `stephane-klein.info` and `sklein.xyz`
  zones.
- Gopass entries exist for the GoatCounter password, CNPG backups and the
  Forgejo registry token. See [`fnox.toml`](fnox.toml).
- Run `mise run secrets-check`.

## First setup

The initial deployment and data migration are one-shot operations. Follow
[`runbook/initial-migration/README.md`](runbook/initial-migration/README.md).

## Day-to-day tasks

```sh
$ mise run //apps/sklein.xyz/prod:deploy
$ mise run //apps/sklein.xyz/prod:diff
$ mise run //apps/sklein.xyz/prod:status
```

- `deploy` applies changes and waits for the database and deployments. It does
  not change DNS.
- `diff` shows the Helm diff and reports drift.
- `status` is read-only and prints pods, PVCs, Ingress, TLS, DNS, database
  state and endpoint checks.

## Components

- **PostgreSQL** — CloudNativePG PostgreSQL 16 cluster `sklein-xyz-cluster`
  with a 10 Gi `local-path` volume and nightly S3 backups to
  `homelab-cnpg-backups/sklein-xyz/`.
- **Webapp** — the `sklein.xyz` SvelteKit application. It reads `POSTGRES_URL`
  from `sklein-xyz-cluster-app` (`uri` key) and
  `PUBLIC_GOATCOUNTER_URL=https://stats.sklein.xyz`. It has no
  `GIBBON_REPLAY_URL` and no Gotify settings.
- **Main nginx** — existing `nginx-sklein.xyz` image with a ConfigMap copy of
  `default.conf` whose upstream points to `sklein-xyz-webapp:3000`. It keeps the
  redirects for `stephane-klein.info`, `garden` and `cv` and the `/reports/`
  files.
- **GoatCounter** — existing image with a 2 Gi `local-path` PVC for
  `/goatcounter/db/`. The password comes from the `sklein-xyz-goatcounter`
  Secret.
- **Archives and data** — two Deployments using the existing static nginx
  images.
- **Ingress** — public Traefik with temporary external-dns aliases used to test
  the deployment before the production DNS cutover. See the runbook.

## Destroy

`destroy` removes both releases and the `sklein-xyz` namespace. The k3s
PostgreSQL data, GoatCounter data and volumes are lost. The old triton instance
and DNS records are not changed.

```sh
$ mise run //apps/sklein.xyz/prod:destroy
```
