# Actual Budget

[Actual Budget](https://actualbudget.org/) is an envelope budgeting application.
It runs in the `actual-budget` namespace on k3s.

- URL: <https://actual.sklein.internal>
- Namespace: `actual-budget`
- Node: `nuc-i7-gen11.homelab.stephane-klein.info`
- Internal ingress only (`traefik` class, `homelab-ca` issuer)
- Authentication: OpenID Connect through Authelia, with the `two_factor` policy
- Storage: SQLite on the `actual-budget-data` PVC, with no automatic backup yet

## Chart choice

Upstream publishes Docker images. It does not publish an official Helm chart.
This application uses a small local chart in [`chart/`](./chart/), like
[`apps/rustrak/`](../rustrak/).

## Layout

- [`helmfile.yaml`](./helmfile.yaml) and [`values.yaml`](./values.yaml) — Helm release for Actual.
- [`chart/`](./chart/) — Deployment, Service, PVC and Ingress.
- [`fnox.toml`](./fnox.toml) — Gopass reference for the OIDC client secret.
- [`mise.toml`](./mise.toml) — short tasks for credentials, deploy, diff and destroy.
- [`scripts/`](./scripts/) — deploy, diff, destroy and credential scripts.

## Configuration

- **Image**: `ghcr.io/actualbudget/actual:26.12.0`.
- **Replicas**: one, with `strategy: Recreate`. SQLite allows one writer.
- **Storage**: a 5 Gi `local-path` PVC named `actual-budget-data`, mounted on
  `/data`. It holds `server-files/` and `user-files/`.
- **Security**: the image runs as uid/gid 1001. An init container fixes the
  ownership of a new local-path volume before Actual starts.
- **Probes**: HTTP `GET /health` on port 5006.
- **OIDC**: Authelia is the OpenID provider. Actual uses the `oauth2` auth
  method, as described in the Authelia Actual Budget integration guide.
  `ACTUAL_OPENID_ENFORCE=true` disables password login.
- **Internal CA**: `certs/ca/ca.crt` is mounted as a ConfigMap. The
  `NODE_EXTRA_CA_CERTS` variable lets Actual trust the Authelia TLS certificate.
- **No ForwardAuth**: the ingress has no Authelia middleware. ForwardAuth would
  break the mobile clients, sync and the API. Actual handles authentication
  itself through OpenID Connect.

## Dependencies

- Internal Traefik (`mise run deploy-traefik`) and cert-manager with the
  `homelab-ca` ClusterIssuer.
- Authelia at <https://auth.sklein.internal>, with the `actual-budget` OIDC
  client and the `two_factor` policy.
- CoreDNS rewrite for `actual.sklein.internal` in
  [`config/coredns/sklein_internal.override`](../../config/coredns/sklein_internal.override).
  The rewrite lets pods, such as a future MCP server, reach the server by name.
  Run `mise run deploy-coredns-custom` after the change.
- Netbird DNS wildcard `*.sklein.internal`.

## Authelia client

The client is declared in [`apps/authelia/values.yaml`](../authelia/values.yaml).
It uses these values:

- client ID: `actual-budget`
- redirect URI: `https://actual.sklein.internal/openid/callback`
- scopes: `openid`, `profile`, `email`, `groups`
- authorization policy: `two_factor`

Authelia stores a PBKDF2 digest of the client secret. The plaintext secret is
stored in Gopass at `homelab/actual/oidc-client-secret`.

If you rotate the secret, update both places:

1. Write the new value to Gopass entry `homelab/actual/oidc-client-secret`.
2. Generate the Authelia digest and replace the `client_secret` value for
   `actual-budget` in `apps/authelia/values.yaml`.
3. Run `mise run //apps/authelia:deploy` and
   `mise run //apps/actual-budget:deploy`.

Generate the digest with:

```sh
$ podman run --rm docker.io/authelia/authelia:4.38 \
    authelia crypto hash generate pbkdf2 \
    --password "$(gopass show -o homelab/actual/oidc-client-secret)"
```

## Secrets

| Gopass entry | Variable | Kubernetes key | Content |
|:---|:---|:---|:---|
| `homelab/actual/oidc-client-secret` | `ACTUAL_OIDC_CLIENT_SECRET` | `actual-budget-secrets/openid-client-secret` | OIDC client secret shared with Authelia |

Create the secret once before the first deploy:

```sh
$ mise run //apps/actual-budget:create-credentials
$ mise run secrets-check
```

`scripts/deploy.sh` creates the `actual-budget-secrets` Secret and the
`actual-budget-ca` ConfigMap from Gopass and `certs/ca/ca.crt`. These resources
are not part of the Helm release.

## Users

Actual uses manual user creation by default.

1. Create Stéphane in Authelia if needed. Enroll a second factor.
2. Open <https://actual.sklein.internal> and sign in with OpenID.
3. The first OpenID user becomes the server owner and admin. If the server
   still has a password from before OpenID was enabled, Actual asks for it on
   this first login.
4. Create Sarah in Authelia with
   `mise run //apps/authelia:add-user -- sarah ...`. Her username is `sarah`.
   She must also enroll a second factor.
5. In Actual, open the server menu, then **User Directory**, and add `sarah`.
6. Open the budget, grant access to Sarah and give her the Basic role.

The Authelia username must match the Actual username. With
`ACTUAL_USER_CREATION_MODE=manual`, other users cannot sign in until an admin
creates them in the User Directory.

## Deploy

```sh
$ mise run //apps/actual-budget:deploy
```

The task runs `scripts/deploy.sh` through `fnox exec`. The script:

1. Creates the namespace, the `actual-budget-secrets` Secret and the
   `actual-budget-ca` ConfigMap.
2. Applies the Helmfile.
3. Restarts the pod on redeploy, so Actual reads the current secret and CA.
4. Waits for the Deployment to be ready.

Check the service:

```sh
$ curl --cacert certs/ca/ca.crt https://actual.sklein.internal/health
```

`mise run //apps/actual-budget:diff` shows drift.
`mise run //apps/actual-budget:destroy` is destructive: it removes the PVC and
all budgets.

## Backup

There is no automatic backup yet. The budget files live on the
`actual-budget-data` PVC on `nuc-i7-gen11`. A node or disk loss loses the data.
Export important budgets from the Actual settings page until a backup job
exists.

## Android

Use the web app as an installed PWA. The official Android beta is not used.

1. Install the Netbird app and connect it. The phone then resolves
   `*.sklein.internal`.
2. Copy `certs/ca/ca.crt` to the phone and install it as a CA certificate.
   Use **Settings**, **Security**, **Encryption and credentials**, **Install a
   certificate**, then **CA certificate**.
3. Open <https://actual.sklein.internal> in Chrome and sign in with OpenID.
   Authelia asks for the password and the second factor.
4. Open the Chrome menu and choose **Install app** or **Add to Home screen**.

The PWA keeps the loaded budget on the device. Sync requires an active Netbird
connection. Without Netbird, the private ingress is unreachable.
