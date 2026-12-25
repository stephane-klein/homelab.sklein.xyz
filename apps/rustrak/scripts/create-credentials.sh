#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Create the Rustrak secrets in Gopass via fnox when they are missing.
# Run this once before the first deploy. It is idempotent and never prints
# secret values.

: "${RUSTRAK_ADMIN_EMAIL:?RUSTRAK_ADMIN_EMAIL is missing (set in mise.toml [env])}"

SESSION_KEY_NAME="homelab/rustrak/session-secret-key"
SUPERUSER_KEY_NAME="homelab/rustrak/create-superuser"

echo "=== Creating Rustrak credentials ==="

if fnox get RUSTRAK_SESSION_SECRET_KEY >/dev/null 2>&1; then
  echo "  $SESSION_KEY_NAME already present: OK"
else
  openssl rand -hex 32 | fnox set RUSTRAK_SESSION_SECRET_KEY \
    --provider gopass --key-name "$SESSION_KEY_NAME" >/dev/null
  echo "  created $SESSION_KEY_NAME"
fi

if fnox get RUSTRAK_CREATE_SUPERUSER >/dev/null 2>&1; then
  echo "  $SUPERUSER_KEY_NAME already present: OK"
else
  password="$(openssl rand -hex 24)"
  printf '%s:%s' "$RUSTRAK_ADMIN_EMAIL" "$password" | fnox set RUSTRAK_CREATE_SUPERUSER \
    --provider gopass --key-name "$SUPERUSER_KEY_NAME" >/dev/null
  unset password
  echo "  created $SUPERUSER_KEY_NAME"
fi

for spec in \
  "RUSTRAK_DEPLOY_TOKEN:homelab/rustrak/deploy-token" \
  "RUSTRAK_MCP_TOKEN:homelab/rustrak/mcp-token"; do
  variable="${spec%%:*}"
  key_name="${spec#*:}"
  if fnox get "$variable" >/dev/null 2>&1; then
    echo "  $key_name already present: OK"
  else
    openssl rand -hex 20 | fnox set "$variable" \
      --provider gopass --key-name "$key_name" >/dev/null
    echo "  created $key_name"
  fi
done

fnox daemon clear 2>/dev/null || true

echo ""
echo "=== Done ==="
echo "  Read the admin password with: gopass show $SUPERUSER_KEY_NAME"
echo "  Read the MCP token with: gopass show -o homelab/rustrak/mcp-token"
echo "  Next: mise run //apps/rustrak:deploy"
