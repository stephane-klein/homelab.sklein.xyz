#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Create the Keel dashboard password in Gopass via fnox when it is missing.
# Run this once before the first deploy. It is idempotent and never prints
# secret values.

KEY_NAME="homelab/keel/basic-auth-password"

echo "=== Creating Keel credentials ==="

if fnox get KEEL_BASIC_AUTH_PASSWORD >/dev/null 2>&1; then
  echo "  $KEY_NAME already present: OK"
else
  openssl rand -hex 24 | fnox set KEEL_BASIC_AUTH_PASSWORD \
    --provider gopass --key-name "$KEY_NAME" >/dev/null
  echo "  created $KEY_NAME"
fi

fnox daemon clear 2>/dev/null || true

echo ""
echo "=== Done ==="
echo "  Read the dashboard password with: gopass show -o $KEY_NAME"
echo "  Next: mise run //apps/keel:deploy"
