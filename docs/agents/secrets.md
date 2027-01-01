# Secrets: Gopass and Fnox

Gopass stores the secret values. Fnox declares which Gopass entry each
environment variable reads, and injects the values into a command.

No plaintext `.secret` file is loaded. The old `.secret.tpl` template is gone.
Delete the local `.secret` file after the validation pass.

## Layout

There is one `fnox.toml` at the repository root for infrastructure secrets, and
one `fnox.toml` per application or host provisioning directory:

```text
fnox.toml
apps/desktop/fnox.toml
apps/authelia/fnox.toml
apps/searxng/fnox.toml
apps/forgejo/fnox.toml
apps/forgejo/runner/fnox.toml
apps/crowdsec/fnox.toml
apps/invidious/fnox.toml
apps/the-artifact/fnox.toml
apps/nextcloud/fnox.toml
apps/kaneo/fnox.toml
apps/maddy/fnox.toml
apps/toggl-pg-mirror/fnox.toml
databases/memex/fnox.toml
incus-server1/fnox.toml
openwrt-ap/fnox.toml
playground/fnox.toml
playground/sveltekit-ssr-skeleton/fnox.toml
```

Each app or host file sets `root = true`. Fnox stops the parent search at that
directory, so the task does not resolve the infrastructure secrets declared in
the root file. The file repeats the common header and declares the shared
secrets it really uses.

A shared secret is a reference to the same Gopass entry in several files. The
values remain in Gopass; rotating an entry is visible to every file that points
to it.

## Common settings

Every `fnox.toml` uses the same header:

```toml
root = true
if_missing = "error"
env = "exec"
redact_exec = true

[daemon]
enabled = true

[providers.gopass]
type = "gopass"
```

- `if_missing = "error"` fails the task when a Gopass entry is missing. It never
  injects an empty value.
- `env = "exec"` keeps secrets out of the interactive shell. The devbox
  `.zshrc` runs `fnox activate`; without this setting, entering the repository
  would load every secret into the shell.
- `redact_exec = true` replaces secret values with `[REDACTED]` in piped output.
  It does not filter a terminal and does not catch transformed values.
- The daemon caches resolved values in memory. It is shared by all the app
  configurations.

## Daily commands

Run an application task:

```bash
$ mise run //apps/searxng:deploy
```

Run a root task:

```bash
$ mise run deploy-grafana
```

Run an ad-hoc command with a scoped secret:

```bash
$ fnox exec --only GRAFANA_ADMIN_PASSWORD -- sh -c 'echo "$GRAFANA_ADMIN_PASSWORD" | wc -c'
```

Read one value and write it to a private file:

```bash
$ umask 077
$ fnox get K3S_KUBECONFIG > k3s.kubeconfig
```

Check every configuration:

```bash
$ mise run secrets-check
```

List the secrets of the current directory without printing values:

```bash
$ fnox list
```

`fnox check --all --strict` always re-reads from Gopass. It is the preflight to
run before a deployment session.

## Adding a secret

1. Create the Gopass entry.

   ```bash
   $ openssl rand -hex 32 | gopass insert -f homelab/my-app/api-key
   ```

2. Declare it in the right `fnox.toml`.

   ```toml
   [secrets]
   MY_APP_API_KEY = { provider = "gopass", value = "homelab/my-app/api-key" }
   ```

3. Use the variable in the script. The task must run through `fnox exec`.

4. Run `mise run secrets-check`.

Fnox can also write an entry:

```bash
$ openssl rand -hex 32 | fnox set MY_APP_API_KEY --provider gopass --key-name homelab/my-app/api-key
```

`fnox set` updates the declaration and writes the value to Gopass. Use it in a
credential-creation task, not in a deploy task.

## Rotating a secret

1. Update the value in Gopass, with `gopass insert` or `fnox set`.

2. Clear the daemon cache for that key.

   ```bash
   $ fnox daemon clear MY_APP_API_KEY
   ```

3. Re-run the deploy task that creates the Kubernetes Secret.

4. Restart the workload if it does not watch the Secret. For example:

   ```bash
   $ kubectl -n corpus-stephane-klein-info rollout restart deploy/corpus
   ```

