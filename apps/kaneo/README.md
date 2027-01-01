# Kaneo

[Kaneo](https://kaneo.app/) is a self-hosted project management and Kanban
application with a built-in MCP server. It runs in the `kaneo` namespace on
k3s.

- UI: <https://kaneo.sklein.internal>
- MCP: <https://kaneo.sklein.internal/api/mcp>
- Namespace: `kaneo`
- Node: `nuc-i7-gen11.homelab.stephane-klein.info`
- Internal ingress only (`traefik` class, `homelab-ca` issuer, no Authelia
  ForwardAuth)
- Database: CloudNativePG cluster `kaneo-cluster` (PostgreSQL 18) on a
  `local-path` PVC
- Email: Fastmail SMTP, same account and sender as Meerkat CRM
- Backup: **none** for now, this is an evaluation deployment compared with
  Nextcloud Deck

## Layout

Everything lives in this one self-contained directory (ADR 001 pattern), the
database included:

- `helmfile.yaml` — two releases, applied in order:
  1. `kaneo-cluster` — CNPG PostgreSQL 18 cluster (`cnpg/cluster` chart,
     version `0.7.0`). Helm release name `kaneo-cluster` → Cluster CR
     `kaneo-cluster`, services `kaneo-cluster-rw/ro/r`.
  2. `kaneo` — the official Kaneo chart (`oci://ghcr.io/usekaneo/charts/kaneo`,
     version `2.53.0`), with the image `ghcr.io/usekaneo/kaneo:2.53.0` pinned
     in `values.yaml`.
- `values.yaml` — single values file shared by both releases (each chart
  ignores the keys of the other).
- `scripts/` — create-credentials, deploy, bootstrap, destroy, diff,
  enter-in-postgres.
- `fnox.toml` — Gopass references for the app secrets.
- `mise.toml` — tasks `create-credentials`, `deploy`, `bootstrap`, `diff`,
  `destroy`, `enter-in-postgres`.

## Evaluation

Kaneo is under evaluation alongside Nextcloud Deck, which is already deployed
in Nextcloud (see [`apps/nextcloud/README.md`](../nextcloud/README.md) and
[`apps/nextcloud-mcp/`](../nextcloud-mcp/)). During this phase:

- no backup is configured; the data is disposable;
- registration stays open only long enough for `scripts/bootstrap.sh` to create
  the first account, then it is closed;
- both tools can run side by side: Deck lives in Nextcloud, while Kaneo uses
  the `kaneo` namespace and host `kaneo.sklein.internal`.

After the evaluation:

- **Keep Kaneo**: add CloudNativePG S3 backups (a `backups:` block in
  `values.yaml` and the `kaneo-cluster-backup-s3-creds` Secret in
  `scripts/deploy.sh`), measure resources after one week and update
  `docs/agents/resource-sizing.md`.
- **Drop Kaneo**: run `mise run //apps/kaneo:destroy` (destructive, there is
  no backup to restore), remove `apps/kaneo/`, and remove its references from
  `README.md`, `databases/README.md` and `docs/agents/secrets.md`.

## Configuration

- **Image**: `ghcr.io/usekaneo/kaneo:2.53.0`, one container on port `5173`
  (web app and API combined), one replica. Redis is not needed for a single
  replica.
- **Ingress**: `kaneo.sklein.internal` through the internal Traefik, TLS
  certificate from `homelab-ca` in the `kaneo-tls` Secret. The Netbird DNS
  wildcard `*.sklein.internal` already resolves this name.
- **No ForwardAuth Authelia**: Kaneo manages its own accounts. The API and the
  built-in MCP endpoint use OAuth 2.1 and device authorization, which need
  direct access without a browser SSO session. This matches Meerkat CRM and
  Forgejo.
- **Database**: external PostgreSQL through the CloudNativePG cluster. The
  chart's bundled PostgreSQL is disabled (`postgresql.enabled: false`). The
  CNPG owner secret is `kaneo-db-creds` (`initdb.secret`). Kaneo reads its
  connection URI from the `postgres_uri` key of `kaneo-secrets`.
- **Trusted proxies**: `TRUSTED_PROXIES=10.42.0.0/16,10.43.0.0/16` because the
  internal Traefik is the only proxy in front of Kaneo and VPN clients never
  reach the pod directly.
- **Registration**: `disableRegistration: false` for the first deploy, so the
  administrator account can be created. Set it to `true` afterwards and
  redeploy.
- **SMTP**: `smtp.fastmail.com:465` with TLS, user
  `stephane_klein@fastmail.com`, sender `contact@stephane-klein.info`.
  `disableEmailOtpSignIn: true` keeps email/password sign-in while SMTP still
  sends invitations and password resets. The default email assets URL points
  to `https://kaneo.sklein.internal/email`, so email images do not load
  outside the VPN. Set `KANEO_EMAIL_ASSETS_URL` later if this matters.
- **No object storage in v1**: task attachments need an S3-compatible
  storage. `S3_*` variables can be added later with RustFS or Scaleway.
- **Resources**: initial values only; measure after one week and update
  `docs/agents/resource-sizing.md`.

## Secrets

| Gopass entry | Variable Fnox | Kubernetes key | Content |
|:---|:---|:---|:---|
| `homelab/kaneo/auth-secret` | `KANEO_AUTH_SECRET` | `kaneo-secrets/auth-secret` | Better Auth secret, 64 hex chars |
| `homelab/kaneo/db-password` | `KANEO_DB_PASSWORD` | `kaneo-db-creds/password` and `kaneo-secrets/postgres_uri` | Password of the `kaneo` PostgreSQL role, hex |
| `homelab/kaneo/admin-password` | `KANEO_ADMIN_PASSWORD` | not stored in Kubernetes | Password of the administrator account `stephane`, used by bootstrap |
| `fastmail.com/kaneo/smtp` | `KANEO_SMTP_PASSWORD` | `kaneo-secrets/smtp-password` | Fastmail app password for SMTP |

`scripts/create-credentials.sh` creates the missing generated entries. It
requires `fastmail.com/kaneo/smtp` to exist already; create it manually in
Fastmail and store it in Gopass before the first deploy. `scripts/deploy.sh`
creates the `kaneo-db-creds` and `kaneo-secrets` Secrets and applies the
Helmfile. These Secrets are not part of the Helm release. On later deploys,
the script restarts the Kaneo Deployment so it reads their current values.

## Deploy

Prerequisites deployed elsewhere:

- CloudNativePG operator (`cnpg-system` namespace, `mise run deploy-cnpg`).
- `cert-manager` and the `homelab-ca` ClusterIssuer.
- Internal Traefik (`traefik` ingress class) and Netbird DNS.
- Gopass entries above.

```sh
$ mise run //apps/kaneo:create-credentials
$ mise run secrets-check
$ mise run //apps/kaneo:deploy
$ mise run //apps/kaneo:bootstrap
```

The deploy script ensures the `kaneo` namespace, creates the Secrets, runs
`helmfile apply` (CNPG first, then Kaneo), waits for the CNPG cluster and the
Kaneo Deployment, and reports the URLs.

The bootstrap script creates the administrator account and the first
workspace through the Kaneo HTTP API. It signs up `stephane`
(`contact@stephane-klein.info`) using `/api/auth/sign-up/email` with
`Origin: https://kaneo.sklein.internal`. The first account of a new instance
becomes the instance administrator and is not held back by email verification.
Then it creates the workspace `Stéphane Klein` (slug `stephane-klein`) through
`/api/auth/organization/create`. The script is idempotent: on later runs it
signs in with the existing account and skips workspace creation when a
workspace exists. The account name, email, workspace name and slug are set in
`mise.toml` `[env]`. The password is read from Gopass and never printed.

Check the health endpoint:

```sh
$ curl --cacert certs/ca/ca.crt https://kaneo.sklein.internal/api/health
```

## Closing registration

The bootstrap script needs `kaneo.env.disableRegistration` to stay `false` for
the first deploy. After the account exists:

1. Set `kaneo.env.disableRegistration` to `true` in `values.yaml`.
2. Run `mise run //apps/kaneo:deploy` again.

## MCP

Kaneo exposes a Streamable HTTP MCP endpoint at
<https://kaneo.sklein.internal/api/mcp>. It uses OAuth 2.1 with PKCE: the
client is redirected to Kaneo to sign in and approve the MCP client. The
stdio alternative `npx -y @kaneo/mcp` uses device authorization with the same
approval. Both expose the same tools for workspaces, projects, tasks, custom
fields, comments, labels and relations.

This app does not modify the workstation OpenCode configuration. Point the
MCP client at the URL, or run `npx -y @kaneo/mcp` for a stdio client, and
check that the Kaneo tools appear.

## Database operations

```sh
$ mise run //apps/kaneo:enter-in-postgres
$ kubectl cnpg status kaneo-cluster -n kaneo
```

## Data and backups

There is **no backup** for now. All Kaneo data lives in the CloudNativePG PVC
on `nuc-i7-gen11`. Losing that node disk, deleting the PVC, or running the
destroy task loses the data. This is accepted because the instance is an
evaluation deployment.

To add backups later, add a `backups:` block in `values.yaml`, create the
`kaneo-cluster-backup-s3-creds` Secret in `scripts/deploy.sh`, and add a
nightly `scheduledBackups` entry, as in `apps/forgejo/values.yaml`.

## Destroy

```sh
$ mise run //apps/kaneo:destroy
```

This runs `helmfile destroy` for both releases and is destructive. Confirm
first that the data is disposable.
