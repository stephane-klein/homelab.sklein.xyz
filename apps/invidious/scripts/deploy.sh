#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="invidious"

echo "=== Deploying Invidious ==="

: "${INVIDIOUS_HMAC_KEY:?INVIDIOUS_HMAC_KEY is missing (run through fnox exec)}"
: "${INVIDIOUS_COMPANION_KEY:?INVIDIOUS_COMPANION_KEY is missing (run through fnox exec)}"
: "${INVIDIOUS_USER_PASSWORD:?INVIDIOUS_USER_PASSWORD is missing (run through fnox exec)}"

if [ "${#INVIDIOUS_COMPANION_KEY}" -ne 16 ]; then
  echo "ERROR: INVIDIOUS_COMPANION_KEY must be exactly 16 characters (got ${#INVIDIOUS_COMPANION_KEY})." >&2
  exit 1
fi

echo "  Ensuring namespace and secret..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null
kubectl create secret generic invidious-secrets \
  -n "$NAMESPACE" \
  --from-literal=hmac-key="$INVIDIOUS_HMAC_KEY" \
  --from-literal=companion-key="$INVIDIOUS_COMPANION_KEY" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Applying Helmfile (CNPG cluster, Invidious, Invidious Companion)..."
helmfile -f helmfile.yaml apply

echo "  Waiting for the CNPG cluster..."
kubectl wait --for=condition=Ready cluster/invidious-cluster -n "$NAMESPACE" --timeout=300s > /dev/null

echo "  Waiting for Invidious..."
kubectl rollout status deployment/invidious -n "$NAMESPACE" --timeout=600s

echo "  Applying the restart CronJob..."
kubectl apply -f restart-cronjob.yaml > /dev/null

echo "  Creating the account if missing..."
./scripts/user.sh create

echo ""
echo "=== Done ==="
echo "  UI:      https://invidious.sklein.internal"
echo "  Account: ${INVIDIOUS_USER_EMAIL:-see mise.toml [env]} (password: homelab/invidious/user-password)"
