# Homepage

[Homepage](https://gethomepage.dev/) is the application dashboard for the
homelab.

- UI: <https://homepage.sklein.internal>
- Namespace: `homepage`
- Chart: `jameswynn/homepage` 2.1.0 (repository `https://jameswynn.github.io/helm-charts`)

## Layout

- `helmfile.yaml`, `values.yaml` — Helm release in namespace `homepage`.
- `scripts/deploy.sh` — apply the Helmfile, then wait for the deployment roll-out.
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

## Dependencies

- Internal Traefik with the `traefik` ingress class.
- cert-manager with the `homelab-ca` ClusterIssuer.
- The `forwardauth-authelia` middleware from Authelia.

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
