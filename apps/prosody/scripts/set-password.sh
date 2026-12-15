#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="xmpp"
DOMAIN="xmpp.stephane-klein.info"

: "${XMPP_ACCOUNTS:?XMPP_ACCOUNTS is missing (run through fnox exec)}"

USER_LOCALPART="${1:?usage: set-password.sh <account>}"

if ! printf '%s' "$USER_LOCALPART" | grep -qE '^[A-Za-z0-9._-]+$'; then
  echo "Invalid account name: $USER_LOCALPART" >&2
  exit 1
fi

PASSWORD="$(printf '%s' "$XMPP_ACCOUNTS" | jq -j --arg username "$USER_LOCALPART" \
  '.[] | select(.username == $username) | .password')"
if [ -z "$PASSWORD" ]; then
  echo "Account not found in XMPP_ACCOUNTS (Gopass entry homelab/xmpp/accounts)" >&2
  exit 1
fi
JID="${USER_LOCALPART}@${DOMAIN}"

echo "Updating password for the requested account..."
printf '%s\n%s\n' "$PASSWORD" "$PASSWORD" | \
  kubectl -n "$NAMESPACE" exec -i deploy/prosody -c prosody -- prosodyctl passwd "$JID"

echo "=== Done ==="
