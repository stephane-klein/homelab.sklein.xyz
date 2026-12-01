#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

echo "=== TV browser session logs ==="

incus exec incus1:tv-browser1 -- journalctl -u tv-session.service -f
