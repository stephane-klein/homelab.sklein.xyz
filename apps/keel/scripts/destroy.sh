#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

echo "=== Destroying Keel (destructive) ==="

helmfile -f helmfile.yaml destroy

kubectl delete secret keel-secret -n keel --ignore-not-found=true >/dev/null 2>&1 || true

echo "=== Done ==="
