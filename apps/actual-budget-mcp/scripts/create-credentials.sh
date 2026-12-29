#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Create the two MCP HTTP Bearer tokens in Gopass when they are missing.
# The Actual API key is created manually in Actual and stored in Gopass at
# homelab/actual-budget-mcp/api-key. This script never prints secret values.

echo "=== Creating Actual Budget MCP credentials ==="

if fnox get ACTUAL_MCP_API_KEY >/dev/null 2>&1; then
  echo "  homelab/actual-budget-mcp/api-key already present: OK"
else
  echo "  ERROR: homelab/actual-budget-mcp/api-key is missing." >&2
  echo "  Create an API key in Actual (Settings -> General -> Security -> API keys)." >&2
  echo "  Then store it with: gopass insert -f homelab/actual-budget-mcp/api-key" >&2
  exit 1
fi

for spec in \
  "ACTUAL_MCP_READ_TOKEN:homelab/actual-budget-mcp/read-token" \
  "ACTUAL_MCP_WRITE_TOKEN:homelab/actual-budget-mcp/write-token"; do
  variable="${spec%%:*}"
  key_name="${spec#*:}"
  if fnox get "$variable" >/dev/null 2>&1; then
    echo "  $key_name already present: OK"
  else
    openssl rand -hex 32 | fnox set "$variable" \
      --provider gopass --key-name "$key_name" >/dev/null || true
    if fnox get "$variable" >/dev/null 2>&1; then
      echo "  created $key_name"
    else
      echo "  ERROR: failed to create $key_name" >&2
      exit 1
    fi
  fi
done

fnox daemon clear 2>/dev/null || true

echo ""
echo "=== Done ==="
echo "  Read token:  gopass show -o homelab/actual-budget-mcp/read-token"
echo "  Write token: gopass show -o homelab/actual-budget-mcp/write-token"
echo "  API key:     gopass show -o homelab/actual-budget-mcp/api-key"
