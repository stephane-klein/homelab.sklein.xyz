---
status: accepted
date: 2027-01-01
decision-makers:
  - Stéphane Klein
ai-assistants:
  - DeepSeek V4.1 Flash (OpenCode Go)
discussion: OpenCode session on 2027-01-01
---

# ADR 005 — Keel as temporary image updater before Flux

## Context and Problem Statement

Application images are pinned to explicit tags in the Helmfile values files.
A new image tag is deployed only when the deploy script runs, so a patch
release with security or bug fixes waits for a manual
`mise run //apps/<app>:deploy`.

Kubernetes and k3s have no built-in mechanism to watch a container registry.
The kubelet pulls an image when a Pod starts. A mutable tag in the registry does
not change a Deployment and does not start a rollout. `imagePullPolicy: Always`
only affects the pull when a Pod starts.

The homelab will move to Flux gradually, but the migration has not started.
Services not yet managed by Flux need automatic patch image updates now, to get
security and bug fixes quickly. Minor and major releases can change behaviour
and stay manual. Keel is almost alone in its niche: an in-cluster operator that
patches annotated workloads directly, without Argo CD, Flux or Git write-back.
Its direct patch model is simple, but it creates a difference between the live
cluster and Git.

## Decision Drivers

- Update services on new patch image tags without a manual deploy, so security
  fixes arrive quickly.
- Keep minor and major releases manual for review.
- Keep the current Helmfile workflow while Flux is not deployed.
- Limit the first test to one service.
- Remove Keel service by service as Flux takes over.
- Keep Git as the source of truth for the desired state.
- Keep the resource footprint and the operational overhead low.
- Do not expose an unauthenticated API that can change workloads.

## Considered Options

- Option 1: Keel with a deploy-time drift guard, as a temporary updater before
  Flux.
- Option 2: Argo CD Image Updater.
- Option 3: Flux Image Automation now.
- Option 4: Renovate or Updatecli to update tags in Git.
- Option 5: No automatic image update.

## Decision Outcome

Chosen option: "Option 1 — Keel with a deploy-time drift guard".

Keel runs in namespace `keel` from chart `keel/keel` 1.2.3 (image 0.22.4).
It uses only the Kubernetes provider. The Helm provider is disabled because
workload annotations are enough and Helmfile remains the deployment tool.
Polling is enabled with a default schedule of `@every 1h`.

Keel is enabled on `actual-budget-mcp` first. Its image tag `0.14.0` is an
immutable semver tag. The chart renders these annotations on the Deployment
metadata from the `keel` block in `values.yaml`:

- `keel.sh/policy: patch`
- `keel.sh/trigger: poll`
- `keel.sh/pollSchedule: "@every 1h"`

Keel patches Deployment, StatefulSet, DaemonSet and CronJob images when a new
patch tag exists. Patch releases usually contain security and bug fixes. New
minor and major tags are ignored and need a manual `values.yaml` change and
deploy.

Nextcloud is the second tracked service. The Nextcloud Deployment, the
`nextcloud-cron` CronJob and the Redis StatefulSet use the `patch` policy with
hourly polling. The restic backup CronJob and the CloudNativePG PostgreSQL
image stay manual.

The internal `traefik` Deployment and the public `traefik-public` Deployment
also use the `patch` policy with hourly polling. Their deploy scripts are not
Helmfile based. They render the chart with `helm template` and call the guard
with `--manifests-file` before `helm upgrade --install`.

Before `helmfile apply`, the `actual-budget-mcp` deploy script calls
`scripts/check-keel-image-drift.py`. The script renders the Helmfile manifests,
finds workloads with `keel.sh/policy`, and compares their container images with
the live objects. It stops the deploy with a non-zero exit code when the live
image is newer than the rendered image. An intentional upgrade in Git, with a
rendered image newer than the live image, passes. The error shows the Git image
and the live image. The operator then updates the tag in `values.yaml` and
deploys again.

`KEEL_ALLOW_IMAGE_DRIFT=1` skips the check and applies the Git version. This
is for an intentional rollback. A rollback must remove the `keel` block first,
otherwise Keel updates the workload again at the next poll.

The dashboard is exposed on the internal Traefik ingress at
`https://keel.sklein.internal` with the `homelab-ca` issuer. It uses Keel basic
authentication. The password is stored in Gopass at
`homelab/keel/basic-auth-password` and copied to the `keel-secret` Secret by
the deploy script. The ingress has no Authelia middleware to avoid two login
prompts. Generic forward authentication in the Keel chart requires its
`oauth2-proxy` sidecar, which is too heavy for this temporary dashboard.

Keel is temporary. Before Flux manages a service, its `keel` block is removed
and the guard call is removed from its deploy script. When no service uses
Keel anymore, the guard script and `apps/keel/` are removed.

### Consequences

- Good, because services get patch image updates with security and bug fixes
  without a manual deploy.
- Good, because minor and major releases stay manual and get a review.
- Good, because the drift guard makes the difference between Git and the live
  image visible before the next deploy. Helm does not always rewrite an
  unchanged image tag on upgrade, so without the guard the difference can
  stay hidden.
- Good, because a single annotated service limits the first test.
- Good, because the dashboard helps to verify the tracked images and the update
  history.
- Good, because the transition is simple: remove the annotation, the check call
  and the Keel release.
- Bad, because Keel modifies live objects directly. The live image and
  `values.yaml` differ until the operator copies the new tag into Git.
- Bad, because the guard only runs in deploy scripts that call it. A direct
  `helmfile apply` bypasses it.
- Bad, because the first iteration compares tag strings and only supports
  immutable semver tags. Mutable tags such as `prod` need digest checks.
- Bad, because Keel is a niche project. Its maintenance and release cadence are
  less predictable than the Flux or Argo CD projects.
- Bad, because Keel, Flux and the temporary guard add tooling that will be
  removed later.

## Pros and Cons of the Options

### Option 1 — Keel with a deploy-time drift guard

- Good, because it adds one small operator and works with the existing
  Helmfile scripts.
- Good, because it can be enabled per workload with an annotation.
- Good, because it is removed easily when Flux arrives.
- Bad, because it patches the cluster outside Git and needs the guard and a
  manual tag sync in `values.yaml`.
- Bad, because the project has a small maintainer community.

### Option 2 — Argo CD Image Updater

- Good, because it supports semver, latest, digest and Git write-back.
- Bad, because it requires Argo CD, which is not the target GitOps tool for the
  homelab.

### Option 3 — Flux Image Automation now

- Good, because it is the long-term target and writes image tags back to Git.
- Bad, because the Flux migration has not started. Installing Flux only for
  image updates would make the first step too large.

### Option 4 — Renovate or Updatecli

- Good, because Git stays the source of truth and changes can be reviewed.
- Bad, because it updates files only when its schedule runs. A CI job is still
  needed to deploy the change.
- Bad, because it adds a bot integration with Forgejo and a merge workflow
  before the Flux migration.

### Option 5 — No automatic image update

- Good, because there is no extra component and no drift.
- Bad, because every patch release still waits for a manual deploy.

## More Information

- [Keel documentation](https://keel.sh/docs/)
- [Flux image update guide](https://fluxcd.io/flux/guides/image-update/)
- [Argo CD Image Updater](https://github.com/argoproj-labs/argocd-image-updater)
- [Keel application](../../apps/keel/README.md)
- [Keel operating notes](../agents/keel.md)