The daemon does not know when a value changes in Gopass. Without `fnox daemon
clear` or `fnox exec --refresh KEY`, it can serve the previous value until it
restarts or the cache expires.

## Creating credentials

A new machine needs the Gopass entries before the deploy tasks can run. On a
fresh install, `secrets-check` reports the entries that the credential-creation
tasks have not created yet: the CrowdSec bouncer keys, the desktop VNC and RDP
passwords, the Forgejo registry token, the runner secret and UUID, and the
Maddy mailbox passwords. That is expected.

Run the one-shot credential-creation tasks:

```bash
$ mise run //apps/crowdsec:create-credentials
$ mise run //apps/desktop:create-credentials
$ mise run //apps/kaneo:create-credentials
$ mise run //apps/forgejo:container-registry-token
$ mise run //apps/forgejo/runner:register-runner
$ mise run //apps/maddy:create-credentials
```

`apps/crowdsec:create-credentials` applies the CrowdSec Helmfile, waits for the
LAPI, and registers the blocklist machine, the exporter machine, and the Traefik
bouncer. Run it before `//apps/crowdsec:deploy`.

`//apps/desktop:create-credentials` generates the VNC password (8 characters)
and the RDP password in Gopass. Run it before `//apps/desktop:apply`.

`//apps/forgejo:container-registry-token` and
`//apps/forgejo/runner:register-runner` need a running Forgejo. Run them after
`//apps/forgejo:deploy`.

`//apps/maddy:create-credentials` generates the IMAP passwords for
`simone@mail.stephane-klein.info`, `wilson@mail.stephane-klein.info` and
`oscar@mail.stephane-klein.info` in Gopass. Run it before
`//apps/maddy:deploy`. Each local MCP client uses the password of its mailbox.

Then run `mise run secrets-check` again. It should pass everywhere.

The k3s token and kubeconfig are created by:

```bash
$ mise run generate-k3s-token
$ mise run deploy-k3s
```

`deploy-k3s` stores the kubeconfig in Gopass under `homelab/k3s.kubeconfig`.
`mise run install-local-kubeconfig` writes a local copy with mode 0600.

## Kubeconfig

The devbox provides a global `KUBECONFIG` that already contains the homelab
cluster. The repository does not override it and does not declare a
`KUBECONFIG` secret: a secret with that name would resolve from the existing
environment variable instead of Gopass.

`K3S_KUBECONFIG` is the Gopass backup. It is declared with `env = false` and
read explicitly with `fnox get K3S_KUBECONFIG`.

## Inventory

### Root `fnox.toml`

| Variable | Gopass entry |
|:---|:---|
| `NUC_I3_GEN5_STEPHANE_PASSWORD` | `nuc-i3-gen5.homelab.stephane-klein.info/stephane/password` |
| `NUC_I7_GEN11_STEPHANE_PASSWORD` | `nuc-i7-gen11.homelab.stephane-klein.info/stephane/password` |
| `NUC_I7_GEN11_LUKS_PASSPHRASE` | `nuc-i7-gen11.homelab.stephane-klein.info/luks/passphrase` |
| `NB_PAT` | `netbird/apikey` |
| `SCW_ACCESS_KEY` | `homelab/scaleway/SCW_ACCESS_KEY` |
| `SCW_SECRET_KEY` | `homelab/scaleway/SCW_SECRET_KEY` |
| `SCW_DEFAULT_ORGANIZATION_ID` | `homelab/scaleway/SCW_DEFAULT_ORGANIZATION_ID` |
| `SCW_DEFAULT_PROJECT_ID` | `homelab/scaleway/SCW_DEFAULT_PROJECT_ID` |
| `K3S_TOKEN` | `homelab/k3s_token` |
| `K3S_KUBECONFIG` | `homelab/k3s.kubeconfig` |
| `HOMELAB_CA_CERT` | `homelab/certs/ca/ca.crt` |
| `HOMELAB_CA_KEY` | `homelab/certs/ca/ca.key` |
| `CLOUDFLARE_API_TOKEN` | `homelab/cloudflare/stephane-klein.info/api-token` |
| `GRAFANA_ADMIN_PASSWORD` | `homelab/grafana/admin/password` |
| `CNPG_BACKUPS_ACCESS_KEY` | `homelab/scaleway/CNPG_BACKUPS_ACCESS_KEY` |
| `CNPG_BACKUPS_SECRET_KEY` | `homelab/scaleway/CNPG_BACKUPS_SECRET_KEY` |
| `FORGEJO_CONTAINER_REGISTRY_TOKEN` | `homelab/forgejo/container-registry-token` |
| `CROWDSEC_BOUNCER_KEY` | `homelab/crowdsec/bouncer-key` |

