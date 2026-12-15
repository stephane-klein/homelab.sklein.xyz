# OpenWrt access point

This directory manages the Xiaomi Mi Router 4A Gigabit Edition that provides
the Wi-Fi network. The device runs OpenWrt and sits behind the Bouygues Bbox.

## Hardware

- Model: Xiaomi Mi Router 4A Gigabit Edition
- SoC: MediaTek MT7621
- RAM: 128 MB
- Flash: 16 MB (14.5 MiB for the `firmware` partition)
- 2.4 GHz: MediaTek MT7603E (`radio0`)
- 5 GHz: MediaTek MT76x2E (`radio1`)
- OpenWrt target: `ramips/mt7621`
- Board name: `xiaomi,mi-router-4a-gigabit`

## Network role

The AP is a one-armed IPv4 router behind the Bbox:

- `br-lan` carries `lan1` and `lan2`. The WAN port is unused.
- The AP address is `192.168.1.1/24`.
- The Bbox is the IPv4 gateway at `192.168.1.254`. It does the NAT.
- The AP is the IPv4 DHCP and DNS server for the LAN.
- The Bbox must not serve DHCP on this LAN. Two DHCP servers would race.
- The AP reserves `192.168.1.126` for `nuc-i7-gen11`, the public ingress
  node. The Bbox forwards TCP 80 and 443 to this address.
- IPv6 stays on the Bbox. The AP has `2001:861:8b91:6620::1/64` on
  `br-lan` for management. It sends no router advertisement and no DHCPv6.

```text
                 Internet
                    |
              Bouygues Bbox
              192.168.1.254
              IPv4 NAT, IPv6 RA
                    |
              switch / LAN
                    |
        +-----------+-----------+
        |                       |
   Xiaomi AP                workstations
   192.168.1.1             192.168.1.0/24
   DHCP, DNS, Wi-Fi
```

## Managed files

The repository owns these files in `/etc/config`:

| File | Content |
|---|---|
| `network` | Bridge, LAN address, default route, IPv6 management address |
| `wireless.j2` | Radios, SSIDs, encryption, channels. The two keys are templates. |
| `dhcp` | dnsmasq, IPv4 pool, static lease for the public ingress node, local `mabbox.bytel.fr` DNS record, no RA, no DHCPv6 |
| `firewall` | Default zones, `lan` forwarding for the one-armed router |
| `system` | Hostname, timezone, NTP |
| `dropbear` | SSH port and password policy |
| `authorized_keys` | Public key used by the workstation |

The scripts do not manage the other files in `/etc/config`. The `sysupgrade`
backup keeps them.

## Secrets

[`fnox.toml`](./fnox.toml) declares three variables backed by two Gopass
entries. Both SSIDs use the same passphrase, so the two Wi-Fi variables read the
same entry.

| Variable | Gopass entry | Use |
|---|---|---|
| `OPENWRT_ROOT_PASSWORD` | `homelab/xiaomi-mi-router-4a-gigabit-edition-openwrt/root` | LuCI and recovery. SSH root password auth is off. |
| `OPENWRT_WIFI_PSK` | `homelab/wifi/stephane-klein.info_5G/password` | WPA3 SAE key for the 5 GHz SSID |
| `OPENWRT_WIFI_PSK_2G` | `homelab/wifi/stephane-klein.info_5G/password` | WPA2 key for the 2.4 GHz SSID (same value as the 5 GHz SSID) |

The Wi-Fi template contains placeholders. `fnox exec` injects the values, and
`minijinja-cli` renders the file in a temporary directory. The keys never enter
git and never appear in a diff.

The root password is for LuCI. The running Dropbear has root password
authentication disabled (`-g`). The workstation authenticates with its SSH key.

## Commands

Run the tasks from the repository root:

```sh
$ mise run //openwrt-ap:collect   # read the AP, save a snapshot in openwrt-ap/backups/openwrt/
$ mise run //openwrt-ap:diff      # show the diff, write nothing on the AP
$ mise run //openwrt-ap:backup    # save config and metadata outside the AP
$ mise run //openwrt-ap:apply     # back up, apply, verify, confirm
$ mise run //openwrt-ap:verify    # check the expected state
$ mise run //openwrt-ap:upgrade -- 25.12.6
$ mise run //openwrt-ap:rollback -- "$PWD/openwrt-ap/backups/openwrt/backup-<timestamp>"
```

The scripts connect to `192.168.1.1` with the workstation SSH key. Set
`OPENWRT_HOST` to use another address.

### First use on a new workstation

1. Add the workstation public key to the AP. Use LuCI at `http://192.168.1.1`,
   or the serial console. The root password is in Gopass.
2. Run `mise install` at the repository root.
3. Run `mise run secrets-check`. It must find the AP entries.
4. Run `mise run //openwrt-ap:verify`.

