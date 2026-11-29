#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="sveltekit-ssr-skeleton-myapp-test"
SECRET_NAME="sveltekit-ssr-skeleton-myapp-secrets"

: "${SVELTEKIT_AUTHELIA_CLIENT_SECRET:?SVELTEKIT_AUTHELIA_CLIENT_SECRET is missing (run through fnox exec)}"
: "${SVELTEKIT_ADMIN_TOKEN:?SVELTEKIT_ADMIN_TOKEN is missing (run through fnox exec)}"
: "${SVELTEKIT_SMTP_PASSWORD:?SVELTEKIT_SMTP_PASSWORD is missing (run through fnox exec)}"

echo "=== Deploying sveltekit-ssr-skeleton ==="

echo "  Ensuring namespace $NAMESPACE"
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Creating Secret $SECRET_NAME"
kubectl create secret generic "$SECRET_NAME" \
  -n "$NAMESPACE" \
  --from-literal=AUTHELIA_CLIENT_SECRET="$SVELTEKIT_AUTHELIA_CLIENT_SECRET" \
  --from-literal=MY_APP_ADMIN_TOKEN="$SVELTEKIT_ADMIN_TOKEN" \
  --from-literal=SMTP_PASS="$SVELTEKIT_SMTP_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Applying helmfile"
helmfile -f helmfile.yaml apply

echo "=== Done ==="
