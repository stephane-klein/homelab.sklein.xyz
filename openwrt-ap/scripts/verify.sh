#!/usr/bin/env bash
# Check the AP state against the expectations of this repository.
# Usage: verify.sh [expected-version]
set -euo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"

expected="${1:-}"
fail=0

pass() { printf 'ok   %s\n' "$1"; }
fail_check() { printf 'FAIL %s\n' "$1"; fail=1; }
check() {
    local label="$1"
    shift
    if "$@"; then pass "$label"; else fail_check "$label"; fi
}

default_route_ok() {
    ssh_openwrt 'ip route' | grep -q '^default via 192.168.1.254 '
}
ipv6_ok() {
    ssh_openwrt 'ip -6 addr show dev br-lan' | grep -q '2001:861:8b91:6620::1/64'
}
ra_ok() {
    local ra
    ra="$(ssh_openwrt 'uci get dhcp.lan.ra 2>/dev/null || true')"
    [ -z "$ra" ] || [ "$ra" = "disabled" ]
}
dhcpv6_ok() {
    local v
    v="$(ssh_openwrt 'uci get dhcp.lan.dhcpv6 2>/dev/null || true')"
    [ -z "$v" ] || [ "$v" = "disabled" ]
}
dhcp4_server_ok() {
    local v
    v="$(ssh_openwrt 'uci get dhcp.lan.ignore 2>/dev/null || true')"
    [ "$v" != "1" ]
}
radio_24_ok() {
    ssh_openwrt 'iwinfo' | grep -q 'ESSID: "stephane-klein.info"'
}
radio_5_ok() {
    ssh_openwrt 'iwinfo' | grep -q 'ESSID: "stephane-klein.info_5G"'
}

board="$(ssh_openwrt 'ubus call system board')"
model="$(printf '%s' "$board" | jq -r '.model')"
version="$(printf '%s' "$board" | jq -r '.release.version')"

check "model is Xiaomi Mi Router 4A Gigabit Edition" \
    test "$model" = "Xiaomi Mi Router 4A Gigabit Edition"
if [ -n "$expected" ]; then
    check "version is $expected" test "$version" = "$expected"
fi
check "LAN address is 192.168.1.1" \
    test "$(ssh_openwrt 'uci get network.lan.ipaddr')" = "192.168.1.1"
check "default route goes to 192.168.1.254" default_route_ok
check "IPv6 address 2001:861:8b91:6620::1/64 is on br-lan" ipv6_ok
check "router advertisements are disabled on the LAN" ra_ok
check "DHCPv6 is disabled on the LAN" dhcpv6_ok
check "IPv4 DHCP server is enabled on the LAN" dhcp4_server_ok
check "2.4 GHz SSID is up" radio_24_ok
if radio_5_ok; then
    printf 'ok   5 GHz SSID is up\n'
else
    printf 'warn 5 GHz SSID is down; this is the known MT76x2E issue, not a config failure\n'
fi

mt76_count="$(ssh_openwrt 'logread | grep -c "Hardware restart" || true')"
printf 'info mt76 hardware restarts since boot: %s\n' "$mt76_count"
overlay_free="$(ssh_openwrt 'df -h /overlay' | awk 'NR==2 {print $4}')"
printf 'info overlay free space: %s\n' "$overlay_free"
printf 'info current version: %s\n' "$version"

if [ "$fail" -ne 0 ]; then
    printf 'verification failed\n' >&2
    exit 1
fi
printf 'verification passed\n'
