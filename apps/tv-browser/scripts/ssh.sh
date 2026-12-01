#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

echo "=== Shell into tv-browser1 ==="

incus exec incus1:tv-browser1 -- bash
