# Incus server (incus-server1)

Hardware specifications:

- Model: [Tuxedo InfinityFlex 14 Gen1](https://www.tuxedocomputers.com/)
- Ethernet: USB-attached Realtek RTL8153 adapter (the laptop has no built-in RJ45 port)

This server runs Fedora CoreOS and hosts [Incus](https://linuxcontainers.org/incus/),
outside the k3s cluster. Incus manages LXC containers and QEMU VMs on a thin LVM
pool. The host is provisioned from this directory with the same CoreOS ISO
workflow as [`../nuc-i3-gen5/`](../nuc-i3-gen5/) and
[`../nuc-i7-gen11/`](../nuc-i7-gen11/).

The host joins the `homelab-servers` Netbird group. The instances it hosts join
the `incus` group.

## Prerequisites

Install the build tools on the Fedora workstation:

```sh
$ sudo dnf install \
    mise \
    butane \
    coreos-installer \
    whois
```

`whois` provides `mkpasswd`, used to generate the password hash for the butane
file. Then install the tools managed by mise:

```sh
$ mise install
```

The build task injects these values from [`fnox.toml`](./fnox.toml) through
`fnox exec`:

- `INCUS_SERVER1_STEPHANE_PASSWORD` and `INCUS_SERVER1_WIFI_PSK`, backed by
  Gopass.
- `INCUS_SERVER1_INCUS_CLIENT_CERT`, the client certificate embedded in the
  preseed.
- The Netbird setup key from `tofu -chdir=.. output -raw setup_key_incus_server1`.

The client private key is intentionally not declared in Fnox. It stays in Gopass
at `homelab/incus-server1.homelab.stephane-klein.info/incus/client.key`, because
only the workstation uses it to configure the Incus client.

## Build the ISO

```sh
$ mise run //incus-server1:create-custom-iso
```

The script downloads the Fedora CoreOS live ISO, renders the butane template with
`minijinja-cli`, converts it with `butane`, and customizes the ISO with
`coreos-installer`. The result is
`images/fedora-coreos-for-incus-server1.iso`.

## Write the ISO to a USB stick

```sh
$ mise run //incus-server1:write-to-usb
```

Plug the USB stick into the server and boot from it. The installation runs in two
steps and requires two reboots. After installation:

```sh
$ ssh stephane@incus-server1.homelab.stephane-klein.info
stephane@incus-server1:~$ rpm-ostree status
```

## Network configuration

Both interfaces stay connected at all times. Ethernet carries the default route
(metric 100), and Wi-Fi remains up as a live backup with a higher route metric
(`route-metric=600`). When the Ethernet link drops, the Wi-Fi default route
takes over immediately.

- **Ethernet**: DHCP, NetworkManager default (route metric 100, preferred).
- **Wi-Fi**: SSID `stephane-klein.info_5G`, password from Gopass through
  `INCUS_SERVER1_WIFI_PSK`, injected into
  [`wifi-home.nmconnection.j2`](./wifi-home.nmconnection.j2) at build time. The
  connection profile is baked into the installed system's
  `/etc/NetworkManager/system-connections` by the butane file, and provided to
  the live installer through `--network-keyfile`.

## Waking the server from suspend (Wake-on-LAN)

The server can be suspended to save power and woken remotely over Ethernet.
Since the InfinityFlex 14 has no built-in RJ45 port, Ethernet runs through a
USB-attached Realtek RTL8153 adapter. Waking it from suspend relies on USB
remote wakeup, configured in the [butane file](./coreos-custom-iso-config.bu.tmpl):

- **`kernel_arguments: should_exist: [mem_sleep_default=deep]`** — the server
  suspends to real S3 (`deep`) rather than `s2idle`, which makes WoL reliable.
- **`wol-setup.service`** — a one-shot service runs `/usr/local/sbin/wol-setup.sh`
  at every boot. The WoL flags are ephemeral, so the script re-arms
  `ethtool -s <iface> wol g` and `power/wakeup = enabled` on the whole USB chain.

A magic packet is a layer-2 broadcast: it does not cross subnets or the Netbird
overlay. To wake the server from outside the home LAN, relay it through an
always-on host on the same network (for example `nuc-i7-gen11`), reachable over
Netbird:

```sh
$ ssh stephane@nuc-i7-gen11.homelab.stephane-klein.info
$ python3 -c "import socket
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
mac = bytes.fromhex('4ce17347af2f')
s.sendto(b'\xff' * 6 + mac * 16, ('192.168.1.255', 9))"
```

Then suspend the server (it drops the session, so do it last):

```sh
$ ssh stephane@incus-server1.homelab.stephane-klein.info systemctl suspend
```

Limitations observed:

- WoL only works on AC power. On battery, the USB controller is not powered
  during suspend.
- Waking from a full shutdown (S5) over this USB adapter is not possible, only
  from suspend.
- `mem_sleep` falls back to `s2idle` when the kernel fails to freeze some
  workqueue within about 20 seconds. WoL still works from `s2idle`.

## Incus installation and configuration

Incus is installed and configured declaratively through the
[butane file](./coreos-custom-iso-config.bu.tmpl):

- **Packages**: `incus lvm2 dnsmasq qemu-system-x86` are layered with rpm-ostree
  by the same one-shot service that installs NetBird.
- **Setup script**: on the second boot, the one-shot `incus-setup.service` runs
  `/usr/local/sbin/incus-setup.sh`, which:
  - adds the root idmap entry (`root:1000000:1000000000`) to `/etc/subuid` and
    `/etc/subgid`;
  - adds `stephane` to the `incus-admin` group, recreating a clean entry in
    `/etc/group`;
  - purges any leftover LVM volume group on the `incus-pool` partition from a
    previous install;
  - starts `incus.service` and applies `/etc/incus-preseed.yaml`.
- **Thin LVM pool**: the `incus-pool` partition is used as the `default` storage
  pool with the `lvm` driver. Incus creates the volume group and the thin pool.
  The pool sets `volume.size: 100GiB`, the default ceiling for a new volume
  (Incus defaults to 10GiB). The pool is shared by every instance, so a volume
  size is a ceiling, not a reservation. Grow a volume with
  `incus config device override <remote>:<instance> root size=<size>`; the
  instance keeps running. LVM cannot shrink a volume.
- **Network access**: Incus listens on `[::]:8443` (`core.https_address`), and
  the `incusbr0` managed bridge provides NAT to the instances.
- **Client certificate**: the certificate is declared in
  [`fnox.toml`](./fnox.toml) as `INCUS_SERVER1_INCUS_CLIENT_CERT`, backed by
  Gopass at `homelab/incus-server1.homelab.stephane-klein.info/incus/client.crt`.
  It is embedded in the preseed. The private key stays in Gopass at
  `homelab/incus-server1.homelab.stephane-klein.info/incus/client.key` and is
  used only on the workstation.

## Access Incus from a workstation

```sh
$ mkdir -p ~/.config/incus
$ fnox -c incus-server1/fnox.toml get INCUS_SERVER1_INCUS_CLIENT_CERT > ~/.config/incus/client.crt
$ gopass show homelab/incus-server1.homelab.stephane-klein.info/incus/client.key > ~/.config/incus/client.key
$ chmod 600 ~/.config/incus/client.key
$ incus remote add incus1 https://incus-server1.homelab.stephane-klein.info:8443 --accept-certificate
$ incus remote switch incus1
```

## Monitoring

`incus-server1` is not part of the k3s cluster, so it is not discovered by the
vmagent Kubernetes service discovery. A standalone `node_exporter` runs on the
host instead, and vmagent scrapes it over NetBird.

Install it on a running host with the mise task. The task is idempotent: it
pushes `scripts/install-node-exporter.sh`, installs it as
`/usr/local/sbin/install-node-exporter.sh` on the host, and runs it.

```sh
$ mise run //incus-server1:install-node-exporter
```

A freshly installed machine gets it automatically. The ISO build injects
`scripts/install-node-exporter.sh` into the butane configuration, and the
one-shot `node-exporter-setup.service` runs it on the first boot. The two paths
share the same script, so there is only one place to change.

The script installs `node_exporter` in `/opt/node_exporter`, listens on `:9100`,
and enables five systemd timers that publish metrics through the textfile
collector.

`incus-server1` appears in the `Node Overview` dashboard as a third column next
to the NUC servers. It also appears in the `Node Hardware Monitoring` host list.
These panels use the `node-exporter-static` job and the `incus-server1` instance
label.

### LXC containers

Incus exposes per-instance metrics on `/1.0/metrics` over HTTPS. The metrics
endpoint listens on `:9101` with authentication disabled, and vmagent scrapes it
over NetBird under the `incus-metrics` job.

On a running host, enable the endpoint with:

```sh
$ mise run //incus-server1:configure-incus-metrics
```

A fresh install sets the same options in the preseed. Apply the scrape config
and the dashboard with:

```sh
$ mise run deploy-exporters
$ mise run push-grafana-dashboards
```

The dashboard is `incus-server1 LXC`
(`grafana/dashboards/incus-server1-lxc.json`). It shows the shared LVM thin
pool free space and size, then CPU, memory, filesystem usage and I/O, network
traffic, process count and OOM kills per container. The container list filters
the `name` label from the Incus metrics. The overview stats show the CPU, memory
and shared pool limits next to the usage. The CPU, memory and filesystem byte
charts are stacked, with the largest consumer first, and draw the host or pool
limit as a dashed line.

### Battery

Every 5 minutes:

- `homelab_battery_health_ratio` — full charge capacity divided by design
  capacity. This is the wear indicator.
- `homelab_battery_charge_full_ah`, `homelab_battery_charge_full_design_ah`
- `homelab_battery_charge_now_ah`, `homelab_battery_charge_percent`
- `homelab_battery_cycle_count`, `homelab_battery_status`
- `homelab_battery_temperature_celsius` — only published when the battery
  exposes a temperature sensor. This host has none.
- `homelab_battery_voltage_volts`, `homelab_battery_voltage_min_design_volts`

### Network

Every minute:

- `homelab_network_default_route{ip_version="4|6"}` — a default route exists.
- `homelab_network_egress_ok{ip_version="4|6"}` — a TCP connection to a public
  resolver succeeds.
- `homelab_network_egress_seconds{ip_version="4|6"}` — the TCP connect time.

These metrics catch the case where IPv6 disappears. Such an outage once lasted
eleven days before anyone noticed.

### NetBird

Every minute, from `netbird status --json`:

- `homelab_netbird_daemon_up`, `homelab_netbird_management_up`,
  `homelab_netbird_signal_up`
- `homelab_netbird_peers_connected`, `homelab_netbird_peers_total`
- per peer: `homelab_netbird_peer_up`, `_relayed`, `_latency_seconds`,
  `_last_handshake_age_seconds`, `_receive_bytes_total`, `_transmit_bytes_total`

The script runs as root, because `netbird status` requires it.

### Storage

Every 5 minutes, from `lvs`:

- `homelab_lvm_thinpool_data_percent{pool,volume_group}` — the share of the
  thin pool data space in use. All instances of the host share this pool, so
  this value is the real disk limit.
- `homelab_lvm_thinpool_metadata_percent{pool,volume_group}`
- `homelab_lvm_thinpool_size_bytes{pool,volume_group}`
- `homelab_lvm_thinpool_data_used_bytes{pool,volume_group}`

The script runs as root, because `lvs` needs to read the LVM metadata. The
`incus-server1 Storage` Grafana dashboard shows the data percent with visual
thresholds at 70 percent and 85 percent.

### Speed test

Every Sunday at 04:00, with `librespeed-cli` and `--duration 10`. Ten seconds
already reaches a stable rate and transfers about 2 GB. The default duration of
15 seconds transfers about 3 GB.

- `homelab_speedtest_success`
- `homelab_speedtest_download_mbps`, `homelab_speedtest_upload_mbps`
- `homelab_speedtest_ping_ms`, `homelab_speedtest_jitter_ms`
- `homelab_speedtest_info{ip_version, server}`

Run it on demand, outside the weekly schedule:

```sh
$ mise run //incus-server1:speedtest
```

The scrape target is declared in [`config/exporters/values.yaml`](../config/exporters/values.yaml)
under the `node-exporter-static` job. The name must differ from the Kubernetes
`node-exporter` job: vmagent rejects duplicate job names. Apply it with:

```sh
$ mise run deploy-exporters
$ mise run push-grafana-dashboards
```

The dashboard is `incus-server1 Battery` (`grafana/dashboards/incus-server1-battery.json`).
The battery has no temperature sensor, so the dashboard shows the voltage
instead.

### Battery charge limit

The laptop always runs on AC, so battery wear matters. TUXEDO calls the charge
limit function *Flexicharger*. On models newer than the InfinityBook S Gen8 and
the Gemini Gen2, the limit is only available in TUXEDO Control Center, not in
the BIOS. TUXEDO Control Center needs `tuxedo-drivers`, which builds
out-of-tree kernel modules with DKMS. Fedora CoreOS does not ship kernel
headers, so the limit cannot be set from this host.

The limit is already active. The charge controller holds the battery around
90 % and does not charge it up to 100 %:

- `charge_now` stayed at 4 195 000 µAh over several minutes, and the percentage
  stayed at 89 %.
- `status` stayed `Charging`, but the battery current was 0.
- `voltage_now` was 12.752 V, about 4.25 V per cell for the 3-cell pack.

These values are live, not a stale cache. Setting
`/sys/module/battery/parameters/cache_time` to 0 and reading again gives the
same numbers.

Linux cannot read or change this limit:

- The ACPI tables contain no `_BTP` method, so the kernel exposes neither
  `charge_control_end_threshold` nor `charge_behaviour`.
- No TUXEDO module is loaded, and `/dev/tuxedo_io` does not exist.

The setting lives in the embedded controller, so it survives OS reinstalls. It
was probably set by TUXEDO Control Center while the machine still ran TUXEDO OS.
Only TUXEDO Control Center can read or change it, for example from a live USB
stick.

Keeping the battery around 90 % is good for its lifetime. There is nothing to
fix here. The monitoring above is the fallback: watch
`homelab_battery_health_ratio` and replace the battery when it drops too low.

The battery exposes no temperature sensor. Its `hwmon` device only provides
`in0_input` for the voltage and `curr1_input` for the current, which always
reads 0. The `homelab_battery_temperature_celsius` metric is therefore absent
on this host.
