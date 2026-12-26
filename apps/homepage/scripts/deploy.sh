#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

echo "=== Deploying Homepage ==="

echo "  Applying Helmfile..."
helmfile -f helmfile.yaml apply

echo "  Waiting for Homepage to be ready..."
kubectl rollout status deployment homepage -n homepage --timeout=180s > /dev/null

echo ""
echo "=== Done ==="
echo "  https://homepage.sklein.internal"
