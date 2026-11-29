#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="memex"

: "${MCP_READER_POSTGRES_PASSWORD:?MCP_READER_POSTGRES_PASSWORD is missing (run through fnox exec)}"
: "${CNPG_BACKUPS_ACCESS_KEY:?CNPG_BACKUPS_ACCESS_KEY is missing (run through fnox exec)}"
: "${CNPG_BACKUPS_SECRET_KEY:?CNPG_BACKUPS_SECRET_KEY is missing (run through fnox exec)}"

echo "=== Ensuring namespace ==="
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "=== Creating toggl_mcp_reader password secret ==="
kubectl create secret generic toggl-mcp-reader \
  -n "$NAMESPACE" \
  --from-literal=username=toggl_mcp_reader \
  --from-literal=password="$MCP_READER_POSTGRES_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "=== Deploying CNPG cluster: memex ==="
helmfile -f helmfile.yaml apply

echo "=== Creating S3 backup credentials secret ==="
kubectl create secret generic memex-cluster-backup-s3-creds \
  -n "$NAMESPACE" \
  --from-literal=ACCESS_KEY_ID="$CNPG_BACKUPS_ACCESS_KEY" \
  --from-literal=ACCESS_SECRET_KEY="$CNPG_BACKUPS_SECRET_KEY" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "=== Done ==="
echo "  Password: kubectl get secret memex-cluster-memex -n memex -o jsonpath='{.data.password}' | base64 -d"
echo "  Connect:  kubectl cnpg psql memex-cluster -n memex"