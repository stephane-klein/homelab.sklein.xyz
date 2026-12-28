#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR/.."

NAMESPACE="notes-prod"

echo "=== Deploying production Notes on k3s ==="

echo "  Ensuring namespace..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Applying Helmfile..."
helmfile -f helmfile.yaml apply

echo "  Waiting for Elasticsearch..."
kubectl rollout status deployment/elasticsearch -n "$NAMESPACE" --timeout=600s > /dev/null

echo "  Setting the notes index to zero replicas (single-node cluster)..."
if kubectl -n "$NAMESPACE" exec -c elasticsearch deploy/elasticsearch -- \
  curl -fsS -o /dev/null "http://127.0.0.1:9200/notes" 2>/dev/null; then
  kubectl -n "$NAMESPACE" exec -c elasticsearch deploy/elasticsearch -- \
    curl -fsS -o /dev/null -X PUT "http://127.0.0.1:9200/notes/_settings" \
    -H "Content-Type: application/json" \
    -d '{"index":{"number_of_replicas":0}}'
  echo "  notes index replicas set to 0"
else
  echo "  notes index does not exist yet; skip number_of_replicas=0"
fi

echo "  Waiting for the webapp..."
kubectl rollout status deployment/webapp -n "$NAMESPACE" --timeout=300s > /dev/null

echo "  Waiting for nginx..."
kubectl rollout status deployment/nginx -n "$NAMESPACE" --timeout=300s > /dev/null

echo ""
echo "=== Done ==="
echo "  URL: https://notes.sklein.xyz"
echo "  DNS is not changed by this script. See runbook/initial-migration/README.md."
