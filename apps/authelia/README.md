# Authelia

[Authelia](https://www.authelia.com/) provides single sign-on through a Traefik
`ForwardAuth` middleware.

- URL: <https://auth.sklein.internal>
- Namespace: `authelia`
- Chart: `authelia/authelia` 0.11.23
- Image: `ghcr.io/authelia/authelia:4.39.28`

## Layout

- `helmfile.yaml` and `values.yaml` define the `authelia` Helm release.
- `fnox.toml` declares the Gopass entries for the user password, the OIDC HMAC
  secret and the OIDC JWKS private key.
- `traefik/middleware.yaml` defines the shared `forwardauth-authelia`
  Middleware in the `traefik` namespace.
- `scripts/deploy.sh` creates the namespace, the users ConfigMap and the OIDC
  Secret, applies the Helmfile, waits for the deployment and applies the
  Middleware. It passes `--skip-schema-validation` because the chart values
  schema uses external `$ref` entries.
- `scripts/destroy.sh` removes the release, the PVC, the Middleware, the users
  ConfigMap and the OIDC Secret. It keeps the namespace.
- `scripts/diff.sh` shows the Helm diff against the cluster.
- `scripts/status.sh` shows a read-only overview, current and latest chart
  and image versions, and endpoint health.
- `scripts/add-user.sh` updates `users.yml` and pushes it to the ConfigMap.
- `scripts/push-config.sh` pushes `users.yml` to the ConfigMap.
- `users.yml` is the local user database. It is ignored by Git and contains
  password hashes. `users.yml.sample` shows the expected format.

## Configuration

The configuration is in `values.yaml` under `configMap`. Access control uses a
wildcard: `*.sklein.internal` with the `one_factor` policy.

`scripts/deploy.sh` creates the `authelia-users` ConfigMap from `users.yml`.
When `users.yml` is missing, the script generates it from `AUTHELIA_PASSWORD`
with an Argon2 hash and the `stephane` account.

`scripts/deploy.sh` creates the `authelia-oidc` Secret with these keys:

- `hmac-secret`: the value of `AUTHELIA_OIDC_HMAC_SECRET`.
- `jwks.pem`: the PEM value of `AUTHELIA_JWKS_PRIVATE_KEY`.

The chart mounts this Secret through `secret.additionalSecrets`. The OIDC
configuration reads the files from `/secrets/authelia-oidc/`. The secrets do
not appear in `values.yaml` or in the Helm release values.

Keep the release name `authelia` and the namespace `authelia`. The chart reuses
its generated Secret through a lookup. This preserves the session encryption
key, the storage encryption key and the password reset key.

The Deployment uses `strategy.type: Recreate`. Authelia runs one replica. A
rolling update starts a second pod, and the node inotify limit can reject that
second pod.

## Notifications

Authelia sends notifications through Fastmail SMTP.
The SMTP server is `submissions://smtp.fastmail.com:465`.
The username is `stephane_klein@fastmail.com` and the sender is
`contact@stephane-klein.info`.
The Fastmail app password lives in Gopass at `homelab/authelia/smtp-password`.
The deploy script stores it in the `authelia-smtp` Kubernetes Secret.

## Dependencies

- Internal Traefik with the `traefik` ingress class and the ForwardAuth CRD.
- cert-manager and the `homelab-ca` ClusterIssuer for `authelia-tls`.
- CoreDNS rewrite for `auth.sklein.internal` (see the root `README.md`).
- Gopass entries declared in `fnox.toml`.

## Deploy

```sh
$ mise run //apps/authelia:deploy
```

The script checks the Gopass values through `fnox exec`. It creates the
namespace before the ConfigMap and the Secret. It applies the Helmfile, waits
for the `authelia` deployment and applies the Traefik Middleware.

To protect an application, add this annotation to its Ingress:

```yaml
traefik.ingress.kubernetes.io/router.middlewares: traefik-forwardauth-authelia@kubernetescrd
```

## Diff and status

```sh
$ mise run //apps/authelia:diff
$ mise run //apps/authelia:status
```

The `status` task is read-only. It reports the release, current and latest
chart and image versions, workloads, service, PVC, ingress, certificate,
generated resources, Middleware and endpoint health. It exits `0` when
`https://auth.sklein.internal/api/health` answers `200`, and `1` otherwise.

## OIDC clients

The OIDC clients include the Actual Budget client `actual-budget` with the `two_factor` policy.
It redirects to `https://actual.sklein.internal/openid/callback`.

The `sarah` user is stored in the local `users.yml` file.
Her password is in Gopass at `auth.sklein.internal/sarah/password`.

## Users

Add or update a user from the command line:

```sh
$ mise run //apps/authelia:add-user -- <username> <password> [display_name]
```

After a manual edit of `users.yml`, push the file to the ConfigMap:

```sh
$ mise run //apps/authelia:push-config
```

The file backend uses `watch: true`, so Authelia reloads users from the mounted
ConfigMap.

## Destroy

```sh
$ mise run //apps/authelia:destroy
```

This is destructive. It removes the Helm release and deletes the `authelia` PVC,
which contains the local SQLite database. It also removes the Middleware, the
users ConfigMap and the OIDC Secret. The `authelia` namespace is kept.
