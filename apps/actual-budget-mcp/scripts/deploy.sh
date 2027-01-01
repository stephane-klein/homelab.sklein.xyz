#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="actual-budget-mcp"

echo "=== Deploying Actual Budget MCP ==="

: "${ACTUAL_MCP_API_KEY:?ACTUAL_MCP_API_KEY is missing (run through fnox exec)}"
: "${ACTUAL_MCP_READ_TOKEN:?ACTUAL_MCP_READ_TOKEN is missing (run through fnox exec)}"
: "${ACTUAL_MCP_WRITE_TOKEN:?ACTUAL_MCP_WRITE_TOKEN is missing (run through fnox exec)}"

if [ "${#ACTUAL_MCP_READ_TOKEN}" -lt 32 ] || [ "${#ACTUAL_MCP_WRITE_TOKEN}" -lt 32 ]; then
  echo "ERROR: MCP Bearer tokens must be at least 32 characters." >&2
  exit 1
fi
if [ "$ACTUAL_MCP_READ_TOKEN" = "$ACTUAL_MCP_WRITE_TOKEN" ]; then
  echo "ERROR: the read and write MCP Bearer tokens must be different." >&2
  exit 1
fi

echo "  Checking for Keel image drift..."
"$(git rev-parse --show-toplevel)/scripts/check-keel-image-drift.py" --helmfile helmfile.yaml

echo "  Ensuring namespace and secrets..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null
kubectl create secret generic actual-budget-mcp-secrets \
  -n "$NAMESPACE" \
  --from-literal=api-key="$ACTUAL_MCP_API_KEY" \
  --from-literal=read-token="$ACTUAL_MCP_READ_TOKEN" \
  --from-literal=write-token="$ACTUAL_MCP_WRITE_TOKEN" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

deployment_existed=0
if kubectl get deployment actual-budget-mcp -n "$NAMESPACE" >/dev/null 2>&1; then
  deployment_existed=1
fi

echo "  Applying Helmfile..."
helmfile -f helmfile.yaml apply

if [ "$deployment_existed" -eq 1 ]; then
  # The secret is not part of the Helm release. Restart the pod so the server
  # reads the current tokens and API key.
  echo "  Restarting the MCP server to load the current secret..."
  kubectl rollout restart deployment/actual-budget-mcp -n "$NAMESPACE" > /dev/null
fi

echo "  Waiting for the MCP server to be ready..."
kubectl rollout status deployment/actual-budget-mcp -n "$NAMESPACE" --timeout=300s

echo ""
echo "=== Done ==="
echo "  Read endpoint:  https://actual-budget-mcp.sklein.internal/mcp"
echo "  Write endpoint: https://actual-budget-mcp.sklein.internal/mcp-write"
echo "  Read token:     gopass show -o homelab/actual-budget-mcp/read-token"
echo "  Write token:    gopass show -o homelab/actual-budget-mcp/write-token"
