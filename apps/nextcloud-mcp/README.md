# Nextcloud MCP Server

[cbcoutinho/nextcloud-mcp-server](https://github.com/cbcoutinho/nextcloud-mcp-server)
is a Model Context Protocol server for Nextcloud. It exposes tools for Deck,
files, sharing, activity, photos and the other supported Nextcloud apps. It
runs in the `nextcloud-mcp` namespace on k3s and talks to Nextcloud at
`https://nextcloud.sklein.internal`.

- MCP endpoint: <https://nextcloud-mcp.sklein.internal/mcp>
- Namespace: `nextcloud-mcp`
- Node: `nuc-i7-gen11.homelab.stephane-klein.info`
- Internal ingress only (`traefik` class, `homelab-ca` issuer)
- Authentication: Nextcloud Basic Auth pass-through, no Authelia ForwardAuth
- Storage: none, the server is stateless

## Chart choice

Upstream publishes a Helm chart in
[`cbcoutinho/helm-charts`](https://github.com/cbcoutinho/helm-charts). This
application uses chart `nextcloud-mcp-server` 0.112.1 (image
`ghcr.io/cbcoutinho/nextcloud-mcp-server:0.315.0`).

## Configuration

- **Image**: `ghcr.io/cbcoutinho/nextcloud-mcp-server:0.315.0`.
- **Auth mode**: `multi_user_basic`. Every MCP request must send an
  `Authorization: Basic` header. The value is the Nextcloud username and a
  Nextcloud app password. The server forwards these credentials to Nextcloud
  and never stores them.
- **Apps**: all supported Nextcloud app tools are enabled, including the Deck
  tools (`deck_get_boards`, `deck_create_card`, and others).
- **Nextcloud connection**: `NEXTCLOUD_HOST` is
  `http://nextcloud.nextcloud.svc.cluster.local:8080`, the in-cluster
  Nextcloud Service. Nextcloud trusts this hostname through
  `zz-nextcloud-mcp.config.php`. This avoids TLS verification of the private
  `homelab-ca` certificate: Python rejects that CA because it has no keyUsage
  extension.
- **Reverse proxy**: `FORWARDED_ALLOW_IPS` trusts the cluster pod and service
  ranges for the internal Traefik ingress.
- **Storage**: the pass-through mode keeps no state. `/app/data` and `/tmp`
  use `emptyDir` volumes, so there is no PVC and no backup.
- **Resources**: requests `50m` CPU / `256Mi` memory, limits `1000m` CPU /
  `1Gi` memory. This is provisional. Measure after one week and update
  [`docs/agents/resource-sizing.md`](../../docs/agents/resource-sizing.md).
- **Semantic search and webhooks**: disabled. They need extra services and
  secrets that this deployment does not use.

## Keel image updates

Keel updates this service on patch releases only while it is not managed by
Flux. The upstream chart does not expose annotations on the Deployment
metadata, so `helmfile.yaml` uses `strategicMergePatches` to add:

- `keel.sh/policy: patch`
- `keel.sh/trigger: poll`
- `keel.sh/pollSchedule: "@every 1h"`

The image tag in `values.yaml` is pinned to `0.315.0`. Minor and major
releases stay manual and need a change in `values.yaml`.

Before `helmfile apply`, `scripts/deploy.sh` runs
`scripts/check-keel-image-drift.py`. The script blocks the deploy when the live
image is newer than the image rendered by Helmfile. When Keel has already
updated the service, update the tag in `values.yaml` to the live version and
deploy again.

To roll back, remove the `strategicMergePatches` entry from `helmfile.yaml`,
then set the old image tag and deploy. `KEEL_ALLOW_IMAGE_DRIFT=1` skips the
image check when you need to apply the Git version explicitly.

Remove the `strategicMergePatches` entry and the check script call from
`scripts/deploy.sh` before Flux manages this Deployment. See
[`docs/agents/keel.md`](../../docs/agents/keel.md).

## Dependencies

- Internal Traefik (`mise run deploy-traefik`) and cert-manager with the
  `homelab-ca` ClusterIssuer.
- Nextcloud at `https://nextcloud.sklein.internal`, with the Deck app installed
  for the Deck tools. Nextcloud trusts the in-cluster Service hostname through
  `apps/nextcloud/values.yaml`.
- Netbird DNS wildcard `*.sklein.internal`.
- kustomize, declared in the root `mise.toml`, for the Helmfile
  `strategicMergePatches`.

## Deploy

```sh
$ mise run //apps/nextcloud-mcp:deploy
```

The script checks for Keel image drift, creates the namespace, applies the
Helmfile and waits for the Deployment. It needs no Gopass secret: every client
sends its own Nextcloud credentials.

## Client configuration

Create a Nextcloud app password in **Settings → Security → Devices & sessions**.
Use a dedicated app password for each MCP client when possible. Then add the
server to the client configuration:

```json
{
  "mcpServers": {
    "nextcloud": {
      "url": "https://nextcloud-mcp.sklein.internal/mcp",
      "headers": {
        "Authorization": "Basic <base64(username:app-password)>"
      }
    }
  }
}
```

Generate the header value on the client machine without printing it to a
shared screen:

```sh
$ printf '%s' 'stephane-klein:app-password' | base64 -w0
```

The exact JSON shape depends on the MCP client. The two values that matter are
the URL and the `Authorization` header.

The `/mcp` endpoint requires the header. The `/health/live` and `/health/ready`
endpoints do not. Browser-based MCP clients also need their origin in
`CORS_ALLOW_ORIGINS`; command-line and IDE clients send no `Origin` header and
work without this setting.

## Security notes

The ingress has no Authelia ForwardAuth, because MCP clients cannot complete an
interactive login. The endpoint is reachable only through the internal Traefik
ingress on the Netbird VPN.

The server acts as the Nextcloud account in the Basic Auth header. It can read
and modify the data that account can access, including Deck boards and cards.
Use a dedicated Nextcloud app password, and revoke it in Nextcloud if it leaks.
In this deployment every supported tool is enabled. To remove specific tools
later, set `MCP_DISABLED_TOOLS` in `extraEnv` in `values.yaml`.

## Operations

```sh
$ mise run //apps/nextcloud-mcp:diff
$ mise run //apps/nextcloud-mcp:destroy
```

The destroy script removes the Helm release. No user data is deleted.
