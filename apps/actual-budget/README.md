# Actual Budget

[Actual Budget](https://actualbudget.org/) is an envelope budgeting application.
It runs in the `actual-budget` namespace on k3s.

- URL: <https://actual.sklein.internal>
- Namespace: `actual-budget`
- Node: `nuc-i7-gen11.homelab.stephane-klein.info`
- Internal ingress only (`traefik` class, `homelab-ca` issuer)
- Authentication: OpenID Connect through Authelia, with the `two_factor` policy
- Storage: SQLite on the `actual-budget-data` PVC, with daily encrypted backups to Scaleway S3

## Chart choice

Upstream publishes Docker images. It does not publish an official Helm chart.
This application uses a small local chart in [`chart/`](./chart/), like
[`apps/rustrak/`](../rustrak/).

## Layout

- [`helmfile.yaml`](./helmfile.yaml) and [`values.yaml`](./values.yaml) — Helm release for Actual.
- [`chart/`](./chart/) — Deployment, Service, PVC and Ingress.
- [`backup/cronjob-backup.yaml`](./backup/cronjob-backup.yaml) — daily restic backup CronJob.
- [`backup/snapshot.js`](./backup/snapshot.js) — consistent SQLite snapshot script.
- [`backup/verify-snapshot.js`](./backup/verify-snapshot.js) — SQLite verification script.
- [`fnox.toml`](./fnox.toml) — Gopass references for OIDC and backup secrets.
- [`mise.toml`](./mise.toml) — short tasks for credentials, deploy, diff, status, destroy and backups.
- [`scripts/`](./scripts/) — deploy, diff, status, destroy, credential and backup helper scripts.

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

## Keel image updates

Keel updates Actual Budget patch releases while it is not managed by Flux. The
`keel` block in `values.yaml` adds these annotations to the Deployment:

- `keel.sh/policy: patch`
- `keel.sh/trigger: poll`
- `keel.sh/pollSchedule: "@every 1h"`

Actual uses calendar versions such as `26.12.0`. A new month changes the minor
field, for example `26.13.0`, so minor releases stay manual. Keel only moves
between patch releases in the same `Major.Minor` series, for example
`26.12.0` to `26.12.1`.

Before `helmfile apply`, `scripts/deploy.sh` runs
`scripts/check-keel-image-drift.py`. The script blocks the deploy when the live
image is newer than the image rendered by Helmfile. When Keel has already
updated the service, update the tag in `values.yaml` to the live version and
deploy again.

For a manual minor or major upgrade, run a backup and verify it first:

```sh
$ mise run //apps/actual-budget:backup
$ mise run //apps/actual-budget:verify-backup
```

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
- Authelia at <https://auth.sklein.internal>, with the `actual-budget` OIDC
  client and the `two_factor` policy.
- CoreDNS rewrite for `actual.sklein.internal` in
  [`config/coredns/sklein_internal.override`](../../config/coredns/sklein_internal.override).
  The rewrite lets pods, such as a future MCP server, reach the server by name.
  Run `mise run deploy-coredns-custom` after the change.
- Netbird DNS wildcard `*.sklein.internal`.
- Scaleway Object Storage bucket `homelab-actual-budget-backups` (declared in
  [`scaleway-buckets.tf`](../../scaleway-buckets.tf)).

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
| `homelab/actual-budget/restic/password` | `ACTUAL_BUDGET_RESTIC_PASSWORD` | `actual-budget-restic/restic-password` | Restic repository encryption password |
| `homelab/scaleway/CNPG_BACKUPS_ACCESS_KEY` | `CNPG_BACKUPS_ACCESS_KEY` | `actual-budget-backup-s3-creds/ACCESS_KEY_ID` | Scaleway S3 access key |
| `homelab/scaleway/CNPG_BACKUPS_SECRET_KEY` | `CNPG_BACKUPS_SECRET_KEY` | `actual-budget-backup-s3-creds/ACCESS_SECRET_KEY` | Scaleway S3 secret key |

Create the Gopass secrets once before the first deploy:

```sh
$ mise run //apps/actual-budget:create-credentials
$ mise run secrets-check
```

Keep the restic password: without it, the backups cannot be restored.

`scripts/deploy.sh` creates the `actual-budget-secrets`, `actual-budget-restic`
and `actual-budget-backup-s3-creds` Secrets, the `actual-budget-ca` and
`actual-budget-backup-snapshot` ConfigMaps, and applies the backup CronJob.
These resources are not part of the Helm release.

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

1. Checks for Keel image drift against the live Deployment.
2. Creates the namespace, the secrets and the ConfigMaps.
3. Applies the Helmfile.
4. Restarts the pod on redeploy, so Actual reads the current secret and CA.
5. Waits for the Deployment to be ready.
6. Applies the daily backup CronJob.

Check the service:

```sh
$ curl --cacert certs/ca/ca.crt https://actual.sklein.internal/health
```

`mise run //apps/actual-budget:status` shows a read-only overview of the
instance: release, versions, pods, storage, configuration, secrets, backups,
recent errors and endpoint health.

`mise run //apps/actual-budget:diff` shows drift.
`mise run //apps/actual-budget:destroy` is destructive: it removes the PVC and
all budgets.

## Backup

The `actual-budget-backup` CronJob runs daily at 03:30 Europe/Paris on
`nuc-i7-gen11`. It writes restic snapshots to
`s3://homelab-actual-budget-backups/restic`. Restic encrypts snapshots on the
client and removes duplicate data. The bucket is private.

An init container first copies the SQLite databases with the better-sqlite3
online backup API. A plain file copy of a database that Actual is writing can
be inconsistent. The script snapshots `account.sqlite` and each `group-*.sqlite`
database, then copies `.migrate` and `.blob` files. It also runs
`PRAGMA integrity_check` on every snapshot.

Retention keeps 14 daily, 8 weekly and 12 monthly snapshots. The job reuses the
existing Scaleway `CNPG_BACKUPS_*` credentials.

```sh
$ mise run //apps/actual-budget:backup
$ mise run //apps/actual-budget:list-backups
$ mise run //apps/actual-budget:verify-backup
```

`backup` starts the CronJob as a manual job. `list-backups` shows recent jobs
and restic snapshots. `verify-backup` runs `restic check`, restores the latest
snapshot to a temporary directory and checks every SQLite database with
`PRAGMA integrity_check`.

Watch a manual backup:

```sh
$ kubectl get jobs -n actual-budget -w
$ kubectl logs job/actual-budget-backup-manual-<timestamp> -n actual-budget -c restic
$ kubectl logs job/actual-budget-backup-manual-<timestamp> -n actual-budget -c snapshot-sqlite
```

### Restore

Restore overwrites the `actual-budget-data` PVC. Take a fresh backup and check
the snapshot list before you start.

Stop Actual:

```sh
$ kubectl -n actual-budget scale deployment/actual-budget --replicas=0
```

Apply a temporary restore pod:

```sh
$ kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata:
  name: actual-budget-restore
  namespace: actual-budget
spec:
  restartPolicy: Never
  nodeSelector:
    kubernetes.io/hostname: nuc-i7-gen11.homelab.stephane-klein.info
  containers:
    - name: restic
      image: docker.io/restic/restic:0.20.0
      securityContext:
        runAsUser: 0
        runAsGroup: 0
      env:
        - name: RESTIC_REPOSITORY
          value: "s3:https://s3.fr-par.scw.cloud/homelab-actual-budget-backups/restic"
        - name: AWS_DEFAULT_REGION
          value: fr-par
        - name: HOME
          value: /tmp
        - name: RESTIC_CACHE_DIR
          value: /tmp/restic-cache
        - name: RESTIC_PASSWORD
          valueFrom:
            secretKeyRef:
              name: actual-budget-restic
              key: restic-password
        - name: AWS_ACCESS_KEY_ID
          valueFrom:
            secretKeyRef:
              name: actual-budget-backup-s3-creds
              key: ACCESS_KEY_ID
        - name: AWS_SECRET_ACCESS_KEY
          valueFrom:
            secretKeyRef:
              name: actual-budget-backup-s3-creds
              key: ACCESS_SECRET_KEY
      command:
        - sh
        - -c
        - |
          set -eu
          find /data -mindepth 1 -maxdepth 1 -exec rm -rf {} +
          restic restore latest --target /tmp/restore
          cp -a /tmp/restore/snapshot/. /data/
          chown -R 1001:1001 /data
      volumeMounts:
        - name: data
          mountPath: /data
  volumes:
    - name: data
      persistentVolumeClaim:
        claimName: actual-budget-data
EOF
```

Wait for the pod to finish, check its logs, then remove it:

```sh
$ kubectl -n actual-budget logs -f pod/actual-budget-restore
$ kubectl -n actual-budget get pod actual-budget-restore
$ kubectl -n actual-budget delete pod actual-budget-restore
```

To restore a specific snapshot, replace `latest` with the snapshot ID from
`list-backups`.

Start Actual again:

```sh
$ kubectl -n actual-budget scale deployment/actual-budget --replicas=1
$ kubectl -n actual-budget rollout status deployment/actual-budget
```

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
