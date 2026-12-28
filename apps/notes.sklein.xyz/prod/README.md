# Production Notes (`notes.sklein.xyz`)

This directory deploys the production instance of <https://notes.sklein.xyz> on
k3s.

- URL: <https://notes.sklein.xyz>
- Access: public Traefik (`traefik-public` class), Let's Encrypt certificate
  from `letsencrypt-public`, no Authelia.
- The public Traefik applies CrowdSec, the rate limit, the body limit and the
  security headers.
- Stack: Elasticsearch 8.15.2, the `sklein-pkm-engine` webapp and nginx.
- The `gibbon-replay-server` service is not deployed.
- The old instance on triton stays active until the DNS cutover.

## Layout

- `../chart/` — Helm chart shared by the instances (Elasticsearch, webapp,
  nginx, PVCs and Ingress).
- `values.yaml` — production settings: public hosts, images and resources.
- `helmfile.yaml` — release `notes-prod` in namespace `notes-prod`.
- `scripts/` — lifecycle scripts: deploy, diff, status and destroy.
- `mise.toml` — lifecycle tasks, invoked as
  `mise run //apps/notes.sklein.xyz/prod:<task>`.
- `runbook/initial-migration/` — one-shot migration runbook, its own mise file
  and its own scripts.

The chart reuses the production images already pushed to the Forgejo registry
during the staging migration.

## Prerequisites

- The k3s nodes can pull from `forgejo.sklein.internal` (already configured by
  the homelab repository).
- `vm.max_map_count` on `nuc-i7-gen11` is at least `262144`.
- `traefik-public`, `external-dns` and the `letsencrypt-public` ClusterIssuer
  are running.
- The Cloudflare API token can edit the `stephane-klein.info` and `sklein.xyz`
  zones.
- external-dns manages `notes.ipv6.ingress.homelab.public.stephane-klein.info`.
  The CNAME `notes.sklein.xyz` is changed in Cloudflare at cutover.

## First setup

The initial deployment and data migration are one-shot operations. Follow
[`runbook/initial-migration/README.md`](runbook/initial-migration/README.md).

## Day-to-day tasks

```sh
$ mise run //apps/notes.sklein.xyz/prod:deploy
$ mise run //apps/notes.sklein.xyz/prod:diff
$ mise run //apps/notes.sklein.xyz/prod:status
```

- `deploy` applies changes and waits for the deployments. It does not change
  DNS.
- `diff` shows the Helm diff and reports drift.
- `status` is read-only and prints pods, PVCs, Ingress, TLS, DNS,
  Elasticsearch health, document count and URL checks.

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
- **Ingress** — hosts `notes.sklein.xyz` and
  `notes.ipv6.ingress.homelab.public.stephane-klein.info`, class
  `traefik-public`, issuer `letsencrypt-public` and TLS secret
  `notes-prod-tls`.

## Destroy

`destroy` removes the production release on k3s and its volumes. The old triton
instance and the DNS record are not changed.

```sh
$ mise run //apps/notes.sklein.xyz/prod:destroy
```
