# Prosody XMPP

Prosody 13 is the homelab XMPP server. It runs in the `xmpp` namespace on k3s.
Clients connect with direct TLS on port 443 at `xmpp.stephane-klein.info`.

The public Traefik routes the TLS connection to Prosody with SNI passthrough.
Prosody terminates TLS with a Let's Encrypt certificate from cert-manager.
There is no public port 5222 and no inbound federation on port 5269.

## Prerequisites

- The `letsencrypt-public` ClusterIssuer must exist.
- `traefik-public` must enable the Kubernetes CRD provider for the `xmpp`
  namespace. See `docs/agents/traefik-public.md`.
- The DNS records must exist in the Cloudflare zone `stephane-klein.info`:
  - `A xmpp.stephane-klein.info` to `176.142.86.141`;
  - `AAAA xmpp.stephane-klein.info` to `2001:861:8b91:6620::1000`;
  - `SRV _xmpps-client._tcp.xmpp.stephane-klein.info` to `0 5 443
    xmpp.stephane-klein.info.`.
- OpenTofu manages these records in `prosody-dns.tf`.
- Local Hermes agents can use Netbird. The Netbird zone in `netbird-dns.tf`
  resolves `xmpp.stephane-klein.info` to the Netbird IP `100.91.106.71` for the
  `incus` and `dev-devices` groups.

## Accounts

Accounts are kept in Gopass in a JSON array at `homelab/xmpp/accounts`.
`apps/prosody/fnox.toml` exposes this entry as `XMPP_ACCOUNTS`.
Each item has a `username`, a `password`, and an `admin` boolean.
Exactly one account must have `admin: true`.
Registration from clients is disabled.
No account name or password is stored in this repository.

The deploy script reads the array, creates the Kubernetes Secret
`prosody-accounts` with the administrator JID, and registers every account with
`prosodyctl register`. The Prosody configuration reads the administrator JID
from the `XMPP_ADMIN_JID` environment variable.

JSON format (keep the values in Gopass, not in git):

```json
[
  {"username": "<admin username>", "password": "<random password>", "admin": true},
  {"username": "<user username>", "password": "<random password>", "admin": false}
]
```

## Create the credentials

Run this task once, before the first deploy, when the Gopass entry does not
exist yet:

```sh
$ mise run //apps/prosody:create-credentials
$ mise run secrets-check
```

The task creates `homelab/xmpp/accounts` with random local parts and random
passwords, and marks the first account as administrator. It does not print the
values. Edit the Gopass entry to choose readable local parts or add accounts.

For an existing installation, write the current accounts into the Gopass JSON
entry before running the deploy task. Keep the same usernames and passwords so
clients do not change.

## Deploy

```sh
$ mise run //apps/prosody:deploy
```

The task runs `scripts/deploy.sh` through `fnox exec`. The script creates the
namespace, updates the `prosody-accounts` Secret, applies the Helmfile, waits
for the certificate and the deployment, and registers the accounts with
`prosodyctl register`. The task is idempotent: it logs `account ensured` on
every run because Prosody does not report whether an account was new or
already existed, and the password is set from the current Gopass value.

## Connect clients

Use Conversations on Android or Gajim/Dino on Fedora. Enter the JID and the
password from the Gopass entry. The client finds the server with the
`_xmpps-client` SRV record and connects with direct TLS on port 443.

The server enables MAM, Carbons, Stream Management and Cloud Notify for
Conversations push notifications.

For Hermes agents, configure the XMPP plugin with the agent JID and password
from the Gopass entry, and direct TLS on port 443. A local agent on Netbird can
resolve `xmpp.stephane-klein.info` to `100.91.106.71`. The internal Traefik
serves the same TCP route on its `websecure` entrypoint.

## Verify

Show the deployment status (read-only):

```sh
$ mise run //apps/prosody:status
```

Manual checks:

```sh
$ kubectl -n xmpp get deploy,svc,pvc,certificate,ingressroutetcp,pods
$ kubectl -n xmpp exec deploy/prosody -c prosody -- prosodyctl check config
$ kubectl -n xmpp exec deploy/prosody -c prosody -- prosodyctl check certs
$ dig +short SRV _xmpps-client._tcp.xmpp.stephane-klein.info
```

Test the TLS connection from IPv4 and IPv6:

```sh
$ openssl s_client -4 -connect xmpp.stephane-klein.info:443 -servername xmpp.stephane-klein.info -brief
$ openssl s_client -6 -connect xmpp.stephane-klein.info:443 -servername xmpp.stephane-klein.info -brief
```

## Password rotation

Update the password field for the account in the Gopass JSON entry, clear the
fnox cache, then run the task with the account username:

```sh
$ fnox daemon clear
$ mise run //apps/prosody:set-password <account>
```

The task reads the JSON entry and feeds the new password to `prosodyctl passwd`
in the Prosody pod.

## Certificate renewal

cert-manager renews the certificate in the `xmpp-tls` secret. The
`cert-reloader` sidecar sends SIGHUP to Prosody when the secret changes.
If the reload fails, run:

```sh
$ kubectl -n xmpp rollout restart deploy/prosody
```

## Storage and backup

Prosody stores accounts and MAM history in SQLite on the `prosody-data` PVC
(2 Gi, local-path on `nuc-i7-gen11`). There is no automatic backup of this
volume in this version.

## Destroy

```sh
$ mise run //apps/prosody:destroy
```

This removes the Helm release and the PVC. Accounts and message history are
lost.
