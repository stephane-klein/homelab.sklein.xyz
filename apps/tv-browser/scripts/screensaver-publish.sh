#!/usr/bin/env bash
# Fetch landscape pictures and push them to the tv-browser screensaver.
set -euo pipefail

cd "$(dirname "$0")/../"

INSTANCE="incus1:tv-browser1"
DIR="/var/lib/tv-screensaver"
SOURCE="${1:-wikimedia}"

echo "=== Fetching landscape pictures (${SOURCE}) ==="
python3 scripts/screensaver-fetch.py --source "$SOURCE"

echo "=== Publishing to ${INSTANCE} ==="
incus exec "$INSTANCE" -- mkdir -p "$DIR" </dev/null
incus exec "$INSTANCE" -- rm -rf "$DIR/photos" "$DIR/manifest.json" </dev/null
tar -C .screensaver -cf - . | incus exec "$INSTANCE" -- tar -xf - -C "$DIR"

count=$(python3 -c 'import json; print(len(json.load(open(".screensaver/manifest.json"))["photos"]))')
echo "Done: ${count} pictures in ${DIR}/manifest.json"

# Reload the kiosk if it is on screen, so the new manifest is read.
if incus exec "$INSTANCE" -- systemctl is-active --quiet tv-screensaver.service; then
    incus exec "$INSTANCE" -- systemctl restart tv-screensaver.service </dev/null
fi
