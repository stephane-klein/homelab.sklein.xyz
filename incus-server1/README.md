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
