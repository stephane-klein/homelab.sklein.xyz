#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Create the Actual Budget OIDC client secret and the restic backup password in
# Gopass via fnox when they are missing. Run this once before the first deploy.
# It never prints secret values.

OIDC_KEY_NAME="homelab/actual/oidc-client-secret"
RESTIC_KEY_NAME="homelab/actual-budget/restic/password"

echo "=== Creating Actual Budget credentials ==="

if fnox get ACTUAL_OIDC_CLIENT_SECRET >/dev/null 2>&1; then
  echo "  $OIDC_KEY_NAME already present: OK"
else
  openssl rand -hex 32 | fnox set ACTUAL_OIDC_CLIENT_SECRET \
    --provider gopass --key-name "$OIDC_KEY_NAME" >/dev/null
  echo "  created $OIDC_KEY_NAME"
  echo ""
  echo "  Update the actual-budget client_secret digest in apps/authelia/values.yaml."
  echo "  Read the secret with: gopass show -o $OIDC_KEY_NAME"
  echo "  Then hash it with:"
  echo "    podman run --rm docker.io/authelia/authelia:4.38 \\"
  echo "      authelia crypto hash generate pbkdf2 --password \"<secret>\""
  echo ""
fi

if fnox get ACTUAL_BUDGET_RESTIC_PASSWORD >/dev/null 2>&1; then
  echo "  $RESTIC_KEY_NAME already present: OK"
else
  openssl rand -hex 32 | fnox set ACTUAL_BUDGET_RESTIC_PASSWORD \
    --provider gopass --key-name "$RESTIC_KEY_NAME" >/dev/null
  echo "  created $RESTIC_KEY_NAME"
fi

fnox daemon clear 2>/dev/null || true

echo ""
echo "=== Done ==="
echo "  OIDC secret:    $OIDC_KEY_NAME"
echo "  Restic password: $RESTIC_KEY_NAME"
echo "  Keep the restic password: without it, backups cannot be restored."