### Application and host files

| File | Variables |
|:---|:---|
| `apps/desktop/fnox.toml` | `HOMELAB_CA_CERT`, `HOMELAB_CA_KEY`, `NETBIRD_SETUP_KEY`, `RDP_PASSWORD`, `VNC_PASSWORD` |
| `apps/authelia/fnox.toml` | `AUTHELIA_PASSWORD`, `AUTHELIA_SARAH_PASSWORD`, `AUTHELIA_SMTP_PASSWORD`, `AUTHELIA_OIDC_HMAC_SECRET`, `AUTHELIA_JWKS_PRIVATE_KEY` |
| `apps/actual-budget/fnox.toml` | `ACTUAL_OIDC_CLIENT_SECRET`, `ACTUAL_BUDGET_RESTIC_PASSWORD`, `CNPG_BACKUPS_ACCESS_KEY`, `CNPG_BACKUPS_SECRET_KEY` |
| `apps/actual-budget-mcp/fnox.toml` | `ACTUAL_MCP_API_KEY`, `ACTUAL_MCP_READ_TOKEN`, `ACTUAL_MCP_WRITE_TOKEN` |
| `apps/meerkat/fnox.toml` | `MEERKAT_JWT_SECRET_KEY`, `MEERKAT_ENCRYPTION_KEY`, `MEERKAT_ADMIN_PASSWORD`, `MEERKAT_SMTP_PASSWORD`, `MEERKAT_RESTIC_PASSWORD`, `MEERKAT_MCP_TOKEN`, `CNPG_BACKUPS_ACCESS_KEY`, `CNPG_BACKUPS_SECRET_KEY` |
| `apps/searxng/fnox.toml` | `SEARXNG_SECRET_KEY` |
| `apps/kaneo/fnox.toml` | `KANEO_AUTH_SECRET`, `KANEO_DB_PASSWORD`, `KANEO_ADMIN_PASSWORD`, `KANEO_SMTP_PASSWORD` |
| `apps/forgejo/fnox.toml` | `FORGEJO_ADMIN_USERNAME`, `FORGEJO_ADMIN_PASSWORD`, `FORGEJO_CONTAINER_REGISTRY_TOKEN`, `CNPG_BACKUPS_ACCESS_KEY`, `CNPG_BACKUPS_SECRET_KEY` |
| `apps/forgejo/runner/fnox.toml` | `FORGEJO_RUNNER_SECRET`, `FORGEJO_RUNNER_UUID`, `NETBIRD_SETUP_KEY`, `HOMELAB_CA_CERT`, `INCUS_IMAGES_SCW_ACCESS_KEY`, `INCUS_IMAGES_SCW_SECRET_KEY` |
| `apps/crowdsec/fnox.toml` | `CROWDSEC_BLOCKLIST_BOUNCER_KEY`, `CROWDSEC_BLOCKLIST_MACHINE_PASSWORD`, `CROWDSEC_EXPORTER_MACHINE_PASSWORD`, `CROWDSEC_BOUNCER_KEY` |
| `apps/invidious/fnox.toml` | `INVIDIOUS_HMAC_KEY`, `INVIDIOUS_COMPANION_KEY`, `INVIDIOUS_USER_PASSWORD` |
| `apps/the-artifact/fnox.toml` | `ARTIFACT_S3_ACCESS_KEY`, `ARTIFACT_S3_SECRET_KEY`, `ARTIFACT_ENCRYPTION_KEY`, `ARTIFACT_SETUP_CODE`, `ARTIFACT_SMTP_PASSWORD`, `CNPG_BACKUPS_ACCESS_KEY`, `CNPG_BACKUPS_SECRET_KEY` |
| `apps/nextcloud/fnox.toml` | `NEXTCLOUD_ADMIN_USERNAME`, `NEXTCLOUD_ADMIN_PASSWORD`, `NEXTCLOUD_REDIS_PASSWORD`, `NEXTCLOUD_SMTP_PASSWORD`, `NEXTCLOUD_RESTIC_PASSWORD`, `CNPG_BACKUPS_ACCESS_KEY`, `CNPG_BACKUPS_SECRET_KEY` |
| `apps/hindsight/fnox.toml` | `HINDSIGHT_LLM_API_KEY`, `HINDSIGHT_MCP_TOKEN`, `HINDSIGHT_API_EMBEDDINGS_OPENAI_API_KEY`, `CNPG_BACKUPS_ACCESS_KEY`, `CNPG_BACKUPS_SECRET_KEY` |
| `apps/maddy/fnox.toml` | `MADDY_SIMONE_PASSWORD`, `MADDY_WILSON_PASSWORD`, `MADDY_OSCAR_PASSWORD`, `MADDY_TEST_FASTMAIL_SMTP_PASSWORD` |
| `apps/sklein.xyz/prod/fnox.toml` | `GOATCOUNTER_PASSWORD`, `CNPG_BACKUPS_ACCESS_KEY`, `CNPG_BACKUPS_SECRET_KEY`, `FORGEJO_CONTAINER_REGISTRY_TOKEN` |
| `apps/toggl-pg-mirror/fnox.toml` | `TOGGL_API_TOKEN`, `TOGGL_ADMIN_TOKEN`, `TOGGL_SMTP_PASSWORD`, `TOGGL_USERS_JSON`, `MCP_READER_POSTGRES_PASSWORD` |
| `databases/memex/fnox.toml` | `MCP_READER_POSTGRES_PASSWORD`, `CNPG_BACKUPS_ACCESS_KEY`, `CNPG_BACKUPS_SECRET_KEY` |
| `incus-server1/fnox.toml` | `INCUS_SERVER1_STEPHANE_PASSWORD`, `INCUS_SERVER1_WIFI_PSK`, `INCUS_SERVER1_INCUS_CLIENT_CERT` |
| `openwrt-ap/fnox.toml` | `OPENWRT_ROOT_PASSWORD`, `OPENWRT_WIFI_PSK`, `OPENWRT_WIFI_PSK_2G` |
| `playground/fnox.toml` | `CNPG_BACKUPS_ACCESS_KEY`, `CNPG_BACKUPS_SECRET_KEY` |
| `playground/sveltekit-ssr-skeleton/fnox.toml` | `SVELTEKIT_AUTHELIA_CLIENT_SECRET`, `SVELTEKIT_ADMIN_TOKEN`, `SVELTEKIT_SMTP_PASSWORD` |

