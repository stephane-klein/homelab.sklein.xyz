#!/usr/bin/env bash
# Compare the repository config with the AP, or apply it.
# Default is a dry run: nothing is written on the AP.
set -euo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"

mode="${1:---diff}"
case "$mode" in
    --diff|--apply) ;;
    *) die "usage: apply.sh [--diff|--apply]" ;;
esac

need minijinja-cli
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/new" "$tmp/live"

manage_wireless=1
if [ -z "${OPENWRT_WIFI_PSK_2G:-}" ]; then
    manage_wireless=0
    printf 'notice: OPENWRT_WIFI_PSK_2G is not set; /etc/config/wireless is left unchanged\n'
else
    render_wireless > "$tmp/new/wireless"
    validate_wireless "$tmp/new/wireless"
    sanitize_wireless < "$tmp/new/wireless" > "$tmp/new/wireless.sanitized"
fi

for f in network dhcp firewall system dropbear authorized_keys; do
    cp "$ROOT/config/$f" "$tmp/new/$f"
done

for f in network dhcp firewall system dropbear; do
    ssh_openwrt "cat /etc/config/$f" > "$tmp/live/$f"
done
if [ "$manage_wireless" -eq 1 ]; then
    ssh_openwrt 'cat /etc/config/wireless' | sanitize_wireless > "$tmp/live/wireless"
fi
ssh_openwrt 'cat /etc/dropbear/authorized_keys 2>/dev/null || true' > "$tmp/live/authorized_keys"

changed=0
for f in network dhcp firewall system dropbear; do
    if ! diff -u "$tmp/live/$f" "$tmp/new/$f"; then
        changed=1
    fi
done
if [ "$manage_wireless" -eq 1 ] && ! diff -u "$tmp/live/wireless" "$tmp/new/wireless.sanitized"; then
    changed=1
fi
if ! grep -qF "$(cat "$tmp/new/authorized_keys")" "$tmp/live/authorized_keys"; then
    printf 'the managed SSH key is missing on the AP\n'
    changed=1
fi

if [ "$mode" = "--diff" ]; then
    if [ "$changed" -eq 0 ]; then
        printf 'no change\n'
    fi
    exit 0
fi

"$ROOT/scripts/backup.sh"

remote_dir="/tmp/openwrt-ap-apply"
ssh_openwrt "rm -rf '$remote_dir'; mkdir -p '$remote_dir/new'"
for f in network dhcp firewall system dropbear; do
    scp_to_openwrt "$tmp/new/$f" "$remote_dir/new/$f"
done
if [ "$manage_wireless" -eq 1 ]; then
    scp_to_openwrt "$tmp/new/wireless" "$remote_dir/new/wireless"
fi
scp_to_openwrt "$tmp/new/authorized_keys" "$remote_dir/new/authorized_keys"

ssh_openwrt "sh -s '$remote_dir'" <<'REMOTE'
set -eu
dir="$1"
cp -a /etc/config "$dir/config.before"
for f in network dhcp firewall system dropbear; do
    cp "$dir/new/$f" "/etc/config/$f"
done
if [ -f "$dir/new/wireless" ]; then
    cp "$dir/new/wireless" /etc/config/wireless
fi
mkdir -p /etc/dropbear
touch /etc/dropbear/authorized_keys
if ! grep -qF "$(cat "$dir/new/authorized_keys")" /etc/dropbear/authorized_keys; then
    printf '\n# BEGIN openwrt-ap\n' >> /etc/dropbear/authorized_keys
    cat "$dir/new/authorized_keys" >> /etc/dropbear/authorized_keys
    printf '# END openwrt-ap\n' >> /etc/dropbear/authorized_keys
fi
cat > /tmp/openwrt-ap-guard.sh <<GUARD
#!/bin/sh
sleep 300
[ -e /tmp/openwrt-ap-confirmed ] && exit 0
cp -a "$dir/config.before/." /etc/config/
reboot
GUARD
chmod +x /tmp/openwrt-ap-guard.sh
nohup /tmp/openwrt-ap-guard.sh >/tmp/openwrt-ap-guard.log 2>&1 &
printf 'revert guard started (300 s)\n'
REMOTE

# The SSH session may drop while the network or hostapd restarts.
ssh_openwrt 'reload_config' || true
ssh_openwrt 'wifi reload' || true
sleep 15

ok=0
for _ in 1 2 3 4 5 6; do
    if "$ROOT/scripts/verify.sh"; then
        ok=1
        break
    fi
    sleep 10
done

if [ "$ok" -eq 1 ]; then
    ssh_openwrt 'touch /tmp/openwrt-ap-confirmed'
    printf 'configuration applied and confirmed\n'
else
    printf 'verification failed; the AP restores the previous config and reboots in 5 minutes\n' >&2
    printf 'run touch /tmp/openwrt-ap-confirmed on the AP to cancel the restore\n' >&2
    exit 1
fi
