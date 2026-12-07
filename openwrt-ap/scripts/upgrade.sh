#!/usr/bin/env bash
# Download, verify and flash an OpenWrt sysupgrade image.
# Usage: upgrade.sh [version]   (default: OPENWRT_TARGET_VERSION)
set -euo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"

version="${1:-${OPENWRT_TARGET_VERSION:-}}"
[ -n "$version" ] || die "usage: upgrade.sh <version>"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "invalid version: $version"

need curl
need jq
need sha256sum

file="openwrt-$version-ramips-mt7621-xiaomi_mi-router-4a-gigabit-squashfs-sysupgrade.bin"
base="https://downloads.openwrt.org/releases/$version/targets/ramips/mt7621"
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

"$ROOT/scripts/verify.sh"
"$ROOT/scripts/backup.sh"

scp_to_openwrt "$dir/$file" "/tmp/$file"
local_sum="$(sha256sum "$dir/$file" | awk '{print $1}')"
remote_sum="$(ssh_openwrt "sha256sum /tmp/$file" | awk '{print $1}')"
[ "$remote_sum" = "$local_sum" ] || die "checksum mismatch on the AP"

printf 'flashing %s; the SSH session drops during the reboot\n' "$version"
# The ubus call inside sysupgrade returns 246 when the reboot closes the
# connection. The version check below is the real success test.
ssh_openwrt "sysupgrade -v /tmp/$file" || true

now=""
for _ in $(seq 1 60); do
    sleep 10
    if board="$(ssh_openwrt 'ubus call system board' 2>/dev/null)"; then
        now="$(printf '%s' "$board" | jq -r '.release.version')"
        printf 'AP responds with version %s\n' "$now"
        [ "$now" = "$version" ] && break
    fi
done
[ "$now" = "$version" ] || die "the AP did not come back on $version; see the rollback runbook"

ok=0
for _ in 1 2 3 4 5 6; do
    if "$ROOT/scripts/verify.sh" "$version"; then
        ok=1
        break
    fi
    sleep 10
done
[ "$ok" -eq 1 ] || exit 1
