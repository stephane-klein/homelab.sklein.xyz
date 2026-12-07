#!/usr/bin/env bash
# Shared helpers for the openwrt-ap scripts.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
OPENWRT_HOST="${OPENWRT_HOST:-192.168.1.1}"
OPENWRT_USER="${OPENWRT_USER:-root}"
OPENWRT_TARGET_VERSION="${OPENWRT_TARGET_VERSION:-25.12.6}"

OPENWRT_SSH_OPTS=(
    -o BatchMode=yes
    -o ConnectTimeout=8
    -o ServerAliveInterval=15
)

die() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}

need() {
    command -v "$1" >/dev/null 2>&1 || die "missing command: $1"
}

ssh_openwrt() {
    ssh "${OPENWRT_SSH_OPTS[@]}" "$OPENWRT_USER@$OPENWRT_HOST" "$@"
}

scp_to_openwrt() {
    scp -O "${OPENWRT_SSH_OPTS[@]}" "$1" "$OPENWRT_USER@$OPENWRT_HOST:$2"
}

scp_from_openwrt() {
    scp -O "${OPENWRT_SSH_OPTS[@]}" "$OPENWRT_USER@$OPENWRT_HOST:$1" "$2"
}

# Render the Wi-Fi template. The two passphrases come from fnox.
render_wireless() {
    : "${OPENWRT_WIFI_PSK:?OPENWRT_WIFI_PSK is not set}"
    : "${OPENWRT_WIFI_PSK_2G:?OPENWRT_WIFI_PSK_2G is not set}"
    minijinja-cli -a none --env "$ROOT/config/wireless.j2"
}

# Hide the Wi-Fi keys before printing a diff or saving a snapshot.
sanitize_wireless() {
    sed -E "s/(option[[:space:]]+(key|password|psk|sae_password)[[:space:]]+).*/\1'[REDACTED]'/"
}

# Refuse a rendered wireless file with a missing or malformed passphrase.
validate_wireless() {
    local file="$1" count
    count="$(awk -F"'" '
        /option key/ {
            n = length($2)
            if (n < 8 || n > 64) exit 2
            c++
        }
        END { print c + 0 }
    ' "$file")" || die "rendered Wi-Fi passphrase has an invalid length"
    [ "$count" -eq 2 ] || die "rendered wireless config must contain two Wi-Fi keys (found $count)"
}