## Applying a change

1. Edit the file in `config/`.
2. Run `mise run //openwrt-ap:diff` and read the diff. The two Wi-Fi keys are
   shown as `[REDACTED]`.
3. Run `mise run //openwrt-ap:apply`.

`apply` does five things:

- it runs `backup.sh`;
- it copies `/etc/config` to `/tmp/openwrt-ap-apply/config.before`;
- it installs the new files and the SSH key;
- it starts a guard that restores the old config and reboots after 5 minutes;
- it reloads the network and Wi-Fi, then runs `verify.sh`.

If the verification passes, the script creates `/tmp/openwrt-ap-confirmed` and
the guard does nothing. If the verification fails, the guard restores the old
configuration after 5 minutes. You can cancel the restore yourself:

```sh
$ ssh root@192.168.1.1 'touch /tmp/openwrt-ap-confirmed'
```

The guard lives in `/tmp`. It does not survive a reboot. A configuration
that breaks the network at boot needs the failsafe mode.

## Backup

`backup.sh` saves two archives and some metadata in
`openwrt-ap/backups/openwrt/backup-<timestamp>/`:

- `sysupgrade-<timestamp>.tar.gz`, from `sysupgrade -b`;
- `etc-config-<timestamp>.tgz`, from `/etc/config`;
- the board information, package list, MTD table, free space, radio state and
  MT76 kernel log.

The archives contain the Wi-Fi keys. The directory is mode 0700 and the files
are mode 0600. `backups/` is in `.gitignore`.

## Upgrade

Read the runbook first: [`docs/runbooks/openwrt-upgrade.md`](../docs/runbooks/openwrt-upgrade.md).

The upgrade uses the official `squashfs-sysupgrade.bin` image:

```sh
$ mise run //openwrt-ap:upgrade -- 25.12.6
```

The script downloads the image, checks its SHA256 against `sha256sums`, checks
the copy on the AP, runs `sysupgrade` with the current configuration, waits for
the AP to return, and verifies the new version.

The base image does not keep packages that are not part of the default image.
The current AP only has the default packages and LuCI, so no custom build is
needed. Check `openwrt-ap/backups/openwrt/backup-<timestamp>/packages.txt` before a future
upgrade if you install extra packages.

The first upgrade does not apply the repository configuration in the same step.
It keeps the current configuration, then `apply` enforces the repository files.
This separates a failed flash from a failed configuration change.

## Verification

`verify.sh` checks:

- the board model;
- the optional expected version;
- the LAN address `192.168.1.1`;
- the default route to `192.168.1.254`;
- the IPv6 address `2001:861:8b91:6620::1/64`;
- no router advertisement and no DHCPv6 from the AP;
- the IPv4 DHCP server is enabled;
- the 2.4 GHz and 5 GHz SSIDs are up.

It also prints the MT76 hardware restart count since boot and the free space on
`/overlay`. These two values are information, not failures.

## Known issue: MT76x2E hardware restarts

The 5 GHz radio uses the MT76x2E chip and a firmware image from 2016. Under load
it can print `MCU message ... timed out` and `Hardware restart was requested`.
The Wi-Fi then reconnects, often with IPv6 problems.

OpenWrt issue: <https://github.com/openwrt/openwrt/issues/8984>

The upgrade brings a newer kernel and a newer MT76 driver. It may recover faster
after a reset. It does not guarantee that the reset disappears.

If the reset continues after the upgrade:

- prefer Ethernet for large transfers;
- use the 2.4 GHz SSID, which uses the separate MT7603E chip;
- try `cell_density '0'` and a fixed 5 GHz channel;
- try `htmode 'VHT40'` instead of `VHT80`;
- replace the AP if the crashes remain frequent.

## Recovery

The AP keeps the Dropbear host keys and `authorized_keys` across `sysupgrade`.
The SSH key still works after the upgrade.

If the AP does not answer after a change:

1. Wait 5 minutes. The `apply` guard restores the previous configuration.
2. If the guard did not run, use the failsafe mode:
   - power off the AP;
   - power on and press the reset button when the LED flashes;
   - connect a workstation to a LAN port and use `192.168.1.1`;
   - run `mount_root` and then `sysupgrade -n` with a known image.
3. Reflash the 22.03.2 image and restore a backup:

```sh
$ mise run //openwrt-ap:rollback -- "$PWD/openwrt-ap/backups/openwrt/backup-<timestamp>"
```

## Related documents

- [Upgrade runbook](../docs/runbooks/openwrt-upgrade.md)
- [ADR 003: OpenWrt configuration as code](../docs/decisions/2026-12_003-openwrt-config-as-code.md)
- [Secrets: Gopass and Fnox](../docs/agents/secrets.md)
