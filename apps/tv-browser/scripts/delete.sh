#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

echo "=== Deleting tv-browser1 from incus1 (destructive) ==="

incus-apply -d -y instance.yaml incus1:
