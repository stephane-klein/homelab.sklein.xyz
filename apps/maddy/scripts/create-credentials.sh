#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Create the Maddy mailbox passwords in Gopass via fnox when they are missing.
# Run this once before the first deploy. It is idempotent and never prints
# the password values.

echo "=== Creating Maddy mailbox credentials ==="

VARIABLES=(
  "MADDY_SIMONE_PASSWORD"
  "MADDY_WILSON_PASSWORD"
  "MADDY_OSCAR_PASSWORD"
)
GOPASS_KEYS=(
  "homelab/mail/simone-password"
  "homelab/mail/wilson-password"
  "homelab/mail/oscar-password"
)

for i in "${!VARIABLES[@]}"; do
  variable="${VARIABLES[$i]}"
  key_name="${GOPASS_KEYS[$i]}"
  if fnox get "$variable" >/dev/null 2>&1; then
    echo "  $key_name already present: OK"
  else
    openssl rand -hex 24 | fnox set "$variable" \
      --provider gopass --key-name "$key_name" >/dev/null
    echo "  created $key_name"
  fi
done

fnox daemon clear 2>/dev/null || true

echo ""
echo "=== Done ==="
echo "  Read a mailbox password with: gopass show -o homelab/mail/<mailbox>-password"
echo "  Next: mise run //apps/maddy:deploy"