`OPENWRT_WIFI_PSK` and `OPENWRT_WIFI_PSK_2G` read the same Gopass entry
(`homelab/wifi/stephane-klein.info_5G/password`), because both SSIDs use the
same passphrase.

`INCUS_SERVER1_INCUS_CLIENT_KEY` is intentionally not declared in Fnox. It stays
in Gopass and is used only by the workstation to configure the Incus client, not
by the ISO build.

## Troubleshooting

### A Gopass entry cannot be decrypted

Unlock the GPG or age key with a direct Gopass command:

```bash
$ gopass show homelab/k3s_token > /dev/null
```

Then retry. In a headless session, make sure `GPG_TTY` is set.

### Fnox reports a missing secret

The message names the variable. Check the path in the app `fnox.toml`:

```bash
$ gopass ls --flat | grep <entry>
```

`fnox check --all --strict` reports every missing entry without printing values.

### A rotated value is not used

Clear the daemon cache:

```bash
$ fnox daemon clear <KEY>
```

### A task sees an old value from the shell

During the migration, a shell that was opened before the change can still have
the old `.secret` variables. Open a new shell, or run the task through `mise
run`, which starts from the current environment.

## Related documents

- [ADR 002 — Fnox with Gopass for secrets](../decisions/2026-11_002-fnox-gopass-secrets.md)
- [Per-application Helmfile directories](helmfile-apps.md)
