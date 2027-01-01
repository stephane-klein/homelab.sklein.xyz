# Actual Budget MCP

[actual-budget-mcp](https://github.com/henfrydls/actual-budget-mcp) is a Model
Context Protocol server for Actual Budget. It runs in the `actual-budget-mcp`
namespace on k3s and talks to the Actual Budget server in the `actual-budget`
namespace.

- Read endpoint: <https://actual-budget-mcp.sklein.internal/mcp>
- Write endpoint: <https://actual-budget-mcp.sklein.internal/mcp-write>
- Namespace: `actual-budget-mcp`
- Node: `nuc-i7-gen11.homelab.stephane-klein.info`
- Internal ingress only (`traefik` class, `homelab-ca` issuer)
- Authentication: Bearer tokens, no Authelia ForwardAuth
- Storage: disposable budget cache on the `actual-budget-mcp-data` PVC

## Chart choice

Upstream publishes a Docker image and a Kubernetes example. It does not publish
a Helm chart. This application uses a small local chart in
[`chart/`](./chart/), like [`apps/actual-budget/`](../actual-budget/).

## Endpoints and tokens

The server exposes the same process on two HTTP paths:

| Endpoint | Token | Access |
|:--|:--|:--|
| `/mcp` | `read-token` | Read, analysis and reports only |
| `/mcp-write` | `write-token` | All tools, including writes |

Sending the read token to `/mcp-write` is refused. Sending the write token to
`/mcp` only gives the read tools.

The write endpoint can modify transactions, categories, payees and rules. Give
it only to the agent or session that needs to make changes.

## Configuration

- **Image**: `ghcr.io/henfrydls/actual-budget-mcp:0.14.0`.
- **Replicas**: one, with `strategy: Recreate`. Two processes must not share the
  same budget cache.
- **Storage**: a 2 Gi `local-path` PVC named `actual-budget-mcp-data`, mounted
  on `/data`. It is a cache of the Actual budget and can be rebuilt from Actual.
- **Security**: the image runs as uid/gid 1000. An init container fixes the
  ownership of a new local-path volume before the server starts.
- **Actual connection**: `ACTUAL_SERVER_URL` points to
  `http://actual-budget.actual-budget.svc.cluster.local:5006` inside the
  cluster. TLS is not needed on this internal service.
- **Actual authentication**: `ACTUAL_SESSION_TOKEN` comes from the Secret key
  `api-key`. With several budgets, the Actual API key must have access to every
  budget in `ACTUAL_BUDGET_IDS`; `homelab/actual-budget-mcp/api-key` has access
  to both.
- **Budgets**: the server serves two budgets in the same process.
  `ACTUAL_BUDGET_ID` is the default Sync ID `ebb88dd8-b54d-4b92-939f-aee205b3d4eb`
  for the `Stéphane` budget. `ACTUAL_BUDGET_IDS` lists both Sync IDs:
  `ebb88dd8-b54d-4b92-939f-aee205b3d4eb` and `1ea7c400-2d22-43be-8f46-d884c44606b7`
  for the `Stéphane - reboot` budget. `ACTUAL_BUDGET_WORKERS` is `2` so both
  budgets stay open. In this mode the server exposes a `list_budgets` tool and
  every tool takes an optional `budget_id`.
- **Allowed hosts**: `ACTUAL_HTTP_ALLOWED_HOSTS` is
  `actual-budget-mcp.sklein.internal`.
- **Probes**: `tcpSocket` on port 3000. Every HTTP path answers `401` without a
  token, so a TCP probe is the correct health check.
- **Resources**: requests `50m` CPU / `512Mi` memory, memory limit `2Gi`.
  With two budgets open, the pod runs the HTTP front end and two Node
  workers, each holding a full budget in memory. A `512Mi` limit caused
  `OOMKilled` restarts while opening a budget. After opening both budgets,
  the working set was `572Mi`. Measure after one week and update
  [`docs/agents/resource-sizing.md`](../../docs/agents/resource-sizing.md).

## Keel image updates

Keel updates this service on patch releases only while it is not managed by
Flux, so security and bug fixes arrive automatically. Minor and major releases
stay manual and need a review before the tag changes in `values.yaml`. The
`keel` block in `values.yaml` adds these annotations to the Deployment:

- `keel.sh/policy: patch`
- `keel.sh/trigger: poll`
- `keel.sh/pollSchedule: "@every 1h"`

The image tag in `values.yaml` must be an immutable semver tag. Mutable tags
such as `prod` are not supported by the drift check.

Before `helmfile apply`, `scripts/deploy.sh` runs
`scripts/check-keel-image-drift.py`. The script blocks the deploy when the live
image is newer than the image rendered by Helmfile. When Keel has already
updated the service, update the tag in `values.yaml` to the live version and
deploy again.

To roll back, first remove the `keel` block from `values.yaml`. This removes the
Keel annotation and stops Keel from updating the service again. Then set the
old image tag and deploy. `KEEL_ALLOW_IMAGE_DRIFT=1` skips the image check when
you need to apply the Git version explicitly.

Remove the `keel` block and the check script call from `scripts/deploy.sh`
before Flux manages this Deployment. See
[`docs/agents/keel.md`](../../docs/agents/keel.md).

## Dependencies

- Internal Traefik (`mise run deploy-traefik`) and cert-manager with the
  `homelab-ca` ClusterIssuer.
- The Actual Budget server in namespace `actual-budget`.
- Netbird DNS wildcard `*.sklein.internal`.

## Secrets

| Gopass entry | Variable | Kubernetes key | Content |
|:---|:---|:---|:---|
| `homelab/actual-budget-mcp/api-key` | `ACTUAL_MCP_API_KEY` | `actual-budget-mcp-secrets/api-key` | Actual API key for both budgets |
| `homelab/actual-budget-mcp/read-token` | `ACTUAL_MCP_READ_TOKEN` | `actual-budget-mcp-secrets/read-token` | Bearer token for `/mcp` |
| `homelab/actual-budget-mcp/write-token` | `ACTUAL_MCP_WRITE_TOKEN` | `actual-budget-mcp-secrets/write-token` | Bearer token for `/mcp-write` |

The `homelab/actual-budget-mcp/stephane-reboot/*` entries created on
2026-12-30 are not used by this deployment.

The Actual 26.12 interface creates API keys for the current budget only. To let a
key reach several budgets, add its `file_id` to `api_key_budgets` in the server
account database (`/data/server-files/account.sqlite` in the `actual-budget`
pod).

Create the read and write tokens once:

```sh
$ mise run //apps/actual-budget-mcp:create-credentials
$ mise run secrets-check
```

The Actual API key is created in the Actual interface: open the budget, then
**Settings → General → Security → API keys → Add key**. Store it in Gopass:

```sh
$ gopass insert -f homelab/actual-budget-mcp/api-key
```

Read a token without printing it to a shared screen:

```sh
$ gopass show -o homelab/actual-budget-mcp/read-token
$ gopass show -o homelab/actual-budget-mcp/write-token
```

## Deploy

```sh
$ mise run //apps/actual-budget-mcp:deploy
```

The task runs `scripts/deploy.sh` through `fnox exec`. The script:

1. Checks for Keel image drift against the live Deployment.
2. Creates the namespace and the `actual-budget-mcp-secrets` Secret.
3. Applies the Helmfile.
4. Restarts the pod on redeploy, so the server reads the current Secret.
5. Waits for the Deployment to be ready.

`mise run //apps/actual-budget-mcp:diff` shows drift.
`mise run //apps/actual-budget-mcp:destroy` removes the release, the cache PVC
and the Secret. Actual keeps the real budget.

If the pod has been killed or restarted while opening a budget, stop the
deployment and clear the `/data` volume before starting it again. The server
re-downloads both budgets from Actual and rebuilds the cache.

## Client configuration

Point an MCP client that supports Streamable HTTP at the read endpoint first:

```json
{
  "mcpServers": {
    "actual-budget": {
      "url": "https://actual-budget-mcp.sklein.internal/mcp",
      "headers": {
        "Authorization": "Bearer <read-token>"
      }
    }
  }
}
```

For changes, add a second server entry named `actual-budget-write` pointing to
`/mcp-write` with the write token. The JSON shape depends on the MCP client; the
two values that matter are the URL and the `Authorization` header.

With two budgets, call `list_budgets` to see the configured Sync IDs, then pass
`budget_id` to any tool to choose the budget. Calls without `budget_id` use the
default budget from `ACTUAL_BUDGET_ID`.

## Categorizing history

1. Export the Actual budget before a bulk change. No automatic backup exists.
2. Use the read endpoint to list uncategorized transactions and group them by
   payee or imported payee.
3. Review the proposed category mapping before applying anything.
4. Use the write endpoint to create rules or update transactions. The server
   previews batch updates of up to 100 transactions and rule applications before
   writing them.
5. Check that no unwanted transactions remain uncategorized.

## Rotating tokens

Write a new value to the Gopass entry with `openssl rand -hex 32`, then run
`mise run //apps/actual-budget-mcp:deploy`. The script updates the Secret and
restarts the pod. The old token stops working after the restart.
