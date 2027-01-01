# Maddy

Maddy receives forwarded mail for three mailboxes:
`simone@mail.stephane-klein.info`, `wilson@mail.stephane-klein.info` and
`oscar@mail.stephane-klein.info`. Each mailbox has its own local read-only IMAP
MCP server. The source mailboxes stay in Fastmail and Gmail; they forward
copies to these addresses.

- SMTP: port 25 at `mail.stephane-klein.info`
- IMAP: `mail.sklein.internal:443` through internal Traefik ingress and Netbird
- Namespace: `mail`
- Node: `nuc-i7-gen11`

## Design choices

- Maddy runs as one process with SQLite and a filesystem message store. There
  is no separate database, Redis, web UI, antivirus or antispam.
- Only `simone@mail.stephane-klein.info`, `wilson@mail.stephane-klein.info`
  and `oscar@mail.stephane-klein.info` are accepted. Unknown recipients are
  rejected, and no catch-all exists.
- Maddy has no submission endpoint and no remote target. It cannot send mail
  or relay mail for another domain.
- The SMTP endpoint has no SPF, DKIM or DMARC rejection checks. Forwarding
  often breaks SPF, and the source mailboxes already filter mail.
- IMAP is never exposed publicly. MCP clients connect to `mail.sklein.internal`
  on the Netbird VPN through the internal Traefik ingress, with a `homelab-ca`
  certificate.
- The IMAP MCP runs in read-only mode and cannot send mail.
- The IMAP storage backend in Maddy is marked beta upstream. Keel updates
  patch releases automatically; read release notes for minor and major
  upgrades, and test IMAP after each upgrade. The original messages stay in
  Gmail and Fastmail.

## Layout

- `helmfile.yaml`, `values.yaml` — Helm release in namespace `mail`.
- `chart/` — local chart: Deployment, Service, PVC, ConfigMap, public TLS
  Certificate, internal TLS Certificate and internal `IngressRouteTCP`.
- `chart/files/maddy.conf` — Maddy configuration.
- `scripts/` — create credentials, deploy, diff, status and destroy.
- `fnox.toml` — Gopass references for the mailbox passwords.

## Keel image updates

Keel updates Maddy on patch releases only while it is not managed by Flux.
The `keel` block in `values.yaml` adds these annotations to the Deployment:

- `keel.sh/policy: patch`
- `keel.sh/trigger: poll`
- `keel.sh/pollSchedule: "@every 1h"`

The image tag in `values.yaml` must be an immutable semver tag. Because the
Deployment uses `strategy: Recreate`, a patch update briefly stops SMTP and
IMAP. Run `mise run //apps/maddy:test-pipeline` after a patch update to check
the mail flow.

Before `helmfile apply`, `scripts/deploy.sh` runs
`scripts/check-keel-image-drift.py`. The script blocks the deploy when the live
image is newer than the image rendered by Helmfile. When Keel has already
updated Maddy, update the tag in `values.yaml` to the live version and deploy
again.

To roll back, remove the `keel` block from `values.yaml` first, set the old
image tag and deploy. `KEEL_ALLOW_IMAGE_DRIFT=1` skips the image check when you
need to apply the Git version explicitly. Remove the `keel` block and the check
script call from `scripts/deploy.sh` before Flux manages this Deployment. See
[`docs/agents/keel.md`](../../docs/agents/keel.md).

## Prerequisites

Shared infrastructure:

- cert-manager with the `letsencrypt-public` ClusterIssuer for SMTP STARTTLS
  and the `homelab-ca` ClusterIssuer for internal IMAP.
- Internal Traefik and Netbird. The internal Traefik watches all namespaces.
  The existing `*.sklein.internal` Netbird wildcard resolves
  `mail.sklein.internal` to `nuc-i7-gen11` on the Netbird VPN.
- `traefik-public` must keep its CRD namespace filter at `xmpp` only. It must
  not watch the `mail` namespace, or it would expose IMAP publicly on port 443.
- The Bbox forwards TCP 25 to `192.168.1.126:25` with the manual NAT/PAT rule
  `SMTP`. See [`docs/agents/bbox.md`](../../docs/agents/bbox.md). If the rule is
  missing, add it manually on the Bbox.
- The ISP must allow inbound TCP 25. Test from an external network before the
  first deploy.
- Port 25 must be free on `nuc-i7-gen11`.

DNS records are managed by OpenTofu in `mail-dns.tf`:

- `A mail.stephane-klein.info -> 176.142.86.141`
- `MX mail.stephane-klein.info -> mail.stephane-klein.info` priority 10
- Netbird resolves `mail.sklein.internal` through the existing
  `*.sklein.internal` wildcard. The old split-DNS override for
  `mail.stephane-klein.info` is removed from `netbird-dns.tf`.

Run `mise run tofu-plan` and `mise run tofu-apply` to publish the DNS records
and remove the old Netbird override.

## Secrets

Gopass entries `homelab/mail/simone-password`,
`homelab/mail/wilson-password` and `homelab/mail/oscar-password` hold the
mailbox passwords. Each local MCP client uses the password of its mailbox.

