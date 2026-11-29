#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

echo "=== Generating k3s token ==="
echo "  WARNING: rotating this token does not update existing nodes."
echo "  A new token only affects new server or agent installations."
echo ""

openssl rand -base64 48 | fnox set K3S_TOKEN --provider gopass --key-name homelab/k3s_token

fnox daemon clear K3S_TOKEN 2>/dev/null || true

echo "K3S_TOKEN written to Gopass (homelab/k3s_token)"
