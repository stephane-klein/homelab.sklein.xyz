#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

echo "=== Desktop session logs ==="

incus exec incus1:desktop1 -- journalctl -f \
    -u gnome-headless-session@stephane.service \
    --user-unit gnome-remote-desktop-headless.service