The pipeline test also reads `fastmail.com/homelab-test/smtp-password`, a
Fastmail app password. Create that app password in Fastmail and store it in
Gopass under that exact name. It is used only by the test task.

Create the mailbox passwords once:

```sh
$ mise run //apps/maddy:create-credentials
$ mise run secrets-check
```

Read a password with:

```sh
$ gopass show -o homelab/mail/simone-password
$ gopass show -o homelab/mail/wilson-password
$ gopass show -o homelab/mail/oscar-password
$ gopass show -o fastmail.com/homelab-test/smtp-password
```

The values stay in Gopass. The deploy script passes each mailbox password to
the pod on stdin and never prints it. The test script reads the mailbox
passwords and the Fastmail password from the environment and never prints
them. The old `homelab/mail/agent-password` entry is no longer used and can be
deleted from Gopass.

## Deploy

```sh
$ mise run //apps/maddy:deploy
```

The task runs `scripts/deploy.sh` through `fnox exec`. The script checks for
Keel image drift, creates the namespace, applies the Helmfile, waits for the
certificates and the Deployment, then ensures the three IMAP accounts and their
passwords match the Gopass entries. It also removes the legacy
`agent@mail.stephane-klein.info` account when it is still present. It is
idempotent.

After the first deploy, verify the external conditions and send a test mail.
To test from an external network:

```sh
$ dig +short @1.1.1.1 MX mail.stephane-klein.info
$ openssl s_client -starttls smtp -connect mail.stephane-klein.info:25 \
    -servername mail.stephane-klein.info -brief
```

The unknown-recipient test must return `550`. A message for an external
address must be rejected.

## Test the full pipeline

Run the pipeline test from the devbox on Netbird:

```sh
$ mise run //apps/maddy:test-pipeline
```

The task runs `scripts/test-pipeline.py` through `fnox exec`. For each of the
three mailboxes, it sends a real message through Fastmail SMTP
(`smtp.fastmail.com:465`). It then connects to `mail.sklein.internal:443`
through Netbird and the internal Traefik ingress, like the MCP clients do, and
waits for the message in that mailbox's `INBOX`.

Each message has a unique subject `Maddy pipeline test <token>` and an
`X-Maddy-Pipeline-Test` header. The script reads it with `BODY.PEEK` on a
read-only mailbox selection, checks the token, prints the IMAP UID, and leaves
the message in `INBOX` without marking it read.

Defaults:

| Variable | Value |
|:---|:---|
| `MADDY_TEST_IMAP_HOST` | `mail.sklein.internal` |
| `MADDY_TEST_FASTMAIL_SMTP_USER` | `stephane_klein@fastmail.com` |
| `MADDY_TEST_FROM` | `contact@stephane-klein.info` |
| `MADDY_TEST_TIMEOUT` | `180` seconds per mailbox |

The task sets `MADDY_TEST_IMAP_HOST`, `MADDY_TEST_FASTMAIL_SMTP_USER` and
`MADDY_TEST_FROM` in `mise.toml [env]`; override them in the shell when
needed. `MADDY_TEST_TIMEOUT` defaults to `180` seconds in the script. The test
needs the devbox on Netbird so `mail.sklein.internal` resolves to the internal
Traefik address. The script trusts `certs/ca/ca.crt` for the internal
certificate.

On failure, the script names the mailbox and says whether Fastmail SMTP
submission failed or whether the accepted message did not appear in `INBOX`
in time. For a delivery timeout, check Fastmail for a bounce or delayed
message and run:

```sh
$ mise run //apps/maddy:status
```

## Configure the forwarding

Deploy Maddy and the local MCP client first. The forwarding verification
message then lands in the mailbox and can be read through the MCP.

Gmail:

1. Open **Settings → Forwarding and POP/IMAP**.
2. Add each forwarding address you need:
   `simone@mail.stephane-klein.info`,
   `wilson@mail.stephane-klein.info` and/or
   `oscar@mail.stephane-klein.info`.
3. Read each verification mail through the matching MCP server and confirm
   the address.
4. Create filters. Choose **Forward it to** and select the mailbox address.

Fastmail:

Fastmail subdomain addressing must be disabled for `stephane-klein.info`.
Otherwise Fastmail delivers mail to these addresses inside the Fastmail
account and ignores the MX record of `mail.stephane-klein.info`.

1. Open **Settings → Domains** for `stephane-klein.info`.
2. Open **Routing → Manage**.
3. Select **Reject mail to `anything@anything.stephane-klein.info`**.
4. Select **Always route messages for this domain externally**.
5. Save the routing settings.
6. Open the rules or forwarding settings.
7. Add rules that forward the wanted messages to
   `simone@mail.stephane-klein.info`,
   `wilson@mail.stephane-klein.info` and/or
   `oscar@mail.stephane-klein.info`.
8. Confirm the addresses if Fastmail asks for confirmation.

These settings disable Fastmail subdomain addressing for all subdomains of
`stephane-klein.info`. Addresses at the root domain, such as
`contact@stephane-klein.info`, do not change.

Both services keep the original message in the source mailbox.

