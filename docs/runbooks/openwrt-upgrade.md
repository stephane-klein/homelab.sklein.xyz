# Upgrade the OpenWrt access point

## Goal / When to use

Upgrade the Xiaomi Mi Router 4A Gigabit Edition from OpenWrt 22.03.2 to a
supported release. The current release is end of life. The 5 GHz radio also
crashes regularly with `mt76x2e ... MCU message timed out` and `Hardware
restart was requested`.

The target release is **25.12.6** (current stable). The image is about 7.3 MiB
and the `firmware` partition is 14.5 MiB.

## Prerequisites

- The workstation is on the LAN and reaches `192.168.1.1`.
  The devbox reaches the AP through `incus-server1`; no USB Ethernet is needed.
- The workstation SSH key is in `/etc/dropbear/authorized_keys` on the AP.
- The Gopass entries exist:
  - `homelab/xiaomi-mi-router-4a-gigabit-edition-openwrt/root`
  - `homelab/wifi/stephane-klein.info_5G/password`
  The two SSIDs use the same passphrase, so this entry feeds both.
- `mise install` has run at the repository root.
- `mise run secrets-check` passes.
- You accept that Wi-Fi clients drop for the duration of the reboot.
- The Bbox keeps the IPv4 default route, the NAT and the IPv6 router
  advertisements. Do not change the Bbox during the upgrade.

## Steps

