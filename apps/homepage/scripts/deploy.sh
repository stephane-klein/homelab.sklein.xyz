#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

echo "=== Deploying Homepage ==="

echo "  Checking for Keel image drift..."
"$(git rev-parse --show-toplevel)/scripts/check-keel-image-drift.py" --helmfile helmfile.yaml

echo "  Applying Helmfile..."
helmfile -f helmfile.yaml apply

echo "  Waiting for Homepage to be ready..."
kubectl rollout status deployment homepage -n homepage --timeout=180s > /dev/null

echo ""
echo "=== Done ==="
echo "  https://homepage.sklein.internal"