## MCP client configuration

Use `@ni-c/imap-mcp` in read-only mode on the devbox or another agent host.
Configure one server per mailbox: `simone`, `wilson` and `oscar`. Each client
connects to Maddy through Netbird and the internal Traefik ingress at
`mail.sklein.internal:443`. The certificate is issued by `homelab-ca`. The MCP
process must trust `certs/ca/ca.crt`. For a Node process, set
`NODE_EXTRA_CA_CERTS` to the absolute path of that file.

Common environment:

| Variable | Value |
|:---|:---|
| `IMAP_HOST` | `mail.sklein.internal` |
| `IMAP_PORT` | `443` |
| `IMAP_TLS` | `implicit` |
| `IMAP_READ_ONLY` | `true` |
| `NODE_EXTRA_CA_CERTS` | absolute path to `certs/ca/ca.crt` |

Per-mailbox environment:

| Server | `IMAP_USER` | `IMAP_PASSWORD` source |
|:---|:---|:---|
| `simone` | `simone@mail.stephane-klein.info` | Gopass `homelab/mail/simone-password` |
| `wilson` | `wilson@mail.stephane-klein.info` | Gopass `homelab/mail/wilson-password` |
| `oscar` | `oscar@mail.stephane-klein.info` | Gopass `homelab/mail/oscar-password` |

Do not set `SMTP_*`. Do not disable TLS verification. Leave the default tool
list in place so `get_attachments` stays available.

Example client entry (fill the passwords from Gopass; do not commit them):

```json
{
  "mcpServers": {
    "simone": {
      "command": "npx",
      "args": ["-y", "@ni-c/imap-mcp"],
      "env": {
        "IMAP_HOST": "mail.sklein.internal",
        "IMAP_PORT": "443",
        "IMAP_TLS": "implicit",
        "IMAP_USER": "simone@mail.stephane-klein.info",
        "IMAP_PASSWORD": "<password from gopass>",
        "IMAP_READ_ONLY": "true",
        "NODE_EXTRA_CA_CERTS": "<absolute path to certs/ca/ca.crt>"
      }
    },
    "wilson": {
      "command": "npx",
      "args": ["-y", "@ni-c/imap-mcp"],
      "env": {
        "IMAP_HOST": "mail.sklein.internal",
        "IMAP_PORT": "443",
        "IMAP_TLS": "implicit",
        "IMAP_USER": "wilson@mail.stephane-klein.info",
        "IMAP_PASSWORD": "<password from gopass>",
        "IMAP_READ_ONLY": "true",
        "NODE_EXTRA_CA_CERTS": "<absolute path to certs/ca/ca.crt>"
      }
    },
    "oscar": {
      "command": "npx",
      "args": ["-y", "@ni-c/imap-mcp"],
      "env": {
        "IMAP_HOST": "mail.sklein.internal",
        "IMAP_PORT": "443",
        "IMAP_TLS": "implicit",
        "IMAP_USER": "oscar@mail.stephane-klein.info",
        "IMAP_PASSWORD": "<password from gopass>",
        "IMAP_READ_ONLY": "true",
        "NODE_EXTRA_CA_CERTS": "<absolute path to certs/ca/ca.crt>"
      }
    }
  }
}
```

The MCP server marks message bodies as untrusted content and fences them
before returning them to the model.

## Status

```sh
$ mise run //apps/maddy:status
```

The command is read-only. It prints the release, pods, service, volume,
certificate, TCP route, accounts, DNS records, TLS handshakes and recent logs.
The public SMTP check from the LAN can fail because the Bbox may not support
NAT hairpin. Test from an external network when it fails.

## Storage, backup and limits

- Storage: 10 Gi `local-path` PVC `maddy-data` on `nuc-i7-gen11`. It holds
  `/data/imapsql.db`, `/data/credentials.db` and `/data/messages/`.
- Backup: none. The original messages stay in Gmail and Fastmail. A lost PVC
  loses only the local copy.
- Resources: initial request `25m` CPU and `128Mi` memory; memory limit
  `256Mi`; no CPU limit. Measure after 14 days and update
  [`docs/agents/resource-sizing.md`](../../docs/agents/resource-sizing.md).
- Message size: 32 MiB maximum at SMTP and IMAP APPEND.
- Rate limit: 2 messages per second and 10 concurrent SMTP connections.

## Certificate renewal

cert-manager renews the `mail-tls` and `mail-internal-tls` secrets. Maddy
reloads TLS certificates from disk periodically, so no sidecar is needed. A
ConfigMap change updates the pod template checksum and rolls the Deployment.

## Upgrade

Change `image.tag` in [`values.yaml`](./values.yaml), read the Maddy release
notes, then run the deploy task again. Test IMAP search, message flags and
attachment access after each upgrade. Maddy's IMAP storage is beta upstream;
keep the source mailboxes as the reference copy.

## Destroy

```sh
$ mise run //apps/maddy:destroy
```

This removes the Helm release and the `maddy-data` PVC. The local mailbox is
lost. The Gopass entry and the DNS records remain. Never run the destroy task
without explicit confirmation.
