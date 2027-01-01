# Meerkat CRM

[Meerkat CRM](https://meerkat-crm.com/) is a self-hosted personal CRM. It runs
in the `meerkat` namespace on k3s.

- UI: <https://crm.sklein.internal>
- Account: `stephane` (`contact@stephane-klein.info`), administrator
- MCP: <https://crm.sklein.internal/api/v1/mcp>
- MCP full tool set: <https://crm.sklein.internal/api/v1/mcp/full>
- CardDAV: <https://crm.sklein.internal/carddav/>
- Namespace: `meerkat`
- Node: `nuc-i7-gen11.homelab.stephane-klein.info`
- Internal ingress only (`traefik` class, `homelab-ca` issuer, no Authelia ForwardAuth)
- Storage: SQLite database, photos and local backup archives on the `meerkat-data` PVC
- Off-site backup: daily restic snapshot to Scaleway Object Storage

## Chart choice

Upstream publishes a Docker image, a Compose file and documentation. It does not
publish an official Helm chart. The community chart at `stone/helm-charts` is
maintained by a third party. This app therefore uses a small local chart in
[`chart/`](./chart/), like [`apps/rustrak/`](../rustrak/).

## Configuration

- **Image**: `ghcr.io/meerkatcrm/meerkat-crm:2.0.1`, one container on port `8080`.
- **Replicas**: one, with `strategy: Recreate`. SQLite allows one writer.
- **Storage**: a 5 Gi `local-path` PVC named `meerkat-data`, mounted on `/data`.
  It holds:
  - `SQLITE_DB_PATH=/data/meerkat.db`
  - `PROFILE_PHOTO_DIR=/data/photos`
  - `BACKUP_DIR=/data/backups`
  - the `pre-upgrade/` copies that Meerkat writes before migrations.
- **Security**: the container runs as uid/gid 1001. An init container fixes the
  ownership of a new local-path volume before Meerkat starts.
- **Probes**: HTTP `GET /health` on port `8080`.
- **Proxy settings**: `FRONTEND_URL=https://crm.sklein.internal`,
  `COOKIE_SECURE=true` and `TRUSTED_PROXIES=10.42.0.0/16,10.43.0.0/16`.
  Meerkat sets its own security headers. The ingress does not add others.
- **Registration**: `DISABLE_REGISTRATION=true` after the `stephane` account is
  created by `scripts/bootstrap.sh`.
- **CardDAV**: `CARDDAV_ENABLED=true`.
- **SMTP**: Fastmail SMTP with TLS on port `465`. The password is stored in
  Gopass at `homelab/meerkat/smtp-password`. Reminders use the `Europe/Paris`
  timezone and are sent at `08:00`.
- **Metrics**: `METRICS_ENABLED=true` and `METRICS_ADDR=:8081`. The Service
  exposes port `8081` as `metrics`. The Ingress targets only port `8080`, so
  `/metrics` is not reachable through `crm.sklein.internal`. There is no token:
  only pods in the cluster can reach the metrics port.
- **No ForwardAuth**: Meerkat manages its own accounts. The API, MCP, CardDAV
  clients and webhooks need direct access without a browser session.

## Account and MCP

The `stephane` account is the first account and becomes administrator.

1. Run `mise run //apps/meerkat:create-credentials` before the first deploy.
2. For the first deploy, set `env.disableRegistration` to `"false"` in
   `values.yaml` and deploy.
3. Run `mise run //apps/meerkat:bootstrap`. The script:
   - opens a port-forward to the Service;
   - registers `stephane` with the email `contact@stephane-klein.info` and the
     password from Gopass;
   - logs in to get a session cookie;
   - calls `PATCH /api/v1/users/mcp` with `{"mcp_enabled": true}`. This endpoint
     accepts a browser session and refuses API tokens;
   - creates an API token named `opencode` if no token is in Gopass and stores
     it under `homelab/meerkat/mcp-token`.
4. Set `env.disableRegistration` back to `"true"` in `values.yaml` and deploy
   again.

The MCP endpoint uses the API token as a Bearer token. The token has full
access to the REST API of the account, including delete operations. Give it
only to a trusted assistant.

The token is not added to `~/.config/opencode/opencode.jsonc` by this app.
Read it with:

```sh
$ gopass show -o homelab/meerkat/mcp-token
```

Example client command:

```sh
$ claude mcp add --transport http meerkat \
    https://crm.sklein.internal/api/v1/mcp \
    --header "Authorization: Bearer $(gopass show -o homelab/meerkat/mcp-token)"
```

## CardDAV

The built-in CardDAV server is enabled. Use the Meerkat username or email with
the account password, or with an API token from **Settings → Integrations**.

- iOS: set the server to `crm.sklein.internal`; iOS finds
  `/.well-known/carddav`.
- DAVx⁵: use the base URL `https://crm.sklein.internal/carddav/`.

Phones must trust the `homelab-ca` certificate.

Meerkat can also connect to another CardDAV server as a client from
**Settings → Integrations → Contact Sync**. Leave `BLOCK_PRIVATE_URLS` unset
so a later sync can reach an internal server such as Nextcloud.

## SMTP

Reminders, password resets and invitation emails use Fastmail SMTP:

- host: `smtp.fastmail.com`
- port: `465`
- implicit TLS: `SMTP_USE_TLS=true`
- username: `stephane_klein@fastmail.com`
- sender: `contact@stephane-klein.info`

## Metrics

Meerkat serves Prometheus metrics on port `8081` at `/metrics`. vmagent scrapes
the `metrics` port of the `meerkat` Service through the `meerkat` job in
[`config/exporters/values.yaml`](../../config/exporters/values.yaml).

Useful metrics:

- `meerkat_http_requests_total{method,route,status}`
- `meerkat_http_request_duration_seconds`
- `meerkat_job_last_success_timestamp_seconds{job}`
- `meerkat_job_runs_total{job,result}`
- `meerkat_emails_total{result}`
- `meerkat_outbox_pending{kind}` and `meerkat_outbox_dead{kind}`
- `meerkat_webhook_deliveries_total{result}`

Deploy the updated vmagent configuration with `mise run deploy-exporters`.

## Keel image updates

Keel updates Meerkat patch releases while it is not managed by Flux. The
`keel` block in `values.yaml` adds these annotations to the Deployment:

- `keel.sh/policy: patch`
- `keel.sh/trigger: poll`
- `keel.sh/pollSchedule: "@every 1h"`

Meerkat is at version 2.x. Minor and major releases stay manual. Before
`helmfile apply`, `scripts/deploy.sh` runs
`scripts/check-keel-image-drift.py`. When Keel has already updated the pod,
update the tag in `values.yaml` to the live version and deploy again.

To roll back, remove the `keel` block from `values.yaml` first, set the old
image tag and deploy. `KEEL_ALLOW_IMAGE_DRIFT=1` skips the image check when
you need to override the rendered image.

Remove the `keel` block and the check script call from `scripts/deploy.sh`
before Flux manages this Deployment. See
[`docs/agents/keel.md`](../../docs/agents/keel.md).

## Backup

Meerkat writes its own archive every day at 02:30 Europe/Paris into
`/data/backups`. Each archive holds `meerkat.db` and `photos/`. Meerkat keeps
the 7 most recent archives.

The `meerkat-backup` CronJob runs at 03:30 Europe/Paris on `nuc-i7-gen11`. It:

1. checks that `/data/backups` contains an archive newer than 26 hours;
2. creates or opens the restic repository at
   `s3://homelab-meerkat-backups/restic`;
3. uploads `/data/backups` with restic;
4. keeps 7 daily, 4 weekly and 3 monthly snapshots.

The bucket `homelab-meerkat-backups` is declared in
[`scaleway-buckets.tf`](../../scaleway-buckets.tf). The job reuses the
`CNPG_BACKUPS_*` Scaleway credentials.

```sh
$ mise run //apps/meerkat:backup
$ mise run //apps/meerkat:list-backups
$ mise run //apps/meerkat:verify-backup
```

`verify-backup` runs `restic check`, restores the latest snapshot to a
temporary directory and checks that the newest archive contains `meerkat.db`.
Meerkat adds `photos/` to the archive only when photos exist.

### Restore

The restore needs both the restic password
(`homelab/meerkat/restic/password`) and `ENCRYPTION_KEY`
(`homelab/meerkat/encryption-key`). They are not in the backup archives.

1. Stop Meerkat:
   `kubectl -n meerkat scale deployment/meerkat --replicas=0`
2. Restore the latest restic snapshot into a temporary directory.
3. Extract the newest `meerkat-backup-*.tar.gz` into `/data` on the PVC.
4. Remove `/data/meerkat.db-wal` and `/data/meerkat.db-shm`.
5. Scale Meerkat back to one replica.

Meerkat checks `ENCRYPTION_KEY` at startup. A backup alone cannot decrypt the
CardDAV and calendar passwords stored in the database.

## Dependencies

- Internal Traefik and cert-manager with the `homelab-ca` ClusterIssuer.
- Netbird DNS wildcard `*.sklein.internal`.
- Fastmail SMTP and the Gopass entry `homelab/meerkat/smtp-password`.
- Scaleway Object Storage bucket `homelab-meerkat-backups`.
- vmagent in the `monitoring` namespace for metrics.

## Secrets

| Gopass entry | Variable | Kubernetes key | Content |
|:---|:---|:---|:---|
| `homelab/meerkat/jwt-secret-key` | `MEERKAT_JWT_SECRET_KEY` | `meerkat-secrets/jwt-secret-key` | JWT signing key, at least 32 characters |
| `homelab/meerkat/encryption-key` | `MEERKAT_ENCRYPTION_KEY` | `meerkat-secrets/encryption-key` | Base64 for 32 bytes; encrypts stored CardDAV and calendar passwords |
| `homelab/meerkat/smtp-password` | `MEERKAT_SMTP_PASSWORD` | `meerkat-secrets/smtp-password` | Fastmail app password |
| `homelab/meerkat/admin-password` | `MEERKAT_ADMIN_PASSWORD` | not stored in Kubernetes | Password of the `stephane` account, used by bootstrap |
| `homelab/meerkat/restic/password` | `MEERKAT_RESTIC_PASSWORD` | `meerkat-restic/restic-password` | Restic repository password |
| `homelab/meerkat/mcp-token` | `MEERKAT_MCP_TOKEN` | not stored in Kubernetes | API token for MCP clients |
| `homelab/scaleway/CNPG_BACKUPS_ACCESS_KEY` | `CNPG_BACKUPS_ACCESS_KEY` | `meerkat-backup-s3-creds/ACCESS_KEY_ID` | Scaleway S3 access key |
| `homelab/scaleway/CNPG_BACKUPS_SECRET_KEY` | `CNPG_BACKUPS_SECRET_KEY` | `meerkat-backup-s3-creds/ACCESS_SECRET_KEY` | Scaleway S3 secret key |

`scripts/create-credentials.sh` creates the missing generated entries. It
requires `homelab/meerkat/smtp-password` to exist. `scripts/deploy.sh` creates
the `meerkat-secrets`, `meerkat-restic` and `meerkat-backup-s3-creds` Secrets
and applies the backup CronJob. These resources are not part of the Helm
release.

## Deploy

```sh
$ mise run //apps/meerkat:create-credentials
$ mise run secrets-check
$ mise run //apps/meerkat:deploy
$ mise run //apps/meerkat:bootstrap
```

Then set `env.disableRegistration` to `"true"` in `values.yaml` and run
`mise run //apps/meerkat:deploy` again.

Check the health endpoint:

```sh
$ curl --cacert certs/ca/ca.crt https://crm.sklein.internal/health
```

`mise run //apps/meerkat:diff` shows drift.
`mise run //apps/meerkat:destroy` removes the release and the PVC. The
Scaleway bucket and its snapshots are kept.
