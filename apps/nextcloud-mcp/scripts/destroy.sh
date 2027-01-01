#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

echo "=== Destroying Nextcloud MCP Server (destructive) ==="
echo "  The server is stateless. No user data is stored here."

helmfile -f helmfile.yaml destroy

echo "=== Done ==="
