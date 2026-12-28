#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="actual-budget"
ROOT="$(cd ../.. && pwd)"
CA_CERT="${ROOT}/certs/ca/ca.crt"

echo "=== Deploying Actual Budget (SQLite, no backup) ==="

: "${ACTUAL_OIDC_CLIENT_SECRET:?ACTUAL_OIDC_CLIENT_SECRET is missing (run through fnox exec)}"

if [ ! -f "$CA_CERT" ]; then
  echo "ERROR: $CA_CERT not found. Run scripts/setup-ca.sh first." >&2
  exit 1
fi

echo "  Ensuring namespace, OIDC secret and CA ConfigMap..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null
kubectl create secret generic actual-budget-secrets \
  -n "$NAMESPACE" \
  --from-literal=openid-client-secret="$ACTUAL_OIDC_CLIENT_SECRET" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null
kubectl create configmap actual-budget-ca \
  -n "$NAMESPACE" \
  --from-file=ca.crt="$CA_CERT" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

deployment_existed=0
if kubectl get deployment actual-budget -n "$NAMESPACE" >/dev/null 2>&1; then
  deployment_existed=1
fi

echo "  Applying Helmfile..."
helmfile -f helmfile.yaml apply

if [ "$deployment_existed" -eq 1 ]; then
  # The secret and ConfigMap are not part of the Helm release. Restart the pod
  # so Actual reads their current values.
  echo "  Restarting Actual to load the current secret and CA..."
  kubectl rollout restart deployment/actual-budget -n "$NAMESPACE" > /dev/null
fi

echo "  Waiting for Actual to be ready..."
kubectl rollout status deployment/actual-budget -n "$NAMESPACE" --timeout=300s

echo ""
echo "=== Done ==="
echo "  UI: https://actual.sklein.internal"
echo "  Auth: OpenID Connect through https://auth.sklein.internal (two factors)"
echo "  Storage: SQLite on the actual-budget-data PVC, no backup"
echo "  Android: connect Netbird, install the homelab-ca certificate, then use the PWA"
