#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

echo "=== Destroying Rustrak (destructive) ==="
echo "  The rustrak-data PVC is deleted with the release."
echo "  All events, issues, source maps and replays are lost."

helmfile -f helmfile.yaml destroy

kubectl delete secret rustrak-secret -n rustrak --ignore-not-found=true >/dev/null 2>&1 || true
kubectl delete secret rustrak-bootstrap-tokens -n rustrak --ignore-not-found=true >/dev/null 2>&1 || true

echo "=== Done ==="
