# Rustrak

[Rustrak](https://rustrak.dev/) is a self-hosted error tracker that speaks the
Sentry protocol. It runs in the `rustrak` namespace on k3s.

- UI and ingestion: <https://rustrak.sklein.internal>
- Built-in MCP server: <https://rustrak.sklein.internal/mcp>
- Internal ingress only (`traefik` class, `homelab-ca` issuer, no Authelia).
  Rustrak manages its own accounts. SDK ingestion endpoints must be reachable
  without a browser session.

## Chart choice

Upstream publishes no Helm chart. The repository `rustrak/rustrak` contains a
Docker image (`rustrak/rustrak-server`), a Docker Compose file and the
documentation, but no chart, and the `rustrak` GitHub organization has no chart
repository.

This app therefore uses a small local chart in
[`chart/`](./chart/), like [`apps/prosody/`](../prosody/).

## Configuration

- **Image**: `rustrak/rustrak-server:v0.42.0`. This tag is the SQLite image. Do
  not use the `postgres` tag: it expects a PostgreSQL database.
- **Replicas**: one, with `strategy: Recreate`. SQLite allows one writer.
- **Storage**: a 5 Gi `local-path` PVC named `rustrak-data`, mounted on
  `/data`. It holds the SQLite database, the ingest queue, source maps and
  session replays. The pod is pinned to `nuc-i7-gen11` by `nodeSelector`.
- **Environment**:
  - `PUBLIC_URL=https://rustrak.sklein.internal` (written into every DSN)
  - `SSL_PROXY=true` (TLS ends at the internal Traefik)
  - `RUSTRAK_TELEMETRY=on` (anonymous telemetry to the author)
  - `RUSTRAK_CONFIG=/etc/rustrak/rustrak.toml` (declarative bootstrap file)
  - `SESSION_SECRET_KEY` and `CREATE_SUPERUSER` from the `rustrak-secret`
    Secret
  - `DATABASE_URL` is unset, so the default SQLite database
    `sqlite:///data/rustrak.db` is used.
- **Bootstrap file**: [`chart/files/rustrak.toml`](./chart/files/rustrak.toml)
  is mounted from the `rustrak-config` ConfigMap. It declares two instance API
  tokens (`deploy` and `mcp`) through `token_file`. The token files come from
  the `rustrak-bootstrap-tokens` Secret, which `scripts/deploy.sh` creates from
  Gopass. No secret value is stored in the repository.
- **MCP server**: `scripts/deploy.sh` enables MCP with
  `PUT /api/settings/mcp` after each deploy. No dashboard click is needed.
- **Resources**: requests `25m` CPU / `128Mi` memory, memory limit `512Mi`.
  Measure after one week and update
  [`docs/agents/resource-sizing.md`](../../docs/agents/resource-sizing.md).
- **No backup**: there is no CloudNativePG cluster, no backup CronJob and no
  copy on Scaleway Object Storage. A node or disk loss loses the data.

## Keel image updates

Keel updates Rustrak patch releases while it is not managed by Flux. The `keel`
block in `values.yaml` adds these annotations to the Deployment:

- `keel.sh/policy: patch`
- `keel.sh/trigger: poll`
- `keel.sh/pollSchedule: "@every 1h"`

Rustrak is a `0.x` project. Minor releases may contain breaking changes, so
they stay manual: change the tag in `values.yaml` and deploy. Keel only moves
between patch releases in the same `Major.Minor` series, for example
`v0.42.0` to `v0.42.1`.

The image tag must be an immutable semver tag. Mutable tags such as `prod` are
not supported by the drift check.

Before `helmfile apply`, `scripts/deploy.sh` runs
`scripts/check-keel-image-drift.py`. The script blocks the deploy when the live
image is newer than the image rendered by Helmfile. When Keel has already
updated the service, update the tag in `values.yaml` to the live version and
deploy again.

To roll back, first remove the `keel` block from `values.yaml`. This removes the
Keel annotation and stops Keel from updating the service again. Then set the
old image tag and deploy. `KEEL_ALLOW_IMAGE_DRIFT=1` skips the image check when
you need to override the rendered image.

Remove the `keel` block and the check script call from `scripts/deploy.sh`
before Flux manages this Deployment. See
[`docs/agents/keel.md`](../../docs/agents/keel.md).

## Dependencies

- Internal Traefik (`mise run deploy-traefik`) and cert-manager with the
  `homelab-ca` ClusterIssuer.
- When pods in the cluster send events, add `rustrak.sklein.internal` to
  [`config/coredns/sklein_internal.override`](../../config/coredns/sklein_internal.override)
  and run `mise run deploy-coredns-custom`. The pods must also trust the
  `homelab-ca` certificate to use the HTTPS DSN.

## Secrets

Created by `scripts/create-credentials.sh` in Gopass via fnox, then injected
into Kubernetes Secrets by `scripts/deploy.sh`:

| Gopass entry | Variable | Kubernetes key | Content |
|:---|:---|:---|:---|
| `homelab/rustrak/session-secret-key` | `RUSTRAK_SESSION_SECRET_KEY` | `rustrak-secret/session-secret-key` | 64 hex characters, used as `SESSION_SECRET_KEY` |
| `homelab/rustrak/create-superuser` | `RUSTRAK_CREATE_SUPERUSER` | `rustrak-secret/create-superuser` | `email:password` for the first owner |
| `homelab/rustrak/deploy-token` | `RUSTRAK_DEPLOY_TOKEN` | `rustrak-bootstrap-tokens/deploy-token` | 40 hex characters, used by the deploy script |
| `homelab/rustrak/mcp-token` | `RUSTRAK_MCP_TOKEN` | `rustrak-bootstrap-tokens/mcp-token` | 40 hex characters, used by MCP clients |

Create them once before the first deploy:

```sh
$ mise run //apps/rustrak:create-credentials
$ mise run secrets-check
```

`create-credentials.sh` uses `RUSTRAK_ADMIN_EMAIL` from `mise.toml [env]` and
never prints secret values. Read the admin password with:

```sh
$ gopass show homelab/rustrak/create-superuser
```

`CREATE_SUPERUSER` is used only when the database has no account yet. Changing
the Gopass entry later does not change the password of the existing account.

## Deploy

```sh
$ mise run //apps/rustrak:deploy
```

The task runs `scripts/deploy.sh` through `fnox exec`. The script:

1. Checks for Keel image drift against the live Deployment.
2. Creates the namespace and the `rustrak-secret` and
   `rustrak-bootstrap-tokens` Secrets.
3. Runs `helmfile apply`.
4. Restarts the Deployment on redeploy, so Rustrak reads the current secrets
   and bootstrap tokens.
5. Waits for the Deployment to be ready. Rustrak runs its database migrations
   at startup.
6. Opens a local port-forward and enables MCP with `PUT /api/settings/mcp`.
   The call is idempotent.

After the first deploy:

1. Open <https://rustrak.sklein.internal> and sign in with the admin account.
2. Create a project and copy its DSN.
3. Check that the DSN contains `https://rustrak.sklein.internal`, not
   `0.0.0.0`.
4. Send a test event.

Projects can also be declared with `[[bootstrap.projects]]` in
[`chart/files/rustrak.toml`](./chart/files/rustrak.toml). See the
[bootstrap file documentation](https://rustrak.dev/configuration/bootstrap-file/).

Check the health endpoints:

```sh
$ curl --cacert certs/ca/ca.crt https://rustrak.sklein.internal/health
$ curl --cacert certs/ca/ca.crt https://rustrak.sklein.internal/health/ready
```

## MCP

The MCP endpoint is <https://rustrak.sklein.internal/mcp>. It uses Streamable
HTTP and expects an `Authorization: Bearer <token>` header. Use the token from
Gopass entry `homelab/rustrak/mcp-token`.

Read the token:

```sh
$ gopass show -o homelab/rustrak/mcp-token
```

Claude Code example:

```sh
$ claude mcp add --transport http rustrak https://rustrak.sklein.internal/mcp \
    --header "Authorization: Bearer $(gopass show -o homelab/rustrak/mcp-token)"
```

The bootstrap tokens act on the whole instance with every permission. To give
an assistant fewer permissions, create a limited token in **Settings → API
Tokens** instead.

To rotate the MCP token, write a new value (`openssl rand -hex 20`) to
`homelab/rustrak/mcp-token`, clear the fnox cache if needed, and run the deploy
task. The script updates the Secret and restarts the pod. The old token stops
working at the next start. The same applies to `homelab/rustrak/deploy-token`.

## Upgrade

For a patch release, Keel updates the Deployment and the next deploy is blocked
until the tag in [`values.yaml`](./values.yaml) matches the live tag.

For a minor or major release, make a copy of the SQLite database first, change
the image tag in [`values.yaml`](./values.yaml), then run the deploy task again.
The `local-path` volume has no expansion: if the PVC must grow, this needs
manual work.

## Destroy

```sh
$ mise run //apps/rustrak:destroy
```

This removes the Helm release, the `rustrak-data` PVC, the Secrets and the
ConfigMap. All events, issues, source maps and replays are lost. The Gopass
entries remain.
