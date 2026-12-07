#!/usr/bin/env bash
# Restore the 22.03.2 image and a pre-upgrade configuration backup.
# Usage: rollback.sh [backup-dir]   (default: latest backups/openwrt/backup-*)
set -euo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"

need curl
need jq
need sha256sum

backup_dir="${1:-}"
[ -n "$backup_dir" ] || die "usage: rollback.sh <backup-dir> (use the backup taken before the upgrade)"
tarball="$(ls "$backup_dir"/sysupgrade-*.tar.gz 2>/dev/null | head -1 || true)"
[ -n "$tarball" ] || die "no sysupgrade backup in $backup_dir"

version="22.03.2"
file="openwrt-$version-ramips-mt7621-xiaomi_mi-router-4a-gigabit-squashfs-sysupgrade.bin"
base="https://archive.openwrt.org/releases/$version/targets/ramips/mt7621"
dir="$ROOT/backups/openwrt/images/$version"
mkdir -p "$dir"

if [ ! -f "$dir/$file" ]; then
    curl -fL --retry 3 -o "$dir/$file" "$base/$file"
fi
if [ ! -f "$dir/sha256sums" ]; then
    curl -fL --retry 3 -o "$dir/sha256sums" "$base/sha256sums"
fi
(
    cd "$dir"
    grep -E "[ *]${file}$" sha256sums | sha256sum -c -
)

scp_to_openwrt "$dir/$file" "/tmp/$file"
scp_to_openwrt "$tarball" "/tmp/pre-upgrade.tar.gz"

printf 'flashing %s and restoring %s\n' "$version" "$tarball"
# The ubus call inside sysupgrade returns 246 when the reboot closes the
# connection. The version check below is the real success test.
ssh_openwrt "sysupgrade -v -f /tmp/pre-upgrade.tar.gz /tmp/$file" || true

now=""
for _ in $(seq 1 60); do
    sleep 10
    if board="$(ssh_openwrt 'ubus call system board' 2>/dev/null)"; then
        now="$(printf '%s' "$board" | jq -r '.release.version')"
        printf 'AP responds with version %s\n' "$now"
        [ "$now" = "$version" ] && break
    fi
done
[ "$now" = "$version" ] || die "the AP did not come back on $version"

"$ROOT/scripts/verify.sh" "$version"
