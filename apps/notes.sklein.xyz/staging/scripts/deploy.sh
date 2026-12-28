#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR/.."

NAMESPACE="notes-staging"

echo "=== Deploying staging Notes ==="

echo "  Ensuring namespace..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Applying Helmfile..."
helmfile -f helmfile.yaml apply

echo "  Waiting for Elasticsearch..."
kubectl rollout status deployment/elasticsearch -n "$NAMESPACE" --timeout=600s > /dev/null

echo "  Waiting for the webapp..."
kubectl rollout status deployment/webapp -n "$NAMESPACE" --timeout=300s > /dev/null

echo "  Waiting for nginx..."
kubectl rollout status deployment/nginx -n "$NAMESPACE" --timeout=300s > /dev/null

echo ""
echo "=== Done ==="
echo "  URL: https://staging.notes.sklein.internal"
echo "  Next: run sync-static, then dump-prod-es and restore-es if needed."
