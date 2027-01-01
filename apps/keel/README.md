# Keel

[Keel](https://keel.sh/) is a temporary image updater for services that are not
yet managed by Flux. It updates annotated Deployments, StatefulSets, DaemonSets
and CronJobs when a newer image tag is available.

- Dashboard: <https://keel.sklein.internal>
- Namespace: `keel`
- Chart: `keel/keel` 1.2.3 (repository `https://charts.keel.sh`)
- Image: `ghcr.io/keel-hq/keel` 0.22.4

Keel is not the long-term deployment tool for the homelab. Flux Image
Automation will replace it for each service as the migration to Flux moves
forward. See [`docs/agents/keel.md`](../../docs/agents/keel.md) for the
operating procedure.

## Layout

- `helmfile.yaml`, `values.yaml` — Helm release in namespace `keel`.
- `fnox.toml` — Gopass entry for the dashboard password.
- `scripts/create-credentials.sh` — create the dashboard password in Gopass
  when it is missing.
- `scripts/deploy.sh` — create the namespace and the `keel-secret` Secret, apply
  the Helmfile and wait for the Deployment.
- `scripts/destroy.sh` — `helmfile destroy` and delete the Secret.
- `scripts/diff.sh` — show the Helm diff against the cluster.
- `mise.toml` — deploy, destroy, diff and credential tasks.

## Configuration

- **Provider**: the Helm provider is disabled. Keel only uses the Kubernetes
  provider, driven by `keel.sh/policy` annotations on workloads. Helmfile
  remains the source of truth.
- **Polling**: enabled with a default schedule of `@every 1h`. A workload can
  override it with `keel.sh/pollSchedule`.
- **Resources**: requests `25m` CPU / `64Mi` memory, memory limit `128Mi`, no
  CPU limit. These values are provisional. Measure them after one week and
  update [`docs/agents/resource-sizing.md`](../../docs/agents/resource-sizing.md).
- **Persistence**: enabled with a 1Gi `local-path` PVC named `keel`, mounted on
  `/data`. Keel keeps its SQLite database there, so update history, statistics
  and approvals survive Pod restarts. The Pod is pinned to `nuc-i7-gen11`
  because `local-path` volumes are node-bound. The Deployment uses the
  `Recreate` strategy so two Pods never write to the same SQLite database during
  a rollout. `mise run //apps/keel:destroy` removes the PVC and its history.
- **Dashboard access**: internal Traefik ingress at
  `https://keel.sklein.internal` with the `homelab-ca` issuer. Keel has its own
  basic authentication. The ingress has no Authelia middleware, so the browser
  shows only one login prompt. The chart supports a generic forward-auth header
  only through its `oauth2-proxy` sidecar. That sidecar is not used.
- **CoreDNS**: no rewrite is needed for `keel.sklein.internal`. Browsers reach
  it through Netbird DNS, and no pod needs to call the dashboard by hostname.

The dashboard login uses username `stephane`, configured by
`basicauth.user` in `values.yaml`. The password is stored in Gopass at
`homelab/keel/basic-auth-password` and exposed to `scripts/deploy.sh` as
`KEEL_BASIC_AUTH_PASSWORD`. Read it with:

```sh
$ gopass show -o homelab/keel/basic-auth-password
```

The deploy script creates the `keel-secret` Secret with the
`BASIC_AUTH_PASSWORD` key. The chart requires a non-empty `basicauth.password`
value in `values.yaml`; the `managed-by-keel-secret` placeholder satisfies this
check and is not used when `secret.create` is `false`.

## Deploy

Create the password once, check the Gopass entries, then deploy:

```sh
$ mise run //apps/keel:create-credentials
$ mise run secrets-check
$ mise run //apps/keel:deploy
```

## Diff and destroy

```sh
$ mise run //apps/keel:diff
$ mise run //apps/keel:destroy
```

## Dependencies

- Internal Traefik with the `traefik` ingress class.
- cert-manager with the `homelab-ca` ClusterIssuer.
- Network access from the cluster to the container registries that Keel polls.
