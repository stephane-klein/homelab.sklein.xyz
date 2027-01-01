# Homepage

[Homepage](https://gethomepage.dev/) is the application dashboard for the
homelab.

- UI: <https://homepage.sklein.internal>
- Namespace: `homepage`
- Chart: `jameswynn/homepage` 2.1.0 (repository `https://jameswynn.github.io/helm-charts`)

## Layout

- `helmfile.yaml`, `values.yaml` — Helm release in namespace `homepage`.
  `helmfile.yaml` also carries the Keel annotations through a
  `strategicMergePatches` entry.
- `scripts/deploy.sh` — check for Keel image drift, apply the Helmfile, then
  wait for the deployment roll-out.
- `scripts/destroy.sh` — `helmfile destroy` for this release only.
- `scripts/diff.sh` — show the Helm diff against the cluster.

Homepage has no secret, so this app has no `fnox.toml` file.

## Configuration

The values file contains the ingress, the image tag, the resources and the
Homepage configuration.

The Storage widget reads the host `/var` directory. The values declare a
`hostPath` volume named `host-var` and mount it read-only at `/host/var`.
This replacement keeps the mount declarative, so the deploy script needs no
`kubectl patch` command.

## Keel image updates

Keel updates Homepage patch releases while it is not managed by Flux. The
upstream chart does not expose annotations on the Deployment metadata, so
`helmfile.yaml` uses `strategicMergePatches` to add:

- `keel.sh/policy: patch`
- `keel.sh/trigger: poll`
- `keel.sh/pollSchedule: "@every 5m"`

The image tag is `v2.11.0`. Minor releases stay manual: change the tag in
`values.yaml` and deploy. Keel only moves between patch releases in the same
`Major.Minor` series.

Before `helmfile apply`, `scripts/deploy.sh` runs
`scripts/check-keel-image-drift.py`. The script blocks the deploy when the live
image is newer than the image rendered by Helmfile. When Keel has already
updated the service, update the tag in `values.yaml` to the live version and
deploy again.

To roll back, remove the `strategicMergePatches` entry from `helmfile.yaml`,
then set the old image tag and deploy. `KEEL_ALLOW_IMAGE_DRIFT=1` skips the
image check when you need to override the rendered image.

Remove the `strategicMergePatches` entry and the check script call from
`scripts/deploy.sh` before Flux manages this Deployment. See
[`docs/agents/keel.md`](../../docs/agents/keel.md).

## Dependencies

- Internal Traefik with the `traefik` ingress class.
- cert-manager with the `homelab-ca` ClusterIssuer.
- The `forwardauth-authelia` middleware from Authelia.
- kustomize, declared in the root `mise.toml`, for the Helmfile
  `strategicMergePatches`.

## Deploy

```sh
$ mise run //apps/homepage:deploy
```

## Diff

```sh
$ mise run //apps/homepage:diff
```

## Destroy

```sh
$ mise run //apps/homepage:destroy
```
