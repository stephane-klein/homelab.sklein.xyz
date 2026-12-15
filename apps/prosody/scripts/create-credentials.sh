#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Create the XMPP accounts JSON in Gopass via fnox when it is missing.
# Run this once before the first deploy. It is idempotent and never prints
# usernames or password values.

ACCOUNTS_KEY="homelab/xmpp/accounts"

echo "=== Creating Prosody XMPP credentials ==="

if fnox get XMPP_ACCOUNTS >/dev/null 2>&1; then
  echo "  $ACCOUNTS_KEY already present: OK"
else
  accounts='[]'
  # Starter array: four accounts with random local parts and passwords.
  # The first account is the Prosody administrator. Edit the Gopass entry to
  # choose readable local parts, change the admin flag, or add accounts.
  for i in 1 2 3 4; do
    username="u$(openssl rand -hex 4)"
    password="$(openssl rand -hex 24)"
    if [ "$i" -eq 1 ]; then
      admin=true
    else
      admin=false
    fi
    accounts="$(jq -c --arg username "$username" --arg password "$password" \
      --argjson admin "$admin" \
      '. + [{"username": $username, "password": $password, "admin": $admin}]' \
      <<< "$accounts")"
  done
  printf '%s' "$accounts" | fnox set XMPP_ACCOUNTS --provider gopass --key-name "$ACCOUNTS_KEY" >/dev/null
  echo "  created $ACCOUNTS_KEY with starter random accounts"
  echo "  edit this Gopass entry to choose local parts, passwords and admin flag"
fi

fnox daemon clear 2>/dev/null || true

echo ""
echo "=== Done ==="
echo "  Next: mise run //apps/prosody:deploy"
