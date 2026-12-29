#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

echo "=== Destroying Actual Budget MCP (destructive) ==="
echo "  The actual-budget-mcp-data cache PVC is deleted with the release."
echo "  Actual Budget keeps the real budget data."

helmfile -f helmfile.yaml destroy

kubectl delete secret actual-budget-mcp-secrets -n actual-budget-mcp --ignore-not-found=true >/dev/null 2>&1 || true

echo "=== Done ==="
