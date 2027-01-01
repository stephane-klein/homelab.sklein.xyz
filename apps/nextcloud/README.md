# Nextcloud

Nextcloud provides self-hosted file sync and share. This instance has its own
CloudNativePG database and is exposed on the internal (Netbird VPN) ingress
only:

- URL: `https://nextcloud.sklein.internal` (TLS from the private `homelab-ca` CA)
- Auth: Nextcloud manages its own accounts. It is intentionally **not** behind
  Authelia: sync clients cannot authenticate through a web form.
- Node: `nuc-i7-gen11.homelab.stephane-klein.info` (`nodeSelector` in
  `values.yaml` and `values-cnpg.yaml`). All `local-path` volumes live on this
  node's disk.
- Files: PVC `nextcloud-nextcloud-data` (100 Gi) and PVC `nextcloud-nextcloud`
  (5 Gi for config, custom apps and themes).
- Music: PVC `nextcloud-music` (200 Gi) mounted at `/mnt/music` in Nextcloud
  and exposed to Nextcloud users as the external storage `Musique`. This volume
  is not backed up (see [Music volume](#music-volume)).
- Email: Fastmail SMTP (`smtp.fastmail.com:465`), from
  `contact@stephane-klein.info`.

## Layout

- [`helmfile.yaml`](./helmfile.yaml) — two releases, applied in order:
  1. `nextcloud-cluster` — CloudNativePG PostgreSQL 18 (chart `cnpg/cluster`
     0.7.0), 10 Gi `local-path`, nightly S3 backups.
  2. `nextcloud` — official chart `nextcloud/nextcloud` 9.4.7 (Nextcloud
     35.0.4), with its Redis subchart, CronJob and two PVCs.
- [`values-cnpg.yaml`](./values-cnpg.yaml) — database cluster, node pinning
  and backups.
- [`values.yaml`](./values.yaml) — Nextcloud, Redis, ingress, persistence,
  PHP limits and custom Nextcloud config.
- [`music-pvc.yaml`](./music-pvc.yaml) — the `nextcloud-music` PVC (200 Gi).
  It is applied by `scripts/deploy.sh` and is not managed by Helm.
- [`backup/cronjob-backup.yaml`](./backup/cronjob-backup.yaml) — daily restic
  CronJob to Scaleway Object Storage.
- [`scripts/`](./scripts/) — deploy, destroy, diff, CNPG backup and data
  backup helpers.

## Keel image updates

Keel updates these images on patch releases only while Nextcloud is not
managed by Flux:

- Deployment `nextcloud`: `docker.io/library/nextcloud:35.0.4-apache`.
- CronJob `nextcloud-cron`: the same Nextcloud image.
- StatefulSet `nextcloud-redis-master`:
  `docker.io/bitnamilegacy/redis:8.0.3`.

The annotations use `keel.sh/policy: patch`, `keel.sh/trigger: poll` and
`keel.sh/pollSchedule: "@every 1h"`. They come from `deploymentAnnotations`,
`cronjob.cronjob.annotations` and `redis.master.annotations` in `values.yaml`.
Redis also sets `keel.sh/matchPreRelease: "false"` because Bitnami publishes
both plain tags and `-debian-12-rN` tags. The pinned tag is the plain `8.0.3`
tag.

The image tags are pinned explicitly in `values.yaml`. Keel does not track init
containers here: `keel.sh/initContainers` is not set. The `busybox` init
container stays unchanged, and `init-redis-session-ini` stays on the previous
image until the next Helmfile deploy. It only runs `touch`.

The restic CronJob `nextcloud-data-backup` and the CloudNativePG PostgreSQL
image are not updated by Keel. Update them manually.

Before `helmfile apply`, `scripts/deploy.sh` runs
`scripts/check-keel-image-drift.py --helmfile helmfile.yaml --selector name=nextcloud`.
The script blocks the deploy when a live Keel-managed image is newer than the
image rendered by Helmfile. When Keel has updated an image, update its tag in
`values.yaml` to the live version and deploy again.

To roll back, remove the Keel annotations from `values.yaml` first, set the old
image tag and deploy. `KEEL_ALLOW_IMAGE_DRIFT=1` skips the image check when you
need to apply the Git version explicitly. Remove the Keel annotations and the
check script call before Flux manages Nextcloud. See
[`docs/agents/keel.md`](../../docs/agents/keel.md).

## Dependencies

Shared infrastructure deployed elsewhere:

- CloudNativePG operator (`mise run deploy-cnpg`).
- cert-manager with the `homelab-ca` ClusterIssuer.
- Internal Traefik (`mise run deploy-traefik`), ingress class `traefik`.
- Netbird DNS wildcard `*.sklein.internal` (already in `netbird-dns.tf`).
- Scaleway Object Storage bucket `homelab-nextcloud-backups` (declared in
  `scaleway-buckets.tf`). Apply it once with `mise run tofu-plan`, then
  `mise run tofu-apply`.
- Prometheus pod scraping for CNPG (`monitoring.enabled: true`).

## Secrets

Create the Gopass entries once:

```sh
$ gopass insert -m homelab/nextcloud/admin/username       # your choice, e.g. stephane
$ openssl rand -base64 32 | gopass insert -m homelab/nextcloud/admin/password
$ openssl rand -hex 32 | gopass insert -m homelab/nextcloud/redis/password
$ openssl rand -base64 32 | gopass insert -m homelab/nextcloud/restic/password
$ gopass insert -m homelab/nextcloud/smtp/password        # Fastmail app password
$ mise run secrets-check
```

Create the Fastmail app password in Fastmail for Nextcloud, then paste it into
Gopass. Keep the restic password: without it the backups cannot be restored.

`scripts/deploy.sh` creates the Kubernetes Secrets from these values:

| Secret | Keys | Gopass entries |
|:---|:---|:---|
| `nextcloud-credentials` | `nextcloud-username`, `nextcloud-password`, `smtp-host`, `smtp-username`, `smtp-password` | `homelab/nextcloud/admin/*`, `homelab/nextcloud/smtp/password` |
| `nextcloud-redis` | `redis-password` | `homelab/nextcloud/redis/password` |
| `nextcloud-restic` | `restic-password` | `homelab/nextcloud/restic/password` |
| `nextcloud-cluster-backup-s3-creds` | `ACCESS_KEY_ID`, `ACCESS_SECRET_KEY` | `homelab/scaleway/CNPG_BACKUPS_*` |

The PostgreSQL credentials are generated by CloudNativePG in the
`nextcloud-cluster-app` Secret. Nextcloud reads them through
`externalDatabase.existingSecret`, so no database password appears in
`values.yaml`.

## Deploy

```sh
$ mise run //apps/nextcloud:deploy
```

The task runs the script through `fnox exec`. The script:

1. Checks for Keel image drift on the Nextcloud Helmfile release.
2. Ensures the namespace and the four Secrets.
3. Runs `helmfile apply` and waits for the CNPG cluster and the Nextcloud
   Deployment.
4. Installs the Deck app when it is missing.
5. Applies the data-backup CronJob.

The first boot can take a few minutes while Nextcloud creates its database
schema. The admin login in Gopass is used only at first installation. A
password changed in the Nextcloud UI is not reset by later deployments; update
Gopass if you change it.

## Setup warnings and one-shot repairs

These settings are applied by Helm:

- `zz-nextcloud-settings.config.php` sets the background job maintenance
  window to 01:00–05:00 UTC, the default phone region to `FR` and the server
  identifier to `1`.
- `zz-nextcloud-mcp.config.php` adds `nextcloud.nextcloud.svc.cluster.local`
  to `trusted_domains`. The Nextcloud MCP server uses this in-cluster Service
  name over HTTP to reach Nextcloud.
- The Traefik Middleware `hsts` adds the `Strict-Transport-Security` header
  with `max-age=15552000` to the Nextcloud Ingress only.

Some repairs change the database or the application state. Run them once after
the deployment:

```sh
$ kubectl -n nextcloud exec deploy/nextcloud -c nextcloud -- runuser -u www-data -- php /var/www/html/occ db:add-missing-indices
$ kubectl -n nextcloud exec deploy/nextcloud -c nextcloud -- runuser -u www-data -- php /var/www/html/occ maintenance:repair --include-expensive
$ kubectl -n nextcloud exec deploy/nextcloud -c nextcloud -- runuser -u www-data -- php /var/www/html/occ app:disable app_api
$ kubectl -n nextcloud exec deploy/nextcloud -c nextcloud -- runuser -u www-data -- php /var/www/html/occ twofactorauth:enforce --on
```

- `db:add-missing-indices` adds the missing optional database index.
- `maintenance:repair --include-expensive` runs the pending MIME type
  migrations.
- `app:disable app_api` removes the AppAPI warning. AppAPI is only needed for
  External Apps. Enabling it later requires a deployment daemon.
- `twofactorauth:enforce --on` makes TOTP mandatory for every account. The TOTP
  app is already enabled. On the next web login, set up an authenticator app
  and save the backup codes. To make 2FA optional again, run
  `twofactorauth:enforce --off`.

After the first boot, clear the three transient startup log entries (one
`Not installed` entry and two Redis restart entries):

```sh
$ kubectl -n nextcloud exec deploy/nextcloud -c nextcloud -- runuser -u www-data -- sh -c ': > /var/www/html/data/nextcloud.log'
```

Check the setup results with:

```sh
$ kubectl -n nextcloud exec deploy/nextcloud -c nextcloud -- runuser -u www-data -- php /var/www/html/occ setupchecks
```

## Nextcloud apps

Nextcloud Deck is the only app installed outside the chart. The app store
provides the release that matches the server version. At the time of writing,
Deck 1.19.4 matches Nextcloud 35.0.4.

`scripts/deploy.sh` checks whether Deck is present after the Deployment is
ready. When the app is missing, the script runs:

```sh
$ kubectl -n nextcloud exec deploy/nextcloud -c nextcloud -- runuser -u www-data -- php /var/www/html/occ app:install --no-interaction deck
```

The command downloads the app from the Nextcloud app store and checks its
signature. It creates the Deck tables in the PostgreSQL cluster. It stores the
app files in `custom_apps` on the `nextcloud-nextcloud` PVC. The CNPG backup
covers the tables and the restic backup covers the PVC.

A Deck release supports one Nextcloud major version. After a Nextcloud major
upgrade, check that Deck is enabled and install the Deck release for the new
version.

## Operations

### Music volume

The `nextcloud-music` PVC holds the music library exposed in Nextcloud as the
external storage `Musique`:

- `music-pvc.yaml` creates the PVC `nextcloud-music` (200 Gi, `local-path`,
  `ReadWriteOnce`). It is bound to `nuc-i7-gen11`.
- `values.yaml` mounts it at `/mnt/music` in the Nextcloud pod. The path is
  outside `/var/www/html` so Apache never serves the files directly. An init
  container gives `/mnt/music` to `www-data` (uid 33) for writing.

The external storage was created once with `occ` after the first deployment
(`files_external` enabled, group `musique` created with `stephane-klein` as
member, mount `Musique` applied to that group):

```sh
kubectl exec -n nextcloud deploy/nextcloud -c nextcloud -- \
  runuser -u www-data -- php occ app:enable files_external

kubectl exec -n nextcloud deploy/nextcloud -c nextcloud -- \
  runuser -u www-data -- php occ group:add musique
kubectl exec -n nextcloud deploy/nextcloud -c nextcloud -- \
  runuser -u www-data -- php occ group:adduser musique stephane-klein

kubectl exec -n nextcloud deploy/nextcloud -c nextcloud -- \
  runuser -u www-data -- php occ files_external:create Musique local null::null \
    -c datadir=/mnt/music --applicable-group=musique
```

Use `runuser -u www-data -- php occ` rather than `sudo`; the Apache container
does not ship `sudo`. Run `occ files_external:scan 1` if the first listing is
empty.

When Sarah gets a Nextcloud account, add it to the `musique` group (Nextcloud
administration or `occ group:adduser musique <user>`) so she sees the `Musique`
folder. The folder is shared between every member of that group.

The PVC is intentionally absent from `backup/cronjob-backup.yaml`: restic
backs up only the `nextcloud-nextcloud` and `nextcloud-nextcloud-data` claims
and the `sauvegarde/` folders. The CNPG backup keeps only the mount
configuration, not the audio files.

`scripts/destroy.sh` does not remove `nextcloud-music`. Delete it manually
when the music must go:

```sh
kubectl delete pvc nextcloud-music -n nextcloud
```

### Database backups

CNPG runs a nightly barman S3 backup to
`s3://homelab-nextcloud-backups/nextcloud/` at 02:30 Europe/Paris, with 30-day
retention.

```sh
$ mise run //apps/nextcloud:list-backups
$ mise run //apps/nextcloud:backup
```

### File backups

The `nextcloud-data-backup` CronJob runs daily at 03:00 Europe/Paris. It uses
restic to back up the `nextcloud-main` PVC to
`s3://homelab-nextcloud-backups/restic`. This PVC holds the config, custom apps
and themes; the `tmp` directory is excluded. Snapshots are encrypted and
deduplicated. The job keeps 7 daily, 4 weekly and 3 monthly snapshots.

For user files, the job uses a whitelist. It backs up only folders named
`sauvegarde/` under `/nextcloud-data/data/<user>/files/`. Files outside these
folders are not backed up. If no `sauvegarde/` folder exists, the job fails
without creating a snapshot. The Nextcloud files root holds a French
`README.md` that explains this rule to the account owner; this file is not
backed up.

Snapshots created before the whitelist change still contain the whole data
volume and keep the old path list. `restic forget` does not prune them because
they belong to another path group. Delete them by hand once the first
whitelist snapshot is verified.

Trigger a run by hand:

```sh
$ mise run //apps/nextcloud:backup-data
```

Watch the job:

```sh
$ kubectl get jobs -n nextcloud -w
$ kubectl logs job/<job-name> -n nextcloud -c restic
```

### Restore

The database and the files are backed up separately, so a full restore runs
both:

1. Restore the PostgreSQL cluster from the CNPG backup in
   `homelab-nextcloud-backups/nextcloud/`.
2. Stop the Nextcloud Deployment, then restore the `nextcloud-main` volume and
   the `sauvegarde/` folders from the restic snapshot in
   `homelab-nextcloud-backups/restic`. Use the restic password from Gopass.
   Only files that were inside a `sauvegarde/` folder are available.

Check the available snapshots in both places first. The exact restore target
depends on the chosen recovery point.

The CNPG restore brings back the `files_external` configuration for `Musique`.
The music files live on `nextcloud-music`, which is not backed up, so the folder
is empty after a restore if the PVC is missing.

## Upgrading

The chart version is pinned in `helmfile.yaml`. The Nextcloud image tag is
pinned explicitly in `values.yaml`; update it with the chart version when
upgrading Nextcloud. Nextcloud does not support skipping major versions:
upgrade one major version at a time. Check Deck compatibility with the new
Nextcloud version before the upgrade. Run a backup first, then:

```sh
$ mise run //apps/nextcloud:deploy
```

## Destroy

```sh
$ mise run //apps/nextcloud:destroy
```

This removes both Helm releases, the data-backup CronJob and the Secrets
created from Gopass. The two Nextcloud PVCs carry
`helm.sh/resource-policy: keep` and survive; the `nextcloud-music` PVC is not
Helm-managed and also survives. Delete them manually if the data must go. The
backups in `homelab-nextcloud-backups` are never deleted by the destroy script.
