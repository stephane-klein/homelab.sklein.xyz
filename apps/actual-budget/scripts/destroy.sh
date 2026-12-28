#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

echo "=== Destroying Actual Budget (destructive) ==="
echo "  The actual-budget-data PVC is deleted with the release."
echo "  All budgets stored on the SQLite volume are lost."

helmfile -f helmfile.yaml destroy

kubectl delete secret actual-budget-secrets -n actual-budget --ignore-not-found=true >/dev/null 2>&1 || true
kubectl delete configmap actual-budget-ca -n actual-budget --ignore-not-found=true >/dev/null 2>&1 || true

echo "=== Done ==="
