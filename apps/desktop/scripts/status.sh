#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

INSTANCE="incus1:desktop1"

echo "=== Instance ==="
incus list incus1: --format csv -c ns | grep '^desktop1,' || true

echo ""
echo "=== Headless session ==="
incus exec "$INSTANCE" -- systemctl status gnome-headless-session@stephane.service --no-pager -l || true

echo ""
echo "=== Remote Desktop settings ==="
incus exec "$INSTANCE" -- bash -c '
  uid="$(id -u stephane)"
  runuser -u stephane -- env HOME=/home/stephane \
    XDG_RUNTIME_DIR="/run/user/${uid}" \
    DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/${uid}/bus" \
    grdctl --headless status
' || true

echo ""
echo "=== Listening ports ==="
incus exec "$INSTANCE" -- bash -c 'ss -ltn | grep -E ":(5900|3389)\b"' || true
