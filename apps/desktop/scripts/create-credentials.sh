#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Create the desktop VNC and RDP passwords. Run this once before the first
# apply. It is idempotent.

VNC_PATH="homelab/desktop/vnc/password"
RDP_PATH="homelab/desktop/rdp/password"

echo "=== Creating desktop credentials ==="

if ! fnox get VNC_PASSWORD >/dev/null 2>&1; then
    echo "  Generating the VNC password (8 characters)..."
    # The VNC protocol limits the password to 8 characters.
    VNC_PASSWORD="$(openssl rand -hex 4)"
    printf '%s' "$VNC_PASSWORD" | \
        fnox set VNC_PASSWORD --provider gopass --key-name "$VNC_PATH"
else
    echo "  VNC password already present: OK"
fi

if ! fnox get RDP_PASSWORD >/dev/null 2>&1; then
    echo "  Generating the RDP password..."
    RDP_PASSWORD="$(openssl rand -hex 24)"
    printf '%s' "$RDP_PASSWORD" | \
        fnox set RDP_PASSWORD --provider gopass --key-name "$RDP_PATH"
else
    echo "  RDP password already present: OK"
fi

fnox daemon clear 2>/dev/null || true

echo ""
echo "=== Done ==="
echo "  Next: mise run //apps/desktop:apply"
