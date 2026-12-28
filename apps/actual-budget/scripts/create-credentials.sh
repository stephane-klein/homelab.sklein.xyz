#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Create the Actual Budget OIDC client secret in Gopass via fnox when it is
# missing. Run this once before the first deploy. It never prints secret values.

KEY_NAME="homelab/actual/oidc-client-secret"

echo "=== Creating Actual Budget credentials ==="

if fnox get ACTUAL_OIDC_CLIENT_SECRET >/dev/null 2>&1; then
  echo "  $KEY_NAME already present: OK"
else
  openssl rand -hex 32 | fnox set ACTUAL_OIDC_CLIENT_SECRET \
    --provider gopass --key-name "$KEY_NAME" >/dev/null
  echo "  created $KEY_NAME"
  echo ""
  echo "  Update the actual-budget client_secret digest in apps/authelia/values.yaml."
  echo "  Read the secret with: gopass show -o $KEY_NAME"
  echo "  Then hash it with:"
  echo "    podman run --rm docker.io/authelia/authelia:4.38 \\"
  echo "      authelia crypto hash generate pbkdf2 --password \"<secret>\""
fi

fnox daemon clear 2>/dev/null || true

echo ""
echo "=== Done ==="
echo "  Secret stored in Gopass: $KEY_NAME"
