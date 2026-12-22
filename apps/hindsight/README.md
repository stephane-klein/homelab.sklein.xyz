# Hindsight

[Hindsight](https://github.com/vectorize-io/hindsight) is an agent memory
system. It persists context, learns from interactions and provides MCP tools
for agents.

Hindsight uses PostgreSQL with pgvector and pg_search ([ParadeDB](https://github.com/paradedb/paradedb)).

- UI: `https://hindsight.sklein.internal` (internal Traefik + Authelia)
- API and MCP: `https://api.hindsight.sklein.internal` (internal Traefik, MCP bearer token)
- Node: `nuc-i7-gen11.homelab.stephane-klein.info`
- Auth on MCP: `HINDSIGHT_API_MCP_AUTH_TOKEN`, created from Gopass `hindsight/mcp_token`

## Layout

- [`helmfile.yaml`](./helmfile.yaml) — two releases, applied in order:
  1. `hindsight-cnpg` — CloudNativePG PostgreSQL 18 (ParadeDB) cluster, chart
     `cnpg/cluster` 0.7.0. The Cluster resource is `hindsight-cnpg-cluster`.
  2. `hindsight` — Hindsight 1.4.0 (OCI chart), API and control plane.
- [`values.yaml`](./values.yaml) — Hindsight values, model configuration, ingress
  and resource limits.
- [`values-cnpg.yaml`](./values-cnpg.yaml) — ParadeDB cluster on `nuc-i7-gen11`,
  50 Gi volume and monitoring.
- [`backup/cronjob-backup.yaml`](./backup/cronjob-backup.yaml) — nightly logical
  backup CronJob to Scaleway Object Storage.
- [`mcp/certificate.yaml`](./mcp/certificate.yaml) and
  [`mcp/ingress-route.yaml`](./mcp/ingress-route.yaml) — internal TLS
  certificate and Traefik IngressRoute for the API and MCP endpoint.
- [`scripts/`](./scripts/) — deploy, destroy, diff, logical backup, verification
  and temporary restore.
- [`fnox.toml`](./fnox.toml) — Gopass references for this application.

## Dependencies

Shared infrastructure deployed elsewhere:

- CloudNativePG operator (`mise run deploy-cnpg`).
- cert-manager and the `homelab-ca` ClusterIssuer.
- Internal Traefik (`ingressClass: traefik`).
- Netbird DNS record `api.hindsight.sklein.internal` (see `netbird-dns.tf`).
- Scaleway Object Storage bucket `homelab-cnpg-backups`, prefix
  `hindsight-logical/`.

## Model configuration

| Component | Provider | Model | Price (as of 2026-07-01) |
|---|---|---|---|
| LLM | OpenCode Go | `deepseek-v4.1-flash` | via [OpenCode Go](https://opencode.ai/docs/en/go/#usage-limits) |
| Embeddings | DeepInfra | `Qwen/Qwen3-Embedding-8B` (1024d) | $0.01 / 1M tokens |
| Reranker | `rrf` | Reciprocal Rank Fusion | $0, no external call |

Hindsight uses `rrf`, which keeps the order produced by the retrieval stages.
It loads no model and calls no external reranker. To restore OpenRouter
reranking, set `HINDSIGHT_API_RERANKER_PROVIDER: openrouter` and
`HINDSIGHT_API_RERANKER_OPENROUTER_MODEL: cohere/rerank-4-fast`. Restore
`HINDSIGHT_API_RERANKER_OPENROUTER_API_KEY` from Gopass `hindsight/openrouter`
in `fnox.toml` and `scripts/deploy.sh`.

Decision record: [ADR 004](../../docs/decisions/2026-12_004-hindsight-rrf-reranker.md).

Config: [`values.yaml`](./values.yaml)

## Deploy

```sh
$ mise run //apps/hindsight:deploy
```

The deploy script ensures the namespace, applies the CNPG cluster first and
waits for it to be ready, creates the `hindsight-config` Secret from the CNPG
app password and Gopass, then applies the Hindsight release. It waits for both
rollouts and creates the S3 backup credentials Secret. It then applies the
logical backup CronJob and the MCP certificate and IngressRoute.

On an existing installation the two-phase apply is idempotent. On a fresh
installation it creates the database before Hindsight needs its password.

## Status

```sh
$ mise run //apps/hindsight:status
```

The command is read-only. It prints the Helm releases and whether a newer chart
version is available, workloads, services, ingress, TLS certificates, live API
configuration (without secret values), CNPG cluster and volumes, backup CronJob
and recent jobs, recent API warnings and errors, API health and UI response. It
exits `0` when the API `/health` endpoint answers `200`, and `1` otherwise.

## Database access

Get the database password:

```sh
$ kubectl get secret hindsight-cnpg-cluster-app -n hindsight \
    -o jsonpath='{.data.password}' | base64 -d
```

Connect:

```sh
$ kubectl cnpg psql hindsight-cnpg-cluster -n hindsight
```

## Backup and restore

Logical backups (`pg_dump -Fc`) run nightly at 3am Paris time, upload to
Scaleway S3 (`homelab-cnpg-backups/hindsight-logical/`) with 7-day retention,
and are managed by the CronJob in `backup/cronjob-backup.yaml`.

```sh
$ mise run //apps/hindsight:list-backups                 # List backups on S3 + recent jobs
$ mise run //apps/hindsight:backup                       # Trigger an immediate backup
$ mise run //apps/hindsight:verify-backup                # Validate the latest backup (pg_restore -l)
$ mise run //apps/hindsight:verify-backup -- <file>      # Validate a specific backup file
```

Restore a backup into a temporary local ParadeDB container with pgvector and
pg_search support and an interactive `psql` session. The container is removed on
exit.

```sh
$ mise run //apps/hindsight:try-restore-backup                 # Latest backup
$ mise run //apps/hindsight:try-restore-backup -- <file>       # Specific backup file
```

## Destroy

```sh
$ mise run //apps/hindsight:destroy
```

Destroys the Hindsight application and its CNPG cluster, deletes the unmanaged
CronJob, MCP certificate and IngressRoute, and removes the Kubernetes secrets
created from Gopass. This is destructive. CNPG PVCs may survive depending on the
chart reclaim policy; remove them manually if the data must go.
