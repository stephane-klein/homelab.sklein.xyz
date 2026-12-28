# Staging Notes (`staging.notes.sklein.internal`)

This directory deploys the staging clone of <https://notes.sklein.xyz> on k3s.

- URL: <https://staging.notes.sklein.internal>
- Access: internal Traefik (`traefik` class), `homelab-ca` certificate and
  Authelia ForwardAuth.
- Stack: Elasticsearch 8.15.2, the `sklein-pkm-engine` webapp and nginx.
- The `gibbon-replay-server` service is not deployed.
- The production site, its DNS and the `sklein-pkm-engine` repository are not
  changed by this directory.

## Layout

- `../chart/` — Helm chart shared by the instances (Elasticsearch, webapp,
  nginx, PVCs and Ingress).
- `values.yaml` — staging settings: host, images, node placement and resources.
- `helmfile.yaml` — release `notes-staging` in namespace `notes-staging`.
- `scripts/` — lifecycle scripts: deploy, diff, status and destroy.
- `mise.toml` — lifecycle tasks, invoked as
  `mise run //apps/notes.sklein.xyz/staging:<task>`.
- `runbook/initial-migration/` — one-shot migration runbook, its own mise file
  and its own scripts.

The chart reuses the current production images. They are copied from triton
into the Forgejo registry during the initial migration.

## Prerequisites

- The k3s nodes can pull from `forgejo.sklein.internal` (already configured by
  the homelab repository).
- `vm.max_map_count` on `nuc-i7-gen11` is at least `262144`.
- The explicit Netbird DNS record for `staging.notes.sklein.internal` exists in
  `netbird-dns.tf`. The wildcard `*.sklein.internal` only matches one label.

## First setup

The initial deployment and data copy are one-shot operations. Follow
[`runbook/initial-migration/README.md`](runbook/initial-migration/README.md).

## Day-to-day tasks

```sh
$ mise run //apps/notes.sklein.xyz/staging:deploy
$ mise run //apps/notes.sklein.xyz/staging:diff
$ mise run //apps/notes.sklein.xyz/staging:status
```

- `deploy` applies changes and waits for the deployments.
- `diff` shows the Helm diff and reports drift.
- `status` is read-only and prints pods, PVCs, Ingress, TLS, Elasticsearch
  health and document count.

## Components

- **Elasticsearch** — one Deployment with a 20 Gi `local-path` PVC
  (`elasticsearch-data`) on `nuc-i7-gen11`. Security is disabled and the
  Service is ClusterIP only.
- **Webapp** — one Deployment using the production image. It reads
  `ELASTICSEARCH_URL=http://elasticsearch:9200` and
  `DIGITAL_GARDEN_NAME="Stéphane Klein"`.
- **Nginx** — one Deployment using the production image. It mounts the
  `nginx-static` 10 Gi `local-path` PVC at `/usr/share/nginx/html/` and proxies
  unknown paths to `http://webapp:3000`.
- **Ingress** — `staging.notes.sklein.internal`, class `traefik`, issuer
  `homelab-ca`, Authelia middleware and TLS secret `notes-staging-tls`.

## Destroy

`destroy` removes the staging release and its volumes. The staging
Elasticsearch index and static files are lost. The production site on triton
is not affected.

```sh
$ mise run //apps/notes.sklein.xyz/staging:destroy
```
