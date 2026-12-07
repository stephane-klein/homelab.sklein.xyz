#!/usr/bin/env bash
# Read the AP state and save a snapshot in backups/openwrt/.
# Read-only: this script writes nothing on the AP.
set -euo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"
umask 077

ts="$(date -u +%Y%m%dT%H%M%SZ)"
dir="$ROOT/backups/openwrt/collect-$ts"
mkdir -p "$dir/live"

ssh_openwrt 'ubus call system board' > "$dir/system-board.json"
ssh_openwrt 'cat /etc/openwrt_release' > "$dir/openwrt_release"
ssh_openwrt 'cat /proc/mtd' > "$dir/mtd.txt"
ssh_openwrt 'df -h' > "$dir/df.txt"
ssh_openwrt 'free' > "$dir/free.txt"
ssh_openwrt 'if command -v apk >/dev/null 2>&1; then apk list --installed; else opkg list-installed; fi' > "$dir/packages.txt"
ssh_openwrt 'sysupgrade -l' > "$dir/sysupgrade-keep.txt"
ssh_openwrt 'iw dev' > "$dir/iw.txt"
ssh_openwrt 'iwinfo' > "$dir/iwinfo.txt"
ssh_openwrt 'cat /var/etc/odhcpd.conf 2>/dev/null || true' > "$dir/odhcpd.conf"
ssh_openwrt 'logread | grep -E "mt76|MCU message timed out|Hardware restart" | tail -100' > "$dir/mt76.log" || true
ssh_openwrt 'uci export network dhcp firewall system dropbear' > "$dir/uci-export.txt"

for f in network dhcp firewall system dropbear; do
    ssh_openwrt "cat /etc/config/$f" > "$dir/live/$f"
done
ssh_openwrt 'cat /etc/config/wireless' | sanitize_wireless > "$dir/live/wireless"
ssh_openwrt 'cat /etc/dropbear/authorized_keys 2>/dev/null || true' > "$dir/live/authorized_keys"

printf 'inventory saved in %s\n' "$dir"
