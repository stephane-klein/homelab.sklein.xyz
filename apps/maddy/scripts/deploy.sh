#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="mail"
DOMAIN="mail.stephane-klein.info"
IMAP_HOST="mail.sklein.internal"
CONFIG_PATH="/data/maddy.conf"
LEGACY_ADDRESS="agent@mail.stephane-klein.info"

MAILBOXES=(
  "simone@mail.stephane-klein.info"
  "wilson@mail.stephane-klein.info"
  "oscar@mail.stephane-klein.info"
)
PASSWORD_VARS=(
  "MADDY_SIMONE_PASSWORD"
  "MADDY_WILSON_PASSWORD"
  "MADDY_OSCAR_PASSWORD"
)

echo "=== Deploying Maddy receive-only mail server ==="

for i in "${!MAILBOXES[@]}"; do
  variable="${PASSWORD_VARS[$i]}"
  value="${!variable:-}"
  if [ -z "$value" ]; then
    echo "ERROR: $variable is missing. Run: mise run //apps/maddy:create-credentials" >&2
    exit 1
  fi
  if [ "${#value}" -lt 24 ]; then
    echo "ERROR: $variable must be at least 24 characters." >&2
    exit 1
  fi
done

echo "  Checking for Keel image drift..."
"$(git rev-parse --show-toplevel)/scripts/check-keel-image-drift.py" --helmfile helmfile.yaml

echo "  Ensuring namespace..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Applying Helmfile..."
helmfile -f helmfile.yaml apply

echo "  Waiting for the TLS certificate..."
kubectl wait --for=condition=Ready certificate/mail-tls -n "$NAMESPACE" --timeout=180s > /dev/null

echo "  Waiting for the internal IMAP TLS certificate..."
kubectl wait --for=condition=Ready certificate/mail-internal-tls -n "$NAMESPACE" --timeout=180s > /dev/null

echo "  Waiting for the Maddy deployment..."
kubectl rollout status deployment/maddy -n "$NAMESPACE" --timeout=180s > /dev/null

run_maddy() {
  kubectl -n "$NAMESPACE" exec deploy/maddy -- maddy -config "$CONFIG_PATH" "$@"
}

echo "  Ensuring IMAP storage accounts..."
if ! imap_accounts="$(run_maddy imap-acct list 2>/dev/null)"; then
  echo "ERROR: failed to list Maddy IMAP accounts." >&2
  exit 1
fi

echo "  Ensuring mailbox credentials..."
if ! credentials="$(run_maddy creds list 2>/dev/null)"; then
  echo "ERROR: failed to list Maddy credentials." >&2
  exit 1
fi

for i in "${!MAILBOXES[@]}"; do
  address="${MAILBOXES[$i]}"
  variable="${PASSWORD_VARS[$i]}"
  password="${!variable}"

  if ! grep -Fxq -- "$address" <<< "$imap_accounts"; then
    if ! output="$(run_maddy imap-acct create "$address" 2>&1)"; then
      echo "ERROR: failed to create the IMAP account $address:" >&2
      printf '%s\n' "$output" >&2
      exit 1
    fi
    echo "  created IMAP account $address"
    imap_accounts+=$'\n'"$address"
  else
    echo "  IMAP account $address already exists: OK"
  fi

  # The password arrives on stdin so it does not appear in the pod command
  # line. Maddy prints a harmless raw-terminal warning when stdin is a pipe,
  # so only show its output on failure.
  if grep -Fxq -- "$address" <<< "$credentials"; then
    if ! output="$(printf '%s\n' "$password" | kubectl -n "$NAMESPACE" exec -i deploy/maddy -- maddy -config "$CONFIG_PATH" creds password "$address" 2>&1)"; then
      echo "ERROR: failed to update the mailbox password for $address:" >&2
      printf '%s\n' "$output" >&2
      exit 1
    fi
    echo "  updated mailbox password for $address"
  else
    if ! output="$(printf '%s\n' "$password" | kubectl -n "$NAMESPACE" exec -i deploy/maddy -- maddy -config "$CONFIG_PATH" creds create "$address" 2>&1)"; then
      echo "ERROR: failed to create the mailbox credentials for $address:" >&2
      printf '%s\n' "$output" >&2
      exit 1
    fi
    echo "  created mailbox credentials for $address"
    credentials+=$'\n'"$address"
  fi
done

# The first deployment used agent@mail.stephane-klein.info. Remove that
# account and its credentials when it is still present.
if grep -Fxq -- "$LEGACY_ADDRESS" <<< "$credentials"; then
  if ! output="$(run_maddy creds remove --yes "$LEGACY_ADDRESS" 2>&1)"; then
    echo "ERROR: failed to remove legacy credentials for $LEGACY_ADDRESS:" >&2
    printf '%s\n' "$output" >&2
    exit 1
  fi
  echo "  removed legacy credentials for $LEGACY_ADDRESS"
fi

if grep -Fxq -- "$LEGACY_ADDRESS" <<< "$imap_accounts"; then
  if ! output="$(run_maddy imap-acct remove --yes "$LEGACY_ADDRESS" 2>&1)"; then
    echo "ERROR: failed to remove legacy IMAP account $LEGACY_ADDRESS:" >&2
    printf '%s\n' "$output" >&2
    exit 1
  fi
  echo "  removed legacy IMAP account $LEGACY_ADDRESS"
fi

echo ""
echo "=== Done ==="
echo "  SMTP:     port 25 at $DOMAIN (MX $DOMAIN)"
echo "  Mailboxes:"
for address in "${MAILBOXES[@]}"; do
  echo "    $address"
done
echo "  IMAP:     $IMAP_HOST:443 through internal Traefik ingress (Netbird only)"
echo "  MCP:      local @ni-c/imap-mcp, one entry per mailbox"
echo "  Passwords: gopass show -o homelab/mail/<mailbox>-password"
echo "  Storage:  SQLite and messages on the maddy-data PVC, no backup"
