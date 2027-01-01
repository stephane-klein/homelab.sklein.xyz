#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="nextcloud-mcp"

echo "=== Deploying Nextcloud MCP Server ==="

echo "  Checking for Keel image drift..."
"$(git rev-parse --show-toplevel)/scripts/check-keel-image-drift.py" --helmfile helmfile.yaml

echo "  Ensuring namespace..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Applying Helmfile..."
helmfile -f helmfile.yaml apply

echo "  Waiting for the MCP server to be ready..."
kubectl rollout status deployment/nextcloud-mcp -n "$NAMESPACE" --timeout=300s

echo ""
echo "=== Done ==="
echo "  MCP endpoint: https://nextcloud-mcp.sklein.internal/mcp"
echo "  Auth: multi-user BasicAuth (Nextcloud username and app password)"
