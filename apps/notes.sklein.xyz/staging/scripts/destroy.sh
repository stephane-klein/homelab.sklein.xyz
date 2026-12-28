#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR/.."

NAMESPACE="notes-staging"

echo "=== Destroying staging Notes (destructive) ==="
echo "  The staging Elasticsearch data and static files will be lost."

helmfile -f helmfile.yaml destroy
kubectl delete namespace "$NAMESPACE" --ignore-not-found=true

echo "=== Done ==="
