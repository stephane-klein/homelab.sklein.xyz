#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Create and register the Forgejo Actions runner credentials. Run this once,
# after Forgejo is deployed, before `provision`. It is idempotent.

INSTANCE="forgejo-runner1"
NAMESPACE="forgejo"
SECRET_PATH="homelab/forgejo/actions/runner-secret"
UUID_PATH="homelab/forgejo/actions/runner-uuid"

echo "=== Registering the Forgejo runner ==="

NEED_UUID=false

if ! SECRET="$(fnox get FORGEJO_RUNNER_SECRET 2>/dev/null)"; then
  echo "  Generating runner secret..."
  SECRET="$(openssl rand -hex 20)"
  NEED_UUID=true
  printf '%s' "$SECRET" | fnox set FORGEJO_RUNNER_SECRET --provider gopass --key-name "$SECRET_PATH"
else
  echo "  Runner secret already present: OK"
fi

if [ "$NEED_UUID" = true ] || ! UUID="$(fnox get FORGEJO_RUNNER_UUID 2>/dev/null)"; then
  echo "  Registering runner offline with Forgejo..."
  UUID="$(kubectl exec -n "$NAMESPACE" deploy/forgejo -- \
    forgejo forgejo-cli actions register \
    --name "$INSTANCE" \
    --secret "$SECRET" 2>/dev/null | tail -1)"
  if [ -z "$UUID" ]; then
    echo "ERROR: forgejo-cli actions register returned no UUID" >&2
    exit 1
  fi
  printf '%s' "$UUID" | fnox set FORGEJO_RUNNER_UUID --provider gopass --key-name "$UUID_PATH"
else
  echo "  Runner UUID already present: OK"
fi

fnox daemon clear 2>/dev/null || true

echo ""
echo "=== Done ==="
echo "  Next: mise run //apps/forgejo/runner:provision"
