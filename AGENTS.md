# Agent Instructions

## Language Policy

- **All project content must be in English**: source code, comments, commit messages, and documentation.
- **Human conversations in OpenCode remain in French**.

## Repository Scope

This repository documents and deploys only the workloads it manages.

- Mention only the projects and components deployed by this repository.
- Do not mention projects hosted on the homelab that are not deployed by this repository.
- Do not include their names, namespaces, links, resource settings or recommendations in documentation, comments, commit messages or agent notes.

## Safety Rules

- **Never run any `destroy-*` script or `helmfile destroy` command without explicit user confirmation** in the same conversation turn. Always ask first.
- If you must run `helmfile destroy`, always use `--selector name=<release>` to target only one release.
- When in doubt about a command's destructiveness, ask before executing.

## Architecture Overview

This project provisions Fedora CoreOS bare-metal servers, runs a two-node k3s
cluster across them, and manages the Netbird VPN mesh that connects everything.

### Netbird management with OpenTofu

[Netbird](https://netbird.io/) provides the WireGuard-based VPN mesh for all
devices (servers, laptops, phones) in the homelab. The network configuration is
managed declaratively with [OpenTofu](https://opentofu.org/) via the
[terraform-provider-netbird](https://github.com/netbirdio/terraform-provider-netbird).

Key choices:

- **OpenTofu over Terraform** — fully open-source (Apache 2.0), community-driven
  under Linux Foundation governance.
- **Local state backend** — `terraform.tfstate` at the project root (gitignored).
- **Provider version pinned** — `~> 0.0.9` in `versions.tf`.
- **Manual workflow** — `tofu init`, then `mise run tofu-plan` and
  `mise run tofu-apply` are run manually.

### Resource structure

- **`homelab-servers`** group — the homelab servers (the two NUCs and `incus-server1`).
- **`user-devices`** group — personal devices (fp5 phone, t14s laptop).
- Policies enforce unidirectional access: user devices reach servers, servers
  cannot initiate connections to user devices.
- **Netbird SSH proxy** (`ssh_enabled`, `netbird-ssh` protocol) avoids manual
  SSH key distribution — user identities are managed in Netbird.
- **Setup keys** are created by `tofu apply` and extracted via `tofu output -raw`.

### k3s cluster

[k3s](https://k3s.io/) is the single runtime platform for all services. It is
installed post-OS via the official `get.k3s.io` script, driven by
`scripts/deploy-k3s.sh`.

- **nuc-i7-gen11** — control-plane (server), k3s single-server mode with the
  default **kine/SQLite** datastore
  (`/var/lib/rancher/k3s/server/db/state.db`), not embedded etcd
- **Secrets encryption at rest** — `secrets-encryption: true` is set in the k3s
  config. The AES-CBC key lives in the datastore bootstrap data and in
  `cred/encryption-config.json` on the control-plane. Control-plane backups
  (`./scripts/backup-k3s-control-plane.sh` → `backups/`) plus the cluster token
  (`homelab/k3s_token`) are how the cluster can be restored
  (`./scripts/restore-k3s-control-plane.sh`).
- **nuc-i3-gen5** — worker (agent)
- **Netbird-local networking** — k3s binds on the Netbird VPN IP (`wt0`)
  interface. systemd units have `After=netbird.service` so the cluster only
  starts after the VPN is up.
- **Built-in components disabled** — embedded Traefik and ServiceLB are turned
  off; two standalone Traefik instances deployed via Helm serve as ingress
  controllers (internal on Netbird VPN, public on IPv6 and IPv4).
  See [Internal (Netbird VPN) Ingress](#internal-netbird-vpn-ingress) and
  [Public Internet Ingress](#public-internet-ingress) sections in README.md.
- **Two ingress controllers** — one internal on the Netbird VPN IP
  (`traefik` ingressClass, private CA) and one public on the static
  IPv6 address `::1000` and on the LAN IPv4 address `192.168.1.126`
  (`traefik-public` ingressClass, Let's Encrypt via
  Cloudflare DNS-01, external-dns for automatic A and AAAA records).
  **Default opt-in:** services use `ingressClassName: traefik` (internal);
  public exposure requires explicit `ingressClassName: traefik-public`.
- **Deployment pattern** — **Helmfile is preferred over raw `helm upgrade
  --install`** whenever possible (see [why](https://notes.sklein.xyz/2025-05-01_1622/)). New workloads should use Helmfile. Existing
  `helm upgrade --install` scripts are candidates for migration. See the
  [Helmfile](#helmfile) section below.

### Secrets

Gopass stores the values. Fnox declares the references and injects them into a
command. The root `fnox.toml` holds infrastructure secrets; each application
has its own `fnox.toml` with `root = true`. Deploy scripts read environment
variables and never call Gopass. Credential-creation tasks write with `fnox set`. Run
`mise run secrets-check` before a deployment session. See
[`docs/agents/secrets.md`](docs/agents/secrets.md).

### Incus server

`incus-server1` is a Fedora CoreOS host outside the k3s cluster. It runs
[Incus](https://linuxcontainers.org/incus/) with a thin LVM pool and hosts LXC
containers and QEMU VMs, including the Forgejo Actions runner
([`apps/forgejo/runner/`](apps/forgejo/runner/)). The host is provisioned from
[`incus-server1/`](incus-server1/) with the same CoreOS ISO workflow as the
NUCs. The host joins the `homelab-servers` Netbird group; its instances join the
`incus` group.

### Public Internet Ingress

The public-facing Traefik (`traefik-public`) binds on the static IPv6
address `2001:861:8b91:6620::1000` and on the LAN IPv4 address `192.168.1.126`
via hostNetwork. Services opt-in with `ingressClassName: traefik-public`.
TLS is automated via Let's Encrypt (DNS-01, Cloudflare API token in Gopass,
injected by fnox), and DNS records are managed by external-dns (watches
Ingress resources, creates A and AAAA records in Cloudflare).

The Bouygues Bbox has two manual IPv4 NAT/PAT rules that forward TCP 80 and
443 to `192.168.1.126`. Its remote administration is disabled. The OpenWrt AP
is the only DHCP server and reserves `192.168.1.126` for `nuc-i7-gen11`, the
public ingress node. See [`docs/agents/bbox.md`](docs/agents/bbox.md).

The `traefik-public` entrypoints (`websecure` and `websecure4`) apply
CrowdSec, a 20 req/s rate limit, a 20 MiB request body limit and security
headers, with TLS 1.2 as the minimum.
The Traefik chart is pinned to 43.4.0 in `scripts/deploy-traefik-public.sh`.
Metrics are exposed on `192.168.1.126:9102` and shown in the `Traefik public`
Grafana dashboard, including request rate, latency, bandwidth and upload share.
See [`docs/agents/traefik-public.md`](docs/agents/traefik-public.md).

### Grafana

[Grafana](https://grafana.com/) is a dashboard visualization tool deployed via
Helmfile (`helmfile/helmfile.yaml.gotmpl`) at `https://grafana.sklein.internal`
(protected by Authelia — all `*.sklein.internal` subdomains are behind
`ForwardAuth`). Scripts interact with the Grafana API bypassing Authelia via
`kubectl port-forward -n grafana svc/grafana`, since the internal k8s service
does not require authentication. Dashboards are provisioned from JSON files in
`grafana/dashboards/` via ConfigMaps labeled `grafana_dashboard: "1"`.

### Secret detection with betterleaks

[Betterleaks](https://github.com/betterleaks/betterleaks) prevents committing
secrets accidentally. It runs as:

- **Git pre-commit hook** (`git-hooks/pre-commit`) — checks staged files on `git commit`.
- **`mise run betterleaks-check-push`** — scan the whole project before `jj git push`.
- **`jj publish`** — local alias that updates the `main` bookmark, runs betterleaks, then pushes.

Configuration:

- `.betterleaks.toml` — extends default rules with a `prefilter` for known safe
  paths (`certs/`, `*.tfstate*`, `.jj/`, `.git/`, local rendered files) and a
  `filter` for the safe placeholder values in `scripts/deploy-authelia-demo.sh`.
  The temporary `.secret` prefilter entry is removed once the local `.secret`
  file is deleted after migration.
- Betterleaks is installed via `mise` and pinned to version `2.0.3`.

Setup (one-time, after clone):

```
mise install
mise run setup-git-hooks
mise run setup-jj-alias
```

## Application layout

Each application lives in its own self-contained directory under `apps/<app>/`
(helmfile, values, deploy/destroy scripts, mise tasks, README). See
[`docs/agents/helmfile-apps.md`](docs/agents/helmfile-apps.md) for the full
pattern. Legacy services not yet migrated still use
`helmfile/helmfile.yaml.gotmpl` with values in `helmfile/values/`. All services
deploy as k3s workloads via Helm. The `scripts/` directory contains only
executable scripts.

Host provisioning lives outside `apps/`: `nuc-i3-gen5/`, `nuc-i7-gen11/` and
`incus-server1/` each contain the CoreOS ISO build for one machine.

### Helmfile

[Helmfile](https://helmfile.readthedocs.io/) is for Helm what `docker-compose.yml`
is for Docker — a declarative way to define, version, and apply Helm releases.
It is the preferred deployment method over raw `helm upgrade --install`.

New applications define their own `apps/<app>/helmfile.yaml` (single release)
with `values.yaml` alongside. Deploy/destroy run as
`helmfile -f apps/<app>/helmfile.yaml apply|destroy`. See
[`docs/agents/helmfile-apps.md`](docs/agents/helmfile-apps.md).

### Authelia

[Authelia](https://www.authelia.com/) provides SSO authentication before
Traefik via a `ForwardAuth` middleware. It runs as a k3s workload in the
`authelia` namespace, deployed via `mise run //apps/authelia:deploy`.
Configuration lives in `apps/authelia/`. Access control rules use a wildcard
(`*.sklein.internal`, `one_factor`) so any new subdomain is automatically
protected.

### Provisioning workflow

1. `mise run secrets-check` — verify the Gopass entries; on a fresh install, the entries created by the application credential-creation tasks are reported missing until those tasks run
2. `mise run tofu-plan` then `mise run tofu-apply` — apply the Netbird and Scaleway configuration
3. `mise run iso-nuc-i3`, `mise run iso-nuc-i7` and `mise run //incus-server1:create-custom-iso` — build the Fedora CoreOS ISOs; the setup keys are read from the OpenTofu state
4. `mise run deploy-k3s` — install k3s (server + agent) over SSH
5. `mise run deploy-traefik` — deploy internal Traefik + cert-manager + private CA
6. `mise run deploy-traefik-public` — deploy public Traefik on IPv6 and IPv4
7. `mise run deploy-cert-manager-issuer-public` — deploy the Let's Encrypt ClusterIssuer (DNS-01 via Cloudflare)
8. `mise run deploy-external-dns` — deploy external-dns for automatic Cloudflare DNS records

## Supplementary Documentation

- [`docs/agents/`](docs/agents/) — operational snapshots of subsystems (loaded on demand by the agent)
- [`docs/agents/helmfile-apps.md`](docs/agents/helmfile-apps.md) — per-application Helmfile deployment pattern
- [`docs/agents/resource-sizing.md`](docs/agents/resource-sizing.md) — Kubernetes CPU and memory sizing policy and audit
- [`docs/agents/secrets.md`](docs/agents/secrets.md) — Gopass and Fnox secret management
- [`docs/decisions/`](docs/decisions/) — architecture decision records
- [`docs/runbooks/`](docs/runbooks/) — operational runbooks (maintenance, recovery, one-shot procedures)
- `.opencode/skills/new-decision/` — skill for creating new decision records
