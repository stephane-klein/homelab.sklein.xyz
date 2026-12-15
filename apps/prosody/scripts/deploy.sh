#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="xmpp"
DOMAIN="xmpp.stephane-klein.info"

echo "=== Deploying Prosody XMPP ==="

: "${XMPP_ACCOUNTS:?XMPP_ACCOUNTS is missing (run through fnox exec; create it with mise run //apps/prosody:create-credentials)}"

if ! printf '%s' "$XMPP_ACCOUNTS" | jq -e '
  type == "array" and length > 0
  and all(.[];
    (.username | type == "string" and test("^[A-Za-z0-9._-]+$"))
    and (.password | type == "string" and length > 0)
    and (.admin | type == "boolean"))
' >/dev/null; then
  echo "XMPP_ACCOUNTS must be a JSON array of {username, password, admin}" >&2
  exit 1
fi

ADMIN_COUNT="$(printf '%s' "$XMPP_ACCOUNTS" | jq '[.[] | select(.admin == true)] | length')"
if [ "$ADMIN_COUNT" -ne 1 ]; then
  echo "XMPP_ACCOUNTS must contain exactly one account with admin=true" >&2
  exit 1
fi

ADMIN_USERNAME="$(printf '%s' "$XMPP_ACCOUNTS" | jq -r '.[] | select(.admin == true) | .username')"
ADMIN_JID="${ADMIN_USERNAME}@${DOMAIN}"

echo "  Ensuring namespace..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Updating prosody-accounts Secret..."
kubectl create secret generic prosody-accounts \
  --namespace "$NAMESPACE" \
  --from-literal=admin-jid="$ADMIN_JID" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Applying Helmfile..."
helmfile -f helmfile.yaml apply

echo "  Waiting for the TLS certificate..."
kubectl wait --for=condition=Ready certificate/prosody-tls -n "$NAMESPACE" --timeout=180s > /dev/null

echo "  Waiting for the Prosody deployment..."
kubectl rollout status deployment/prosody -n "$NAMESPACE" --timeout=180s > /dev/null

register_account() {
  local localpart="$1"
  local password="$2"
  local output

  # prosodyctl register exits 0 even when the account already exists and
  # rewrites its password with the value from Gopass. Do not claim the
  # account was created; only check that the command succeeded.
  if output="$(kubectl -n "$NAMESPACE" exec deploy/prosody -c prosody -- prosodyctl register "$localpart" "$DOMAIN" "$password" 2>&1)"; then
    echo "  account ensured"
  else
    echo "  failed to register an XMPP account:" >&2
    printf '%s\n' "$output" >&2
    return 1
  fi
}

echo "  Ensuring XMPP accounts..."
while IFS=$'\t' read -r username_b64 password_b64; do
  username="$(printf '%s' "$username_b64" | base64 -d)"
  password="$(printf '%s' "$password_b64" | base64 -d)"
  register_account "$username" "$password"
done < <(printf '%s' "$XMPP_ACCOUNTS" | jq -r '.[] | [(.username | @base64), (.password | @base64)] | @tsv')

echo ""
echo "=== Done ==="
echo "  Domain:   $DOMAIN"
echo "  Accounts: managed in Gopass (homelab/xmpp/accounts)"
echo "  Admin:    configured in the prosody-accounts Kubernetes Secret"
echo "  TLS:      direct TLS on port 443 (SRV _xmpps-client._tcp.$DOMAIN)"
echo "  Clients:  use Conversations or another client with _xmpps-client SRV support"
