# homelab.sklein.xyz

The methods used in this repository are based on the content of [`atomic-os-playground`](https://github.com/stephane-klein/atomic-os-playground).

This repository contains the configuration files and scripts to create a bootable USB key for
automated and unattended Fedora CoreOS installation, on the following homelab servers:

- [`NUC i3 gen 5`](https://notes.sklein.xyz/Serveur%20NUC%20i3%20gen%205/)
- [`NUC i7 gen 11`](https://notes.sklein.xyz/Serveur%20NUC%20i7%20gen%2011/)
- [`Incus server 1`](./incus-server1/README.md) — Tuxedo InfinityFlex 14 Gen1

<img src="homelab-picture.jpg" alt="Homelab overview" width="600">

Installation characteristics:

- Use Fedora CoreOS atomic distribution
- `/var/` mutable volume is encrypted with LUKS and unlocked with TPM2 on the NUC servers (Tang coming soon)
- Servers automatically join the [Netbird](https://netbird.io/) VPN mesh network (managed by OpenTofu)

Deployed services:

- **Network**
  - [Netbird](https://github.com/netbirdio/netbird) VPN mesh (managed by OpenTofu)
- **Kubernetes cluster**
  - [k3s](https://github.com/k3s-io/k3s) multi-node
  - [Traefik](https://github.com/traefik/traefik) — internal (Netbird VPN, `traefik` ingressClass)
  - [Traefik](https://github.com/traefik/traefik) — public (IPv6 and IPv4, `traefik-public` ingressClass)
  - [cert-manager](https://github.com/cert-manager/cert-manager) (TLS: private CA + Let's Encrypt DNS-01 via Cloudflare)
  - [external-dns](https://github.com/kubernetes-sigs/external-dns) (automatic A and AAAA in Cloudflare for public Ingress)
  - [Authelia](https://github.com/authelia/authelia) (SSO authentication)
  - [CrowdSec](https://github.com/crowdsecurity/crowdsec) (IP reputation / IPS for the public Traefik ingress)
  - [CloudNativePG](https://cloudnative-pg.io/) (PostgreSQL operator with backup to Scaleway Object Storage)
  - [External Secrets Operator](https://external-secrets.io/) (cross-namespace secret sharing)
  - [Keel](https://keel.sh/) — temporary automatic image updates for services not yet managed by Flux (dashboard at `https://keel.sklein.internal`)
- **Virtualization**
  - [Incus](https://linuxcontainers.org/incus/) on `incus-server1` — LXC containers and QEMU VMs on a thin LVM pool, outside k3s
- **Environment monitoring**
  - [Mosquitto](https://mosquitto.org/) — MQTT broker for IoT sensor data
  - [Zigbee2MQTT](https://www.zigbee2mqtt.io/) — Zigbee coordinator at `https://zigbee2mqtt.sklein.internal`
  - MQTT → VictoriaMetrics bridge (Python, deployed as k8s Deployment)
  - **Hardware**:
    - [SONOFF ZBDongle-E](https://sonoff.tech/fr-fr/products/sonoff-zigbee-3-0-usb-dongle-plus-zbdongle-e) — USB Zigbee coordinator (EFR32MG21, `ember` driver), plugged on `nuc-i7-gen11`
    - 2× [SONOFF SNZB-02D](https://sonoff.tech/fr-fr/products/sonoff-snzb-02d-zigbee-lcd-smart-temperature-humidity-sensor) — temperature & humidity sensors with LCD display (Zigbee 3.0, CR2450 battery)
- **AI / Agent memory**
  - [Hindsight](https://github.com/vectorize-io/hindsight) at `https://hindsight.sklein.internal`
    — agent memory system with pgvector + pg_search (ParadeDB)
- **Mail**
  - [Maddy](https://github.com/foxcpp/maddy) at `mail.stephane-klein.info` — receive-only SMTP and IMAP server for mail forwarded from Fastmail and Gmail. There is no antivirus or antispam. Agents read the mailbox with a local read-only IMAP MCP.
- **Budget**
  - [Actual Budget](https://actualbudget.org/) at `https://actual.sklein.internal` — envelope budgeting, with OpenID Connect through Authelia (`two_factor`). SQLite on local-path, daily encrypted restic backups to Scaleway S3.
- **Project management**
  - [Kaneo](https://kaneo.app/) at `https://kaneo.sklein.internal` — self-hosted Kanban and project management with built-in MCP, Fastmail SMTP and a CloudNativePG database (under evaluation against Nextcloud Deck, no backup yet)
- **Software development**
  - [Forgejo](https://forgejo.org/) at `https://forgejo.sklein.internal` — self-hosted
    Git forge (repositories, issues, pull requests, wiki) with its own
    CloudNativePG database, plus the **private container registry**
    (`forgejo.sklein.internal/stephane-klein/...` and **Forgejo Actions** CI
    executed by a runner LXC instance on incus-server1
    ([`apps/forgejo/runner/`](apps/forgejo/runner/README.md))
- **Application dashboard**
  - [Homepage](https://gethomepage.dev/) at `https://homepage.sklein.internal`
    — central dashboard with Kubernetes resources, per-node CPU/RAM/disk metrics
    via VictoriaMetrics PromQL, and a disk gauge for `/var`
- **Monitoring**
  - [VictoriaMetrics](https://github.com/VictoriaMetrics/VictoriaMetrics) (metric store)
  - [vmagent](https://github.com/VictoriaMetrics/VictoriaMetrics) (metric scraping)
  - [kube-state-metrics](https://github.com/kubernetes/kube-state-metrics) (cluster state metrics)
  - [Trivy Operator](https://aquasecurity.github.io/trivy-operator/) (container image vulnerability scanning)
  - [prometheus-node-exporter](https://github.com/prometheus/node_exporter) (per-node system metrics)
  - [Grafana](https://github.com/grafana/grafana) (dashboards)

## Hardware

The physical inventory of the homelab. Each machine has its own README with
its provisioning details:

- [`nuc-i3-gen5/README.md`](./nuc-i3-gen5/README.md)
- [`nuc-i7-gen11/README.md`](./nuc-i7-gen11/README.md)
- [`incus-server1/README.md`](./incus-server1/README.md)
- [`openwrt-ap/README.md`](./openwrt-ap/README.md)

| Device | Role | Model and specs | Notes |
|---|---|---|---|
| `nuc-i7-gen11` | k3s control-plane | Intel NUC11PAH, Core i7-1165G7, 32 GB RAM, 1 TB NVMe SSD | LUKS + TPM2, NanoKVM, Zigbee coordinator |
| `nuc-i3-gen5` | k3s worker | Intel NUC5i3MYHE, Core i3-5010U, 8 GB RAM, 120 GB SSD | LUKS + TPM2 |
| `incus-server1` | Incus host | Tuxedo InfinityFlex 14 Gen1, Core i5-1335U, Iris Xe | USB Ethernet adapter (Realtek RTL8153), thin LVM pool |
| switch | Wired LAN | Netgear GS308EP, 8 Gigabit ports, PoE+ on all 8 ports, 62 W PoE budget | Managed Plus switch |
| Wi-Fi access point | Wi-Fi access | Xiaomi Mi Router 4A Gigabit Edition, MediaTek MT7621, 128 MB RAM, 16 MB flash | Runs OpenWrt |
| Bbox | Internet gateway | Bouygues Bbox | IPv4 NAT and IPv6 routing |

```text
                    Internet
                       |
                 Bouygues Bbox
                 192.168.1.254
                 IPv4 NAT, IPv6
                       |
                 Netgear GS308EP
                 192.168.1.0/24
                       |
     +-----------+-----+-----+-----------+
     |           |           |           |
nuc-i7-gen11 nuc-i3-gen5 incus-server1  Xiaomi AP
                                       DHCP, DNS, Wi-Fi
```

### Peripherals and other devices

- [NanoKVM](https://wiki.sipeed.com/hardware/en/kvm/NanoKVM/quick_start.html) — KVM over IP, plugged into the USB and HDMI ports of `nuc-i7-gen11`
- [SONOFF ZBDongle-E](https://sonoff.tech/fr-fr/products/sonoff-zigbee-3-0-usb-dongle-plus-zbdongle-e) — USB Zigbee coordinator (EFR32MG21, `ember` driver), plugged on `nuc-i7-gen11`
- 2× [SONOFF SNZB-02D](https://sonoff.tech/fr-fr/products/sonoff-snzb-02d-zigbee-lcd-smart-temperature-humidity-sensor) — Zigbee temperature and humidity sensors with LCD display
- Samsung The Frame 43" (TQ43LS03BGUXXC, 2022) — living-room television, wired network, used as a display by [`apps/tv-browser/`](./apps/tv-browser/README.md)
- Google Chromecast — plugged into the HDMI 2 port of the television

## Applications

Each application is a self-contained directory under
[`apps/`](./apps/). The migration from the monolithic
`helmfile/helmfile.yaml.gotmpl` is in progress (see
[ADR 001](docs/decisions/2026-08_001-per-app-helmfile-directories.md)).

- [`apps/toggl-pg-mirror/`](./apps/toggl-pg-mirror/) — mirrors Toggl time entries to PostgreSQL
- [`apps/crowdsec/`](./apps/crowdsec/) — CrowdSec [LAPI](https://docs.crowdsec.net/docs/local_api/intro/) + agent (protects the public Traefik ingress), including the blocklist-import CronJob for external threat feeds
- [`apps/searxng/`](./apps/searxng/) — private metasearch engine (SearXNG) at `https://searxng.sklein.internal`
- [`apps/forgejo/`](./apps/forgejo/) — self-hosted Git forge (Forgejo) + its private CloudNativePG database at `https://forgejo.sklein.internal`
  - [`apps/forgejo/runner/`](./apps/forgejo/runner/) — Forgejo Actions CI runner (LXC instance on incus-server1) + build of its Fedora image
- [`apps/tv-browser/`](./apps/tv-browser/) — web browser on the living-room Samsung The Frame (LXC instance on incus-server1, sway + LibreWolf, phone control over VNC)
- [`apps/desktop/`](./apps/desktop/) — minimal GNOME desktop with Chrome on incus-server1 (LXC instance, headless Wayland session, VNC and RDP)
- [`apps/the-artifact/`](./apps/the-artifact/) — self-hosted hosting for the HTML pages coding agents publish over MCP, at `https://artifact.stephane-klein.info` (with its own CloudNativePG database and RustFS bucket)
- [`apps/notes.sklein.xyz/`](./apps/notes.sklein.xyz/) — Notes site (`sklein-pkm-engine`) at `https://notes.sklein.xyz` (Elasticsearch, webapp and nginx on k3s; staging deployment files under [`apps/notes.sklein.xyz/staging/`](./apps/notes.sklein.xyz/staging/))
- [`apps/sklein.xyz/`](./apps/sklein.xyz/) — personal site `https://sklein.xyz` with its `stephane-klein.info` aliases, plus GoatCounter at `https://stats.sklein.xyz` and the `archives.sklein.xyz` and `data.sklein.xyz` sites (SvelteKit webapp, nginx and PostgreSQL on k3s)
- [`apps/nextcloud/`](./apps/nextcloud/) — Nextcloud file sync and share at `https://nextcloud.sklein.internal` (with its own CloudNativePG database, Redis and backups on Scaleway Object Storage)
- [`apps/nextcloud-mcp/`](./apps/nextcloud-mcp/) — Nextcloud MCP server at `https://nextcloud-mcp.sklein.internal` (all Nextcloud app tools including Deck, Nextcloud Basic Auth pass-through)
- [`apps/hindsight/`](./apps/hindsight/) — Hindsight agent memory system at `https://hindsight.sklein.internal` (with its own ParadeDB/CNPG database and logical backups on Scaleway Object Storage)
- [`apps/prosody/`](./apps/prosody/) — Prosody 13 XMPP server at `xmpp.stephane-klein.info` (TLS direct on port 443, accounts stored in Gopass)
- [`apps/maddy/`](./apps/maddy/) — Maddy receive-only SMTP and IMAP server at `mail.stephane-klein.info` for forwarded mail (SQLite, no backup; read through a local IMAP MCP)
- [`apps/actual-budget/`](./apps/actual-budget/) — Actual Budget envelope budgeting at `https://actual.sklein.internal` (SQLite, daily restic backups to Scaleway S3; OpenID Connect via Authelia with `two_factor`)
- [`apps/actual-budget-mcp/`](./apps/actual-budget-mcp/) — Actual Budget MCP server at `https://actual-budget-mcp.sklein.internal` for the `Stéphane` and `Stéphane - reboot` budgets (Bearer tokens, read and write endpoints)
- [`apps/rustrak/`](./apps/rustrak/) — self-hosted error tracking at `https://rustrak.sklein.internal` (SQLite, no backup)
- [`apps/meerkat/`](./apps/meerkat/) — self-hosted personal CRM at `https://crm.sklein.internal` (SQLite, CardDAV, MCP, Fastmail SMTP, Prometheus metrics and daily restic backups to Scaleway S3)
- [`apps/kaneo/`](./apps/kaneo/) — self-hosted Kanban and project management (Kaneo) at `https://kaneo.sklein.internal` (CNPG, MCP, Fastmail SMTP, under evaluation against Nextcloud Deck, no backup yet)
- [`apps/homepage/`](./apps/homepage/) — application dashboard at `https://homepage.sklein.internal`
- [`apps/keel/`](./apps/keel/) — temporary automatic image updates for k3s services before the Flux migration (dashboard at `https://keel.sklein.internal`)
- [`apps/trivy-operator/`](./apps/trivy-operator/) — container image vulnerability scanning with Trivy Operator, shown in the `Trivy image vulnerabilities` Grafana dashboard
- [`apps/zigbee/`](./apps/zigbee/) — Zigbee environment monitoring (Mosquitto, Zigbee2MQTT and MQTT bridge) at `https://zigbee2mqtt.sklein.internal`

My databases (see [`databases/README.md`](databases/README.md)):

- [`databases/memex/`](./databases/memex/) — Memex knowledge database

## Roadmap

Here are some service ideas I plan to deploy on my homelab.

- [x] **Database operator**: [CloudNativePG](https://cloudnative-pg.io/) — with backup to Scaleway Object Storage
- [x] **Agent memory system**: [Hindsight](https://github.com/vectorize-io/hindsight) - agents that learn over time, not just remember
- [ ] [Deploy Netbird Reverse Proxy (self-hosted) on nuc-i7-gen11 for public HTTPS ingress](https://github.com/stephane-klein/homelab.sklein.xyz/issues/1)
- [ ] **Internal certificate authority**: [step-ca](https://github.com/smallstep/certificates) [untested]
- [ ] **GPS tracking server**: [gpstracker](https://git.fabiomanganiello.com/gpstracker) - connected to [GPSLogger for Android](https://github.com/mendhak/gpslogger/) [untested]
- [x] **File sync & share**: [Nextcloud](https://nextcloud.com/) — [deployed](apps/nextcloud/) at `https://nextcloud.sklein.internal` with backups on Scaleway Object Storage
- [ ] **RSS feed reader**: [Miniflux](https://miniflux.app/)
- [ ] **Virtual machine management**: [KubeVirt](https://kubevirt.io/) [untested]
  - [ ] **Development VM**: instance based on [sklein-devbox-chezmoi](https://github.com/stephane-klein/sklein-devbox-chezmoi) - to access OpenCode from my smartphone
- [ ] **LLM chat interface**: [OpenWebUI](https://github.com/open-webui/open-webui) or [LibreChat](https://github.com/danny-avila/LibreChat)
- [ ] **LLM provider proxy**: [LiteLLM](https://github.com/BerriAI/litellm) — centralizes LLM API calls (OpenAI, Anthropic, etc.), archives threads, and provides a single endpoint (self-hosted OpenRouter equivalent)
- [x] **XMPP instant messaging server**: [Prosody](https://prosody.im/) — [deployed](apps/prosody/) at `xmpp.stephane-klein.info`
  - [ ] **Team messaging**: [fluux-messenger](https://github.com/processone/fluux-messenger/) - Mattermost-like group chat built on XMPP, for communities and organizations [untested]
- [ ] **Traefik dashboard**: expose the web admin UI for both `traefik` and `traefik-public` internally
- [ ] **Ingress metrics**: configure and display metrics for both Traefik instances
- [x] **Migrate Perses → Grafana**: Perses has limitations and bugs that block my use cases — not mature enough for my needs yet
- [x] **CrowdSec + Traefik bouncer**: setup CrowdSec with a Traefik bouncer on the public ingress
- [ ] **Autonomous AI agent framework**: [Hermes Agent](https://github.com/NousResearch/hermes-agent) [untested]
- [ ] **Dashboard / startpage**: [Glance](https://github.com/glanceapp/glance/)
- [ ] **Home automation platform**: [Home Assistant](https://www.home-assistant.io/) [untested]
- [ ] **Hike sharing**: [Wanderer](https://github.com/open-wanderer/wanderer) - self-hosted trail database to share hikes [untested]
- [ ] **Photo management**: [Memories](https://memories.gallery/) or [Immich](https://immich.app/) or [PhotoPrism](https://photoprism.org/) [untested]
- [x] **Private metasearch engine**: [SearXNG](https://github.com/searxng/searxng) — [deployed](apps/searxng/) at `https://searxng.sklein.internal`
  - [ ] possibly complemented by [Hister](https://hister.org) [untested]
- [ ] **File synchronization relay**: [syncthing](https://syncthing.net)
- [ ] **Backup server**: [Borg](https://www.borgbackup.org/) - TimeMachine-like backups for workstations via [Pika Backup](https://apps.gnome.org/PikaBackup/)
- [ ] **Email & message archiving**: [msgvault](https://www.msgvault.io/) — archive Fastmail (IMAP) and Gmail (Google API) locally, with fast keyword search and optional semantic search [untested]
- [x] **CVE vulnerability scanning**: [Trivy Operator](https://aquasecurity.github.io/trivy-operator/) — container image vulnerability reports and a Grafana dashboard
- [ ] **Automated dependency updates**: [Renovate](https://github.com/renovatebot/renovate) - automated updates of container images (not security related) [untested]

I'm not sure I will actually deploy and use all these services. Some will likely be changed or dropped as I experiment.

## Getting started

### Prerequisites

I install this prerequisites on my Fedora Workstation:

```
$ sudo dnf install \
    mise \
    butane \
    coreos-installer \
    whois
```

`whois` provides `mkpasswd`, used by the ISO build scripts.

To improve my developer experience, I like to use [Oils](https://oils.pub/) shell.
To install it, I follow instructions: <https://github.com/oils-for-unix/oils/wiki/Oils-Deployments>.

```
$ mise install
```

### Secrets

Gopass stores the secret values. Fnox declares the Gopass references in
`fnox.toml` files and injects the values into the command that needs them. The
repository no longer uses a plaintext `.secret` file.

Check that every entry resolves:

```bash
$ mise run secrets-check
```

The root `fnox.toml` covers the infrastructure scripts. Each application has
its own `fnox.toml` with `root = true`, next to its `helmfile.yaml`. See
[`docs/agents/secrets.md`](docs/agents/secrets.md) for the inventory, the
rotation procedure, and the credential-creation order.

### Netbird VPN configuration with OpenTofu

The [Netbird](https://netbird.io/) VPN mesh is configured using [OpenTofu](https://opentofu.org/)
via the [`terraform-provider-netbird`](https://github.com/netbirdio/terraform-provider-netbird).

Prerequisites:

- `NB_PAT` must be present in Gopass at `netbird/apikey` (Netbird Personal Access
  Token — generate one in Settings → API Keys). Fnox injects it.
- OpenTofu is automatically installed by `mise` (defined in `mise.toml`)

```bash
$ tofu init
$ mise run tofu-plan
$ mise run tofu-apply
```

This manages the following resources:

- **Groups**:
  - `homelab-servers` — the homelab servers (the two NUCs and `incus-server1`)
  - `user-devices` — laptop, phone
  - `incus` — LXC containers and QEMU VMs managed by [Incus](https://linuxcontainers.org/incus/);
    the `incus-server1` host itself belongs to `homelab-servers`
- **Peers**: SSH enabled on servers via Netbird SSH proxy (no manual SSH key distribution)
- **Policies**: unidirectional access — user devices can reach servers, servers cannot
  initiate connections to user devices; `incus` has bidirectional access to all peers
- **Setup keys**: generated for ISO builds, plus reusable auto-group keys — `incus`
  (joins the `incus` group automatically) and `homelab-servers` (joins the
  `homelab-servers` group automatically)

To join the `incus` group, retrieve the key with `tofu output -raw setup_key_incus`
(stored in `gopass show netbird/setup-keys/incus-auto-group`) and register a
machine with `netbird up --setup-key <KEY>` — it is added to the group automatically.

To register a new server in the `homelab-servers` group, retrieve the key with
`tofu output -raw setup_key_homelab_servers` (store it with
`gopass insert netbird/setup-keys/homelab-servers-auto-group`) and run
`netbird up --setup-key <KEY>` — it is added to the group automatically.

To build the `incus-server1` ISO, retrieve its one-shot key with
`tofu output -raw setup_key_incus_server1`.

To list existing resources and their IDs (useful for `tofu import`):

```bash
$ ./scripts/list-netbird-resources.sh
```

### Server provisionning

Go to:

- [`./nuc-i3-gen5/README.md`](./nuc-i3-gen5/)
- [`./nuc-i7-gen11/README.md`](./nuc-i7-gen11/)
- [`./incus-server1/README.md`](./incus-server1/)
- [`./openwrt-ap/README.md`](./openwrt-ap/)

## Incus server

`incus-server1` is a Fedora CoreOS host running
[Incus](https://linuxcontainers.org/incus/), outside the k3s cluster. It provides
LXC containers and QEMU VMs backed by a thin LVM pool, and exposes its API on
`https://incus-server1.homelab.stephane-klein.info:8443` over Netbird. The host
joins the `homelab-servers` Netbird group; the instances it hosts join the
`incus` group.

See [`incus-server1/README.md`](./incus-server1/README.md) for provisioning,
Wake-on-LAN and client access.

## OpenWrt access point

The Wi-Fi access point is a Xiaomi Mi Router 4A Gigabit Edition running
OpenWrt. It is a one-armed IPv4 router behind the Bouygues Bbox: the AP serves
DHCP and DNS on `192.168.1.0/24`, and the Bbox does the NAT and the IPv6
routing.

Its configuration is managed as code in [`openwrt-ap/`](./openwrt-ap/README.md).
The directory contains the UCI files, a Wi-Fi template with the passphrases from
Gopass, and the backup, apply, verify, upgrade and rollback scripts.

The upgrade from 22.03.2 to 25.12.6 is covered by
[`docs/runbooks/openwrt-upgrade.md`](./docs/runbooks/openwrt-upgrade.md).

### Public IPv4 address

Every device on the LAN leaves the house through one public IPv4 address,
`176.142.86.141`, owned by the Bouygues Bbox.

The line has a dedicated IPv4 address. It does not sit behind a carrier-grade
NAT (CGNAT), so no other subscriber shares it. The address has not changed for
years, so it carries no history from a previous subscriber.

Two consequences matter when a remote service rate limits or blocks the house:

- The requests come from this network. A shared address does not explain a
  rate limit.
- Every device shares the same address: the Wi-Fi clients, `nuc-i3-gen5`,
  `nuc-i7-gen11` and `incus-server1`. For a service that counts requests per
  address, such as the 60 requests per hour of the anonymous GitHub API, the
  whole house counts as one client.

Check the current address from any machine:

```sh
$ curl -4 -s https://ifconfig.co
```

## Kubernetes cluster with k3s

> **Prerequisite:** the two k3s servers must be provisioned first (see
> [Server provisioning](#server-provisionning) above).

A multi-node [k3s](https://k3s.io/) cluster spans the two servers. The full
inventory is in [Hardware](#hardware):

| NUC | k3s role | Hardware |
|---|---|---|
| `nuc-i7-gen11` | **Server** (control-plane) | 32 GB RAM, 1 To SSD |
| `nuc-i3-gen5` | **Agent** (worker) | 8 GB RAM, 120 Go SSD |

> **Datastore:** the cluster runs in k3s **single-server mode** — the
> control-plane uses the default **kine/SQLite** datastore
> (`/var/lib/rancher/k3s/server/db/state.db`), not embedded etcd. Cluster
> state, including all Kubernetes Secrets, is stored in this file.
> **k3s secrets encryption (`--secrets-encryption`) is enabled** — Secrets are
> encrypted at rest with an AES-CBC key that k3s generates on first start and
> stores both in the datastore bootstrap data and in
> `cred/encryption-config.json` on the control-plane node.

### Generate the K3S token

```sh
$ mise run generate-k3s-token
```

This generates a random token via `openssl rand -base64 48` and stores it in
Gopass at `homelab/k3s_token` through `fnox set`.

### Deploy the cluster

```sh
$ mise run deploy-k3s
```

What the script does:

1. Installs k3s control-plane on `nuc-i7-gen11` — binds on the Netbird VPN IP (`wt0`),
   disables Traefik, enables secrets encryption at rest (`secrets-encryption: true`).
2. Waits for the Kubernetes API to be ready.
3. Installs k3s agent on `nuc-i3-gen5` — joins the server over the Netbird VPN.
4. Retrieves the kubeconfig to `./k3s.kubeconfig` (added to `.gitignore`).
5. Saves the kubeconfig to Gopass (`homelab/k3s.kubeconfig`).

```sh
$ mise run install-local-kubeconfig    # Restore from Gopass
$ mise run k3s-health
[k3s-health] $ bash scripts/k3s-health.sh
=== k3s Cluster Health Check ===

--- Nodes ---
NAME                                       STATUS   ROLES           AGE    VERSION        INTERNAL-IP     EXTERNAL-IP   OS-IMAGE                        KERNEL-VERSION                  CONTAINER-RUNTIME
nuc-i3-gen5.homelab.stephane-klein.info    Ready    <none>          150m   v1.36.1+k3s1   100.91.182.98   <none>        Fedora CoreOS 44.20260523.3.1   7.0.9-205.fc44.x86_64 (amd64)   containerd://2.2.3-k3s1
nuc-i7-gen11.homelab.stephane-klein.info   Ready    control-plane   14h    v1.36.1+k3s1   100.91.106.71   <none>        Fedora CoreOS 44.20260523.3.1   7.0.9-205.fc44.x86_64 (amd64)   containerd://2.2.3-k3s1

--- Control-plane components ---
NAME                 STATUS    MESSAGE   ERROR
etcd-0               Healthy   ok
scheduler            Healthy   ok
controller-manager   Healthy   ok

--- All pods ---
NAMESPACE     NAME                                      READY   STATUS    RESTARTS   AGE
kube-system   coredns-6648f7576f-d65zg                  1/1     Running   0          14h
kube-system   local-path-provisioner-58d557dc48-75wcc   1/1     Running   0          14h
kube-system   metrics-server-7c86f97b8d-b6dfc           1/1     Running   0          14h

--- Recent events (last 20) ---

--- Resource usage ---
NAME                                       CPU(cores)   CPU(%)   MEMORY(bytes)   MEMORY(%)
nuc-i3-gen5.homelab.stephane-klein.info    51m          2%       2079Mi          26%
nuc-i7-gen11.homelab.stephane-klein.info   99m          1%       1579Mi          4%

=== Done ===
```

## Internal DNS — CoreDNS custom rewrite

By default, pods in the cluster cannot resolve `*.sklein.internal` domains
(because they are managed by Netbird DNS at `100.100.100.100`, which is not
reachable from the cluster network). To allow pods to reach internal services
by their domain name (e.g., `auth.sklein.internal` for OIDC discovery), a
CoreDNS rewrite rule maps them to the corresponding k8s service DNS name.

### Deploy

```sh
$ mise run deploy-coredns-custom
```

This creates a `coredns-custom` ConfigMap in `kube-system` that CoreDNS
automatically loads via the existing `import /etc/coredns/custom/*.override`
directive, and restarts CoreDNS.

### Destroy

```sh
$ mise run destroy-coredns-custom
```

This removes the custom configuration.

### Configuration

The rewrite rules are defined in [`config/coredns/`](config/coredns/).

## Two Ingress controllers: internal vs public

| Component | Internal | Public |
|---|---|---|
| Traefik instance | `traefik` | `traefik-public` |
| IngressClass | `traefik` (default) | `traefik-public` |
| Bind address | Netbird IP `100.91.106.71` | Public IPv6 `2001:861:8b91:6620::1000`, LAN IPv4 `192.168.1.126` |
| TLS issuer | Private CA (`homelab-ca`) | Let's Encrypt (`letsencrypt-public`) |
| DNS | Netbird `*.sklein.internal` | Cloudflare `*.ipv6.ingress.homelab.public.stephane-klein.info` |
| IP reputation / IPS | — | CrowdSec (stream, global sur `websecure` et `websecure4`) |

I chose two separate Traefik instances rather than a single one with a two-entryPoint mechanism,
to prevent accidentally exposing internal services to the Internet.
Using two IngressClasses makes the opt-in explicit.

Here is how to expose an HTTP service on the VPN only:

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: myapp
  annotations:
    cert-manager.io/cluster-issuer: homelab-ca
spec:
  ingressClassName: traefik
  tls:
  - hosts:
    - myapp.sklein.internal
    secretName: myapp-tls
  rules:
  - host: myapp.sklein.internal
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: myapp
            port:
              number: 80
```

or on the public ingress:

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: myapp-public
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt-public
spec:
  ingressClassName: traefik-public
  tls:
  - hosts:
    - myapp.ipv6.ingress.homelab.public.stephane-klein.info
    secretName: myapp-public-tls
  rules:
  - host: myapp.ipv6.ingress.homelab.public.stephane-klein.info
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: myapp
            port:
              number: 80
```

External-dns automatically creates the AAAA record in Cloudflare, and
cert-manager obtains a Let's Encrypt certificate via DNS-01.

## Display all virtual hosts

You can display all virtual hosts exposed with:

```sh
$ mise run list-ingresses
[list-ingresses] $ scripts/list-ingresses.sh
=== Internal Ingress (Netbird VPN *.sklein.internal) ===
  node: nuc-i7-gen11.homelab.stephane-klein.info  IP: 100.91.106.71

NAMESPACE         NAME                                             TYPE          HOST(S)
----------------  -----------------------------------------------  ------------
authelia          authelia                                         Ingress       auth.sklein.internal
default           whoami-authelia-demo                             Ingress       whoami-authelia-demo.sklein.internal
hindsight         hindsight                                        Ingress       hindsight.sklein.internal
hindsight         hindsight-api                                    IngressRoute  api.hindsight.sklein.internal
homepage          homepage                                         Ingress       homepage.sklein.internal
litellm           litellm                                          Ingress       litellm.sklein.internal
toggl-pg-mirror   toggl-pg-mirror                                  Ingress       toggl.sklein.internal
monitoring        vmagent-victoria-metrics-agent                   Ingress       vmagent.sklein.internal
victoria-metrics  victoria-metrics-victoria-metrics-single-server  Ingress       metrics.sklein.internal
zigbee            zigbee2mqtt                                      Ingress       zigbee2mqtt.sklein.internal

=== Public Ingress (IPv4 and IPv6, traefik-public) ===
  node: nuc-i7-gen11.homelab.stephane-klein.info  IP: 100.91.106.71

  (none)
```

## Check outdated components

The `list-outdated` task compares deployed versions with the latest available
versions. It checks the k3s nodes, the Fedora CoreOS node OS, the container
images of all workloads, and all Helm releases. It also includes CloudNativePG
database pods.

By default, the task shows only outdated components and prints counts of the
hidden components. Use `--all` to show every component. A status is `unknown`
when the image tag does not allow a comparison, for example `latest`, a
branch tag, or a private image.

```sh
$ mise run list-outdated
K3s nodes:
SERVICE  INSTANCE      DEPLOYED      LATEST        LATEST BRANCH  STATUS
-------  ------------  ------------  ------------  -------------  --------
k3s      nuc-i3-gen5   v1.36.1+k3s1  v1.37.3+k3s1  v1.36.7+k3s1   outdated
k3s      nuc-i7-gen11  v1.36.1+k3s1  v1.37.3+k3s1  v1.36.7+k3s1   outdated

Services:
...
```

The `security-outdated` task adds the security view. It reads the official
Kubernetes CVE feed and the k3s GitHub security advisories. It also scans every
container image with Trivy, with the HIGH and CRITICAL severities only. Images
from a private registry, such as the Forgejo registry, show `scan failed` when
Trivy cannot authenticate to the registry.

For the node OS, the task compares the Fedora CoreOS version reported by
Kubernetes with the stable stream metadata. It scans the published
`quay.io/fedora/fedora-coreos` image for the deployed version with Trivy. This
does not include layered packages installed with `rpm-ostree`, and it does not
read the running node filesystem.

The `EXPOSURE` column shows how a service is reachable:

- `public`: from the Internet through `traefik-public`;
- `vpn` or `vpn+authelia`: from the Netbird VPN, with or without the Authelia
  middleware;
- `internal`: only from another pod in the cluster;
- `node`: a k3s node.

The `(host)` marker means that the workload has host access. The `PENETRATION`
column combines exposure, CVE severity and host access. For example, a public
service with a fixable HIGH or CRITICAL CVE is `critical`. A public service
with a HIGH CVE without a fix is `high`. A service exposed only through the
VPN or the cluster network gets a lower rank.

By default, the task shows only outdated or vulnerable services. It also prints
a summary of the public services, the VPN services without Authelia, the
workloads with host access, and the NetworkPolicy state. Use `--all` to show
every service. Progress lines are written on `stderr`; use `--quiet` to hide
them.

```sh
$ mise run security-outdated
SERVICE     NAMESPACE     EXPOSURE      DEPLOYED   LATEST     STATUS     CVES              PENETRATION
...
```

Both tasks are read-only on the cluster. They need network access to the k3s
release channel, the Helm chart repositories, the container registries, GitHub
and the Trivy database. The first security run scans all images and can take
several minutes. Later runs reuse the Trivy cache and a six-hour cache of
registry tags in `~/.cache/homelab-list-outdated/tags.json`.

The `security-report` task runs `security-outdated` and sends its output to
OpenCode. The result is a Markdown report in `reports/security-YYYY-MM-DD.md`.
The `reports/` directory is ignored by Git. The task uses the `chat` agent of
OpenCode, which cannot edit files or run shell commands. Set
`SECURITY_REPORT_MODEL` to override the model, or `SECURITY_REPORT_DIR` to
change the output directory.

The `Trivy image vulnerabilities` Grafana dashboard shows the cluster image
scan results continuously. Its `Image updates` table comes from
`image-update-exporter` and shows the proposed image tag for every workload
image. See [`apps/trivy-operator/`](./apps/trivy-operator/).

## Private CA for internal services

A private Certificate Authority is used to issue trusted TLS certificates for internal
services (Cockpit, etc.). This avoids browser warnings for self-signed certificates.

### Create the CA (once)

```sh
$ ./scripts/setup-ca.sh
  Generating CA key...
  Generating CA certificate...
  CA created: certs/ca/ca.crt

To trust this CA on Fedora:
  sudo cp certs/ca/ca.crt /etc/pki/ca-trust/source/anchors/homelab-ca.crt
  sudo update-ca-trust
```

### Trust the CA on your workstation (Fedora)

```sh
$ sudo cp certs/ca/ca.crt /etc/pki/ca-trust/source/anchors/homelab-ca.crt
$ sudo update-ca-trust
```

The CA is now trusted system-wide, including Firefox (uses the system trust store)
and Chromium/Chrome.

## Internal (Netbird VPN) Ingress

A [Traefik](https://traefik.io/) ingress controller for services exposed only on the private Netbird VPN. Services exposed on this ingress are not accessible from the Internet.

This ingress runs on `nuc-i7-gen11`. The Netbird DNS wildcard `*.sklein.internal` (configured in `netbird-dns.tf`) resolves
all subdomains to the ingress node.

### Deploy

```sh
$ mise run deploy-traefik
```

This installs:

- `cert-manager` in the `cert-manager` namespace
- A `ClusterIssuer` named `homelab-ca` signed by the private CA in `certs/ca/`
- Traefik in the `traefik` namespace, pinned to `nuc-i7-gen11` via the label
  `node-role.kubernetes.io/ingress=true`

### Destroy

```sh
$ mise run destroy-traefik
```

This removes Traefik, cert-manager, and the ClusterIssuer.

### Disable k3s ServiceLB (optional)

Since Traefik no longer uses a LoadBalancer service, the k3s ServiceLB
controller is no longer needed. To disable it:

```sh
$ mise run disable-servicelb
```

This SSHes into `nuc-i7-gen11`, adds `servicelb` to the k3s `disable` list,
and restarts the k3s server. The cluster is briefly unavailable (~30s).

> Test the ingress connectivity with a whoami application —
> see [`playground/README.md`](./playground/README.md).

### Authentication with Authelia

[Authelia](https://www.authelia.com/) protects apps by requiring
authentication before Traefik routes the request. Once deployed, add the
annotation `traefik.ingress.kubernetes.io/router.middlewares:
traefik-forwardauth-authelia@kubernetescrd` to any Ingress to protect it.

```sh
$ mise run //apps/authelia:deploy
```

Users (credentials in Gopass, injected by fnox) authenticate via `https://auth.sklein.internal`.
The user database lives in `apps/authelia/users.yml` (gitignored). After
manual edits, push changes to the running pod:

```sh
$ mise run //apps/authelia:push-config
```

To add or update a user from the command line:

```sh
$ mise run //apps/authelia:add-user -- <username> <password> [display_name]
```

Run `mise run //apps/authelia:status` for a read-only overview and
`mise run //apps/authelia:destroy` to remove the release and its PVC.

> See [`playground/README.md`](./playground/README.md) for an Authelia authentication demo.

## Public Internet Ingress

### Overview

A second Traefik instance (`traefik-public`) runs on `nuc-i7-gen11` and
listens on the public IPv6 address `2001:861:8b91:6620::1000` and on the LAN
IPv4 address `192.168.1.126`. It is completely separate from the internal
Traefik — opt-in via `ingressClassName: traefik-public`.

The Bouygues Bbox forwards TCP 80 and 443 to `192.168.1.126` over IPv4. The
OpenWrt AP reserves `192.168.1.126` for `nuc-i7-gen11` with a static lease.
The Bbox NAT rules are a manual step because the Bbox has no API or IaC
interface. The Bbox firewall blocks everything else, and remote
administration is disabled. Traefik redirects HTTP to HTTPS on both address
families with the `web`/`websecure` (IPv6) and `web4`/`websecure4` (IPv4)
entrypoints. See [`docs/agents/bbox.md`](docs/agents/bbox.md) and
[`docs/agents/traefik-public.md`](docs/agents/traefik-public.md).

The `websecure` and `websecure4` entrypoints apply a middleware chain: CrowdSec, a rate limit
of 20 requests per second per client (burst 50), a request body limit of
20 MiB, and security headers (HSTS, nosniff, referrer policy and permissions
policy). TLS requires version 1.2 or newer. The Traefik chart is pinned to
43.4.0 in `scripts/deploy-traefik-public.sh`.

Traefik metrics are exposed on `192.168.1.126:9102` and scraped by vmagent.
The `Traefik public` Grafana dashboard shows the request rate, 429 rate-limit
hits, 5xx rate, service latency, inbound and outbound bandwidth, and the share
of the measured fibre upload bandwidth.

### Prerequisites

The Cloudflare API token (with DNS edit permission for `stephane-klein.info`)
is stored in Gopass at `homelab/cloudflare/stephane-klein.info/api-token` and
injected by `fnox exec` when the deploy tasks run. This token is used by:

- **cert-manager** — DNS-01 challenge for Let's Encrypt
- **external-dns** — automatic creation of A and AAAA records

### Static IPv6 address

A static IPv6 address (`::1000`) is assigned to `nuc-i7-gen11` to make the
Traefik ingress reachable from the Internet over IPv6. The address is
derived from the server's prefix (first 4 hextets of the global unicast
address), which is dynamically detected.

The static address is configured at first boot via a systemd oneshot unit
in the CoreOS Butane config (`nuc-i7-gen11/coreos-custom-iso-config.bu.tmpl`).
For already-provisioned servers, run:

```sh
$ mise run assign-static-ipv6
```

This SSHes into `nuc-i7-gen11` and adds the address via `nmcli`.

### Deploy

Components are independent and can be deployed in any order:

```sh
$ mise run deploy-traefik-public
$ mise run deploy-cert-manager-issuer-public
$ mise run deploy-external-dns
```

This installs:

- **traefik-public** in the `traefik` namespace — hostNetwork on `[::1000]:80/443`
  and `192.168.1.126:80/443`, `ingressClassName: traefik-public`
- **ClusterIssuer `letsencrypt-public`** in `cert-manager` — ACME DNS-01 via
  Cloudflare API, Let's Encrypt production endpoint
- **external-dns** in the `external-dns` namespace — watches Ingress resources and
  creates A and AAAA records in Cloudflare, targeting `176.142.86.141` and
  `2001:861:8b91:6620::1000`

### Test

A whoami deployment can be used to verify the whole chain.
See [`playground/README.md`](./playground/README.md), section *1 bis. Public connectivity test — whoami-public*.

### Destroy

```sh
$ mise run destroy-traefik-public
$ mise run destroy-external-dns
```

## CrowdSec

[CrowdSec](https://www.crowdsec.net/) protects the **public** Traefik ingress
(`traefik-public`, IPv6 `2001:861:8b91:6620::1000` and IPv4 `176.142.86.141`) from malicious traffic. It
runs as a k3s workload in the `crowdsec` namespace ([LAPI](https://docs.crowdsec.net/docs/local_api/intro/) + agent) and blocks
requests by IP reputation. The bouncer runs as a Traefik **plugin** in **stream
mode** attached globally to the `websecure` and `websecure4` entrypoints, so
every public request is checked without touching each Ingress.

See **[`apps/crowdsec/README.md`](apps/crowdsec/README.md)** for deployment, testing,
status, blocklist import, and destroy instructions.

## External Secrets Operator

[External Secrets Operator](https://external-secrets.io/) synchronises secrets from
external APIs into Kubernetes. It is used to replicate secrets across namespaces
(e.g., sharing the Memex database password with other workloads).

```sh
$ mise run deploy-external-secrets
```

## CloudNativePG Operator

[CloudNativePG](https://cloudnative-pg.io/) is the PostgreSQL operator. It manages PostgreSQL
clusters on Kubernetes, with built-in backup to S3-compatible object storage (Scaleway).

```sh
$ mise run deploy-cnpg
```

Verify:

```sh
$ kubectl get deployment -n cnpg-system
$ kubectl get crd | grep cloudnative-pg
```

This installs:

- **CloudNativePG operator** in the `cnpg-system` namespace, pinned to `nuc-i7-gen11`
- Webhook TLS certificates managed by the operator (self-signed CA)
- Requires `CNPG_BACKUPS_ACCESS_KEY` and `CNPG_BACKUPS_SECRET_KEY` in Gopass
  (injected by fnox), and `CNPG_BACKUPS_BUCKET` + `CNPG_BACKUPS_REGION` in
  `config/cnpg/env`

> See [`playground/README.md`](./playground/README.md) for CloudNativePG admin operations.

### Destroy CNPG operator

```sh
$ mise run destroy-cnpg
```

This removes the operator and the `cnpg-system` namespace.

## Monitoring

[VictoriaMetrics](https://victoriametrics.com/) (single-node) provides the metric store,
[Grafana](https://grafana.com/) provides the dashboards,
and [vmagent](https://docs.victoriametrics.com/vmagent/) handles metric scraping.

Access:
- Metrics API: `https://metrics.sklein.internal`
- Grafana: `https://grafana.sklein.internal`

### Deploy

```sh
# 1. Metrics storage
$ mise run deploy-victoria-metrics

# 2. Exporters + vmagent (scraping)
$ mise run deploy-exporters

# 3. Grafana dashboards
$ mise run deploy-grafana
```

This installs:

- **VictoriaMetrics** — single-node TSDB, retention 30d, PVC 10Gi
- **kube-state-metrics** — Kubernetes cluster state metrics
- **prometheus-node-exporter** — per-node system metrics (CPU, memory, disk)
- **prometheus-process-exporter** — per-process CPU/memory metrics
- **domain-exporter** — RDAP data for personal domains: expiration timestamp,
  days remaining, registrar, nameservers and RDAP status
- **vmagent** — lightweight scrape agent, sends data to VictoriaMetrics via remote write
- **Grafana** — dashboard UI at `https://grafana.sklein.internal` (deployed via Helmfile)
- **Custom dashboards** — deployed from `grafana/dashboards/`

Per-container CPU/memory comes from the kubelet cAdvisor scrape (`container_*`
metrics with `pod`/`namespace` labels) that vmagent does by default — no extra
exporter needed.

### Clean up

```sh
$ mise run destroy-grafana
$ mise run destroy-exporters
$ mise run destroy-victoria-metrics
```

### Grafana

Grafana is deployed via Helmfile (`helmfile/helmfile.yaml.gotmpl`) with the
official [grafana/grafana](https://github.com/grafana-community/helm-charts/tree/main/charts/grafana)
Helm chart. Configuration lives in `helmfile/values/grafana.yaml`.

**Deploy:**

```sh
$ mise run deploy-grafana
```

This creates the `grafana-admin` secret (admin password from Gopass via fnox),
deploys Grafana in the `grafana` namespace, and provisions the Prometheus
datasource pointing to VictoriaMetrics.

**Destroy:**

```sh
$ mise run destroy-grafana
```

#### Dashboards

Dashboards are defined as JSON files in `grafana/dashboards/` and synced
to the cluster via ConfigMaps labeled `grafana_dashboard: "1"`. The Grafana
sidecar watches these ConfigMaps and imports them automatically.

**Dashboards:**

- **Process Overview** (`process-overview.json`) — CPU and memory per process,
  filterable by node, from `process-exporter` (`namedprocess_namegroup_*`).
  Useful to trace a historical CPU spike back to a specific process (e.g. a
  CrowdSec `blocklist-import` run).
- **Pod Overview** (`pod-overview.json`) — CPU and memory per pod/container,
  filterable by node and namespace, from the kubelet cAdvisor scrape
  (`container_*` metrics).
- **Domain renewal** (`domain-expiry.json`) — days until renewal, expiration
  date, registrar, nameservers and RDAP status for the personal domains, from
  `domain-exporter` (`domain_*` metrics). The thresholds are 90 days (green),
  60 days (yellow), 30 days (orange) and below 30 days (red).
- **Trivy image vulnerabilities** (`trivy-operator.json`) — container images
  with fixable HIGH or CRITICAL vulnerabilities, one row per image and
  namespace, filterable by namespace, from Trivy Operator
  (`trivy_image_vulnerabilities`). The counts use the maximum per image and
  namespace, so an image shared by several workloads is not multiplied.
  The `Image updates` table below it lists all images with their current tag,
  proposed image and update status, from `image-update-exporter`.

**Push (local → cluster):**

```sh
$ mise run push-grafana-dashboards
```

This creates or updates ConfigMaps from each `grafana/dashboards/*.json` and
removes dashboards that no longer exist locally. No need to redeploy Grafana.

**Edit dashboards with OpenCode:**

There are two ways to update a dashboard:

1. **Direct changes** — Ask OpenCode to modify the JSON file in
   `grafana/dashboards/` (e.g., add a panel, change a query, adjust colors).
   OpenCode reads the file, applies the change, and you push with
   `mise run push-grafana-dashboards`.

2. **Live edit + export** — Edit the dashboard directly in the Grafana UI
   (`https://grafana.sklein.internal`), then export the JSON:
   Dashboard settings → **JSON Model** → copy the full JSON. Paste it to
   OpenCode and ask it to apply the changes to the corresponding file in
   `grafana/dashboards/`. This avoids manually editing the JSON while
   preserving its field order. Then push with
   `mise run push-grafana-dashboards`.

## Homepage — Application Dashboard

[Homepage](https://gethomepage.dev/) is a centralized dashboard

**Access:** `https://homepage.sklein.internal`

Deploy:

```sh
$ mise run //apps/homepage:deploy
```

Destroy:

```sh
$ mise run //apps/homepage:destroy
```

### Configuration

The YAML configuration lives in `apps/homepage/values.yaml`.
Deployed behind Traefik, Homepage automatically benefits from TLS
certificates (cert-manager) and Authelia authentication
(`forwardauth-authelia` middleware).

See [`apps/homepage/README.md`](apps/homepage/README.md) for details.

## Zigbee Environment Monitoring

Temperature and humidity monitoring via Zigbee sensors, deployed in the
`zigbee` namespace.

**Architecture:** Zigbee2MQTT (k3s StatefulSet) → Mosquitto (k3s Service) → Python bridge → VictoriaMetrics

**Access:**
- Zigbee2MQTT UI: `https://zigbee2mqtt.sklein.internal`
- Metrics dashboard: `Zigbee Sensors` in Grafana (`https://grafana.sklein.internal`)

**Deploy:**

```sh
$ mise run //apps/zigbee:deploy
```

**Destroy:**

```sh
$ mise run //apps/zigbee:destroy
```

See [`apps/zigbee/README.md`](apps/zigbee/README.md) for the sensor pairing
steps and the configuration files.

## Managed databases

Databases deployed with CloudNativePG. The overall index and conventions
(shared DBs under `databases/<db>/`, app-private DBs colocated in the app)
live in **[`databases/README.md`](databases/README.md)**.

### Memex

CloudNativePG cluster backing the Memex knowledge database
(https://memex.sklein.xyz), deployed on `nuc-i3-gen5` with S3 backups.

See **[`databases/memex/README.md`](databases/memex/README.md)** for deployment,
password, connect, and backup instructions.

### Forgejo

Forgejo's PostgreSQL is an **app-private** database: its CNPG cluster
(`forgejo-cluster`) is declared inside [`apps/forgejo/`](apps/forgejo/)
(namespace `forgejo`, node `nuc-i7-gen11`), not under `databases/`. Backup and
ops scripts live in `apps/forgejo/scripts/`.

See **[`apps/forgejo/README.md`](apps/forgejo/README.md)**.

### The Artifact

The Artifact's PostgreSQL is an **app-private** database too: its CNPG cluster
(`the-artifact-cluster`) is declared inside
[`apps/the-artifact/`](apps/the-artifact/) (namespace `the-artifact`, node
`nuc-i3-gen5`), with a nightly backup to `homelab-cnpg-backups/the-artifact/`.
Page content lives in the RustFS bucket declared next to it in the same
helmfile.

See **[`apps/the-artifact/README.md`](apps/the-artifact/README.md)**.

### Hindsight

Hindsight's ParadeDB PostgreSQL is an **app-private** database: its CNPG
cluster (`hindsight-cnpg-cluster`) is declared inside
[`apps/hindsight/`](apps/hindsight/) (namespace `hindsight`, node
`nuc-i7-gen11`), with logical backups to `homelab-cnpg-backups/hindsight-logical/`.

See **[`apps/hindsight/README.md`](apps/hindsight/README.md)**.

## toggl-pg-mirror

[toggl-pg-mirror](https://github.com/stephane-klein/toggl-pg-mirror) mirrors
Toggl time-tracking data into the Memex PostgreSQL database via a periodic
sync daemon. Tables are stored in the `toggl` schema.

```sh
$ mise run //apps/toggl-pg-mirror:deploy
```

Config: [`apps/toggl-pg-mirror/values.yaml`](apps/toggl-pg-mirror/values.yaml)

## The Artifact

[The Artifact](https://github.com/andidev30/the-artifact) hosts the HTML pages
coding agents publish over MCP, and gives each page a link you choose how to
share.

It runs on the **public** ingress (`traefik-public`, IPv6 and IPv4):

- app: `https://artifact.stephane-klein.info`
- page content: `https://artifact-content.stephane-klein.info` (`CONTENT_ORIGIN`,
  so published HTML never shares an origin with the session cookie)

Its PostgreSQL database is a CloudNativePG cluster with a nightly S3 backup,
and page content sits in a RustFS bucket on `nuc-i3-gen5`. Gallery thumbnails,
`inspect_artifact` and PDF export need Chromium with its sandbox on, so the
Chromium seccomp profile is installed on both nodes.

```sh
$ mise run //apps/the-artifact:install-seccomp
$ mise run //apps/the-artifact:deploy
$ mise run //apps/the-artifact:status
```

See [`apps/the-artifact/README.md`](apps/the-artifact/README.md) for the Gopass
secrets to create first, the first-account steps, and the storage caveat (the
RustFS volume is not backed up yet).

## Documentation

- [`docs/decisions/`](docs/decisions/) — Architecture Decision Records (ADR) following the MADR convention. To create one, ask the agent to use the `.opencode/skills/new-decision/` skill.
- [`docs/agents/`](docs/agents/) — operational notes for AI agents (OpenCode, etc.), loaded on demand.
- [`docs/agents/resource-sizing.md`](docs/agents/resource-sizing.md) — Kubernetes CPU and memory sizing policy and audit.
- [`docs/runbooks/`](docs/runbooks/) — operational runbooks (maintenance, recovery, one-shot procedures)
- [`docs/ops-log.md`](docs/ops-log.md) — chronological log of one-off operational actions

## Contribution

### Secret detection with betterleaks

[Betterleaks](https://github.com/betterleaks/betterleaks) scans for secrets
before they reach the remote repository. It runs at two points:

- **`git commit`** — the `git-hooks/pre-commit` hook checks staged files by
  piping `git diff --cached` into `betterleaks stdin --git-diff`.
- **`jj publish`** — local alias that runs `mise run betterleaks-check-push`
  before `jj git push`.

The scans skip known safe paths with the `.betterleaks.toml` `prefilter`
(`.jj/`, `.git/`, `certs/`, `*.tfstate*`, `k3s.kubeconfig`, local rendered
files). A `filter` skips the generic API key rule for the safe placeholder
values in `scripts/deploy-authelia-demo.sh`. The temporary `.secret` prefilter
entry is removed once the local `.secret` file is deleted after migration.

Configuration is in `.betterleaks.toml`. Betterleaks is pinned to version
`2.0.3`.

**One-time setup after clone:**

```
mise install
mise run setup-git-hooks
mise run setup-jj-alias
```

**Manual scan** (outside of hooks):

```
mise run betterleaks-scan        # full project scan
mise run betterleaks-check-push  # pre-push scan (called by `jj publish`)
```
