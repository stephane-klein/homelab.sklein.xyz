#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR/.."

echo "=== Destroying production Notes on k3s (destructive) ==="
echo "  The k3s Elasticsearch data and static files will be lost."
echo "  The old instance on triton and the DNS record are not changed."

helmfile -f helmfile.yaml destroy

echo "=== Done ==="
