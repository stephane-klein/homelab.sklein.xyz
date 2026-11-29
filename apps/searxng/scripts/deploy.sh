#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="searxng"

echo "=== Deploying SearXNG ==="

: "${SEARXNG_SECRET_KEY:?SEARXNG_SECRET_KEY is missing (run through fnox exec)}"

echo "  Ensuring namespace and secret..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null
kubectl create secret generic searxng-secret \
  -n "$NAMESPACE" \
  --from-literal=secret-key="$SEARXNG_SECRET_KEY" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Applying Helmfile..."
helmfile -f helmfile.yaml apply

echo ""
echo "=== Done ==="
echo "  UI:  https://searxng.sklein.internal"
echo "  API: https://searxng.sklein.internal/search?q=homelab&format=json"