> Problem at any step? → [Troubleshooting](#troubleshooting)
> AP unreachable after the flash? → [Rollback](#rollback)

1. **Check the current state.** From the repository root:

   ```sh
   $ mise run //openwrt-ap:verify
   ```

   Expect `verification passed` and `info current version: 22.03.2`.
   Note the `mt76 hardware restarts since boot` value. It is the baseline.

2. **Take a backup.** The `upgrade` task does this again, but run it once and
   keep the directory name:

   ```sh
   $ mise run //openwrt-ap:backup
   backup saved in openwrt-ap/backups/openwrt/backup-20261207T183000Z
   ```

   Keep this directory. It contains the pre-upgrade configuration.

3. **Read the configuration diff.** This step writes nothing on the AP:

   ```sh
   $ mise run //openwrt-ap:diff
   ```

   Expect differences on `dhcp` (the explicit `ra 'disabled'` and
   `dhcpv6 'disabled'`) and comments in the other files. The Wi-Fi keys are
   `[REDACTED]`.

4. **Download and flash the image.** Replace the version if needed:

   ```sh
   $ mise run //openwrt-ap:upgrade -- 25.12.6
   ```

   The task:

   - downloads the image and `sha256sums` into
     `openwrt-ap/backups/openwrt/images/25.12.6/`;
   - verifies the SHA256 locally;
   - runs the preflight `verify`;
   - takes a fresh backup;
   - copies the image to `/tmp` on the AP and checks its SHA256 again;
   - runs `sysupgrade -v`, which keeps the current `/etc/config`;
   - waits up to 10 minutes for the AP to answer with the new version;
   - runs `verify 25.12.6`.

   The SSH session drops during the reboot. This is expected. The AP returns in
   about 2 to 3 minutes.

5. **Check the AP after the reboot.** If the upgrade task failed before the
   verification, run:

   ```sh
   $ mise run //openwrt-ap:verify -- 25.12.6
   ```

   The AP keeps the Dropbear host keys and the SSH key across the upgrade, so
   the same SSH session settings work.

6. **Apply the repository configuration.** The upgrade kept the old files. This
   step installs the files from `config/` and adds the explicit DHCP/RA options:

   ```sh
   $ mise run //openwrt-ap:apply
   ```

   The task starts a 5-minute guard before it reloads the network and Wi-Fi. If
   the verification fails, the guard restores the previous configuration and
   reboots the AP. The guard lives in `/tmp`: a reboot during the reload cancels
   it. In that case, run `verify` and `diff` to inspect the configuration that
   is actually running.

7. **Check IPv4.** From a workstation on the LAN:

   ```sh
   $ ip -4 route
   default via 192.168.1.1
   $ curl -4 -sS -o /dev/null -w '%{http_code}\n' https://www.cloudflare.com/cdn-cgi/trace
   200
   ```

   The AP is the IPv4 gateway. The Bbox does the NAT.

8. **Check IPv6.** The AP must not send router advertisements. The Bbox does.
   From a workstation on the 5 GHz SSID:

   ```sh
   $ ip -6 route
   default via fe80::... dev wlan0
   $ curl -6 -sS -o /dev/null -w '%{http_code}\n' https://www.cloudflare.com/cdn-cgi/trace
   200
   ```

   On the AP:

   ```sh
   $ ssh root@192.168.1.1 'ip -6 addr show dev br-lan'
   inet6 2001:861:8b91:6620::1/64 scope global
   ```

   The AP address is for management only.

9. **Test the 5 GHz radio.** Connect a client to `stephane-klein.info_5G` and
   run a large transfer for several minutes. On the AP, watch the kernel log:

   ```sh
   $ ssh root@192.168.1.1 'logread -f | grep -E "mt76|MCU message timed out|Hardware restart"'
   ```

   If the log stays quiet, the upgrade improved the situation. If the resets
   continue, see [Known issue](../../openwrt-ap/README.md#known-issue-mt76x2e-hardware-restarts).

10. **Record the run.** Add a row to the execution history at the bottom of this
    file and to [`docs/ops-log.md`](../ops-log.md).

## Verification

From the repository root:

```sh
$ mise run //openwrt-ap:verify -- 25.12.6
```

Expected checks:

- model `Xiaomi Mi Router 4A Gigabit Edition`;
- version `25.12.6`;
- LAN address `192.168.1.1`;
- default route `192.168.1.254`;
- IPv6 address `2001:861:8b91:6620::1/64`;
- no RA and no DHCPv6 from the AP;
- IPv4 DHCP server enabled;
- both SSIDs up. The 5 GHz check is a warning while the known MT76x2E issue is
  active, so it does not fail the run.

## Troubleshooting

1. **The upgrade task reports a checksum mismatch.**
   Delete `openwrt-ap/backups/openwrt/images/25.12.6/` and run the task again. The image
   and `sha256sums` must come from the same release directory.

2. **The AP does not answer after 10 minutes.**
   Wait one more minute, then check the LAN LED. If the LED is off, use the
   serial console or the failsafe mode. Do not power off the AP during the
   flash.

3. **The AP answers on 22.03.2 after the flash.**
   The flash did not happen. Read the `sysupgrade` output. The usual cause is a
   wrong image or a full `/tmp`. Check `df -h /tmp` on the AP.

4. **The AP answers on 25.12.6 but `apply` fails.**
   The 5-minute guard restores the previous configuration. Read the failed
   check. Fix the file in `config/`, run `diff`, then `apply` again.

5. **`apply` loses the SSH session and does not confirm.**
   The guard restores the old configuration after 5 minutes. Reconnect and run
   `diff` to find the bad change. A wrong `network` file can move the LAN
   address; the guard brings it back.

6. **The 5 GHz radio still resets.**
   This is the known MT76x2E problem. The upgrade is not a guaranteed fix.
   Use Ethernet or the 2.4 GHz SSID for large transfers. You can also try
   `cell_density '0'`, a fixed channel, or `VHT40`. If the resets remain
   frequent, replace the AP.

7. **`apply` fails and the log says `INVALID_WPA_PSK`.**
   The rendered Wi-Fi key is empty or malformed. `validate_wireless` refuses
   that file before it reaches the AP. Check that `render_wireless` calls
   `minijinja-cli --env` and that the template reads `ENV.OPENWRT_WIFI_PSK`
   and `ENV.OPENWRT_WIFI_PSK_2G`. To restore the Wi-Fi immediately, push the
   `wireless` file from the pre-apply backup and run `wifi reload`.

## Rollback

Use this only after the upgrade, when the AP is reachable and the new release
does not work.

```sh
$ mise run //openwrt-ap:rollback -- "$PWD/openwrt-ap/backups/openwrt/backup-20261207T201046Z"
```

For this run, `backup-20261207T201046Z` is the configuration saved by the upgrade
task just before the flash. The backups taken later (`backup-20261207T201520Z`,
`backup-20261207T201601Z`) contain the 25.12.6 configuration and are not suitable
for a 22.03.2 rollback.

The task flashes the 22.03.2 image and restores the `sysupgrade` backup from the
named directory. It waits for the AP and runs `verify 22.03.2`.

If the AP is unreachable, use the failsafe mode:

1. Power off the AP.
2. Power on and press the reset button when the LED flashes.
3. Connect a workstation to a LAN port and use `192.168.1.1`.
4. Run `mount_root`.
5. Run `sysupgrade -n` with the 22.03.2 image from
   `openwrt-ap/backups/openwrt/images/22.03.2/`.

The failsafe mode does not start the Wi-Fi. Use an Ethernet cable.

## Execution history

| Date | Executed by | Result |
|------|-------------|--------|
| 2026-12-07 | Stéphane | Success — 25.12.6, config applied, `verify` passed, both SSIDs up; 5 GHz load test pending |
