#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR/.."

NAMESPACE="sklein-xyz"

echo "=== Destroying sklein.xyz on k3s (destructive) ==="
echo "  The k3s PostgreSQL and GoatCounter data will be lost."
echo "  The old instance on triton and the DNS records are not changed."

helmfile -f helmfile.yaml destroy
kubectl delete namespace "$NAMESPACE" --ignore-not-found=true

echo "=== Done ==="
