#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="keel"

echo "=== Deploying Keel ==="

: "${KEEL_BASIC_AUTH_PASSWORD:?KEEL_BASIC_AUTH_PASSWORD is missing (run through fnox exec)}"

if [ "${#KEEL_BASIC_AUTH_PASSWORD}" -lt 16 ]; then
  echo "ERROR: KEEL_BASIC_AUTH_PASSWORD must be at least 16 characters." >&2
  exit 1
fi

echo "  Ensuring namespace and secret..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null
kubectl create secret generic keel-secret \
  -n "$NAMESPACE" \
  --from-literal=BASIC_AUTH_PASSWORD="$KEEL_BASIC_AUTH_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Applying Helmfile..."
helmfile -f helmfile.yaml apply

echo "  Waiting for Keel to be ready..."
kubectl rollout status deployment/keel -n "$NAMESPACE" --timeout=180s

echo ""
echo "=== Done ==="
echo "  Dashboard: https://keel.sklein.internal"
echo "  User:      stephane"
echo "  Password:  gopass show -o homelab/keel/basic-auth-password"
