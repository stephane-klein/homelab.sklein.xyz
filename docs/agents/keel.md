# Keel image updates

Keel is the temporary image updater for services that are not yet managed by
Flux. It polls container registries and patches annotated workloads when a new
image tag exists. It is not the long-term deployment tool. Do not enable it on
a workload managed by Flux.

See [`../decisions/2027-01_005-keel-transitional-image-updates.md`](../decisions/2027-01_005-keel-transitional-image-updates.md)
for the rationale.

## Components

- [`apps/keel/`](../../apps/keel/) — Keel Helm release, Secret creation and
  dashboard ingress.
- `scripts/check-keel-image-drift.py` — deploy-time drift guard. Helmfile
  deployments call it before `helmfile apply`. `scripts/deploy-traefik.sh` and
  `scripts/deploy-traefik-public.sh` render the Traefik chart with
  `helm template` and call it with `--manifests-file` and `--namespace`.

Currently managed services:

- `actual-budget-mcp` — policy `patch`.
- `actual-budget` — policy `patch`.
- `rustrak` — policy `patch`.
- `meerkat` — policy `patch`.
- `homepage` — policy `patch`.
- `nextcloud` — policy `patch` on the Deployment, the `nextcloud-cron` CronJob
  and the Redis StatefulSet. The restic backup CronJob and the CNPG PostgreSQL
  image stay manual.
- `maddy` — policy `patch` on the Deployment.
- `nextcloud-mcp` — policy `patch` on the Deployment.
- `traefik` — policy `patch` on the internal ingress Deployment.
- `traefik-public` — policy `patch` on the public ingress Deployment.

For Nextcloud, the Redis StatefulSet sets `keel.sh/matchPreRelease: "false"`.
Bitnami image tags include a Debian revision suffix, so the pre-release text
changes between patch releases.

Keel reads annotations on the workload metadata, for example on a Deployment:

```yaml
metadata:
  name: rustrak
  annotations:
    keel.sh/policy: patch
    keel.sh/trigger: poll
    keel.sh/pollSchedule: "@every 1h"
```

Do not put these annotations on the Pod template. Keel reads the workload
object, not the Pods. The guard supports Deployment, StatefulSet, DaemonSet and
CronJob metadata annotations. For a CronJob it reads the Pod template under
`spec.jobTemplate.spec.template.spec`.

## Add a service to Keel

1. Check that the image uses an immutable semver tag, such as `0.14.0`. Do not
   use a mutable tag such as `prod` or `latest` in this first iteration.
2. Add the annotations on the workload `metadata` in the chart, ideally from
   optional values such as `.Values.keel`. Some charts use chart-specific keys:
   Nextcloud uses `deploymentAnnotations`, `cronjob.cronjob.annotations` and
   `redis.master.annotations`. If the upstream chart does not expose workload
   metadata annotations, add a `strategicMergePatches` entry to the release in
   `helmfile.yaml`. This requires kustomize, declared in the root `mise.toml`.
   See [`apps/homepage/helmfile.yaml`](../../apps/homepage/helmfile.yaml).
3. Add the `keel` block or chart-specific annotation values to the application
   `values.yaml` with `policy`, `trigger` and `pollSchedule`. Use `patch` for `0.x` projects, stateful
   services and charts tied to the image version. Use `minor` only when the
   project follows SemVer and the chart is compatible with automatic minor
   image updates. Major releases always stay manual.
4. Add this call at the start of `scripts/deploy.sh`, after the variable
   validation and before any cluster change:

```bash
echo "  Checking for Keel image drift..."
"$(git rev-parse --show-toplevel)/scripts/check-keel-image-drift.py" --helmfile helmfile.yaml
```

For an application with several Helmfile releases, pass the same `--selector`
as `helmfile apply` and add `--skip-schema-validation` if the deploy needs it.
For a chart deployed directly with `helm upgrade --install`, render it with
`helm template` into a temporary file and call the guard with
`--manifests-file <file> --namespace <namespace>` before the upgrade.

5. Document the change in the application `README.md`.
6. Deploy the application and check that Keel lists its image in the dashboard
   at <https://keel.sklein.internal>. The dashboard login is username
   `stephane` with the password from
   `gopass show -o homelab/keel/basic-auth-password`.
7. Test the guard by comparing the rendered image with the live image. A live
   image newer than the rendered image must stop the deploy before
   `helmfile apply`. An intentional upgrade in Git, with a rendered image newer
   than the live image, must pass.

## Normal update workflow

Keel patches the workload image when a new version allowed by its policy
exists. With `patch`, minor and major versions stay manual and need a tag
change in `values.yaml` and a deploy. On the next deploy after a Keel update,
the guard stops because the live image is newer than the tag in `values.yaml`.
Update the image tag in `values.yaml` to the live tag, then deploy again. The
guard passes and the Helmfile release stays aligned with the cluster.

Use the dashboard to see which images Keel tracks, the policy and the trigger
for each workload, and the update audit log. Change policies in the chart and
in `values.yaml`, not in the dashboard. A change in the dashboard creates
another difference between Git and the cluster.

## Rollback

Keel will update a rolled-back tag again if its annotation remains. To roll
back:

1. Remove the `keel` block from `values.yaml`. This removes the annotation and
   stops Keel from tracking the workload.
2. Set the old image tag in `values.yaml`.
3. Deploy the application.

`KEEL_ALLOW_IMAGE_DRIFT=1` skips the image check for one deploy:

```sh
$ KEEL_ALLOW_IMAGE_DRIFT=1 mise run //apps/actual-budget-mcp:deploy
```

Use this variable only when you accept applying the Git image over the live
image. A direct `helmfile apply` command does not call the guard.

## Migrate a service to Flux

1. Remove the `keel` block from the application `values.yaml`.
2. Remove the `check-keel-image-drift.py` call from `scripts/deploy.sh`.
3. Remove the Keel annotations from the chart template if they are no longer
   needed.
4. Deploy the application, or let Flux apply the desired state.
5. Confirm that Keel no longer lists the image in its dashboard.

Do not let Keel and Flux manage the same workload. Flux reconciles the Git tag,
and Keel would patch the Deployment to a newer tag again.

When no service uses Keel anymore, destroy `apps/keel/` and remove
`scripts/check-keel-image-drift.py`. Update this document and the ADR status at
the same time.

## Limits

- The guard needs `python3`, PyYAML, `helmfile` and `kubectl`.
- The guard compares image tags with SemVer ordering. It does not resolve
  registry digests, so a rewritten mutable tag is not detected. When a tag is
  not semver, any difference between the live and rendered image blocks.
- Polling runs every hour by default. There is no registry webhook.
- Keel needs registry credentials to list tags in a private registry. The first
  iteration only uses public images.
- Keel approvals, notifications and the Helm provider are not enabled.
- The guard only protects the deploy scripts of Keel-managed applications.

## Commands

```sh
$ mise run //apps/keel:deploy
$ mise run //apps/keel:diff
$ mise run //apps/keel:destroy
```

Run the guard alone from an application directory:

```sh
$ "$(git rev-parse --show-toplevel)/scripts/check-keel-image-drift.py" --helmfile helmfile.yaml
```
