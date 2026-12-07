#!/usr/bin/env bash
# Save the AP configuration and metadata outside the device.
# The tarballs contain the Wi-Fi passphrases: the directory is mode 0700.
set -euo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"
umask 077

ts="$(date -u +%Y%m%dT%H%M%SZ)"
dir="$ROOT/backups/openwrt/backup-$ts"
mkdir -p "$dir"

ssh_openwrt "sysupgrade -b /tmp/sysupgrade-$ts.tar.gz"
scp_from_openwrt "/tmp/sysupgrade-$ts.tar.gz" "$dir/sysupgrade-$ts.tar.gz"

ssh_openwrt "tar czf /tmp/etc-config-$ts.tgz /etc/config"
scp_from_openwrt "/tmp/etc-config-$ts.tgz" "$dir/etc-config-$ts.tgz"

ssh_openwrt 'ubus call system board' > "$dir/system-board.json"
ssh_openwrt 'cat /etc/openwrt_release' > "$dir/openwrt_release"
ssh_openwrt 'if command -v apk >/dev/null 2>&1; then apk list --installed; else opkg list-installed; fi' > "$dir/packages.txt"
ssh_openwrt 'cat /proc/mtd' > "$dir/mtd.txt"
ssh_openwrt 'df -h' > "$dir/df.txt"
ssh_openwrt 'iwinfo' > "$dir/iwinfo.txt"
ssh_openwrt 'logread | grep -E "mt76|MCU message timed out|Hardware restart" | tail -100' > "$dir/mt76.log" || true

(
    cd "$dir"
    sha256sum ./*.tar.gz ./*.tgz > SHA256SUMS
)

printf 'backup saved in %s\n' "$dir"
