#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="kaneo"

: "${KANEO_AUTH_SECRET:?KANEO_AUTH_SECRET is missing (run through fnox exec)}"
: "${KANEO_DB_PASSWORD:?KANEO_DB_PASSWORD is missing (run through fnox exec)}"
: "${KANEO_SMTP_PASSWORD:?KANEO_SMTP_PASSWORD is missing (run through fnox exec)}"

if [ "${#KANEO_AUTH_SECRET}" -lt 32 ]; then
  echo "ERROR: KANEO_AUTH_SECRET must be at least 32 characters." >&2
  exit 1
fi

echo "=== Deploying Kaneo (CNPG database, no backup) ==="

echo "  Ensuring namespace and secrets..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null

# CNPG initdb secret for the `kaneo` owner role (keys: username, password).
kubectl create secret generic kaneo-db-creds \
  -n "$NAMESPACE" \
  --from-literal=username="kaneo" \
  --from-literal=password="$KANEO_DB_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

# Kaneo application secret read by the chart:
#   auth-secret    -> AUTH_SECRET (kaneo.env.existingSecret)
#   postgres_uri   -> DATABASE_URL (kaneo.env.database.external.existingSecret)
#   smtp-password  -> SMTP_PASSWORD (kaneo.extraEnv)
# KANEO_DB_PASSWORD is generated as hex, so it needs no URL encoding.
kubectl create secret generic kaneo-secrets \
  -n "$NAMESPACE" \
  --from-literal=auth-secret="$KANEO_AUTH_SECRET" \
  --from-literal=postgres_uri="postgresql://kaneo:${KANEO_DB_PASSWORD}@kaneo-cluster-rw:5432/kaneo" \
  --from-literal=smtp-password="$KANEO_SMTP_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

deployment_existed=0
if kubectl get deployment kaneo -n "$NAMESPACE" >/dev/null 2>&1; then
  deployment_existed=1
fi

echo "  Applying Helmfile (CNPG cluster, then Kaneo)..."
helmfile -f helmfile.yaml apply

if [ "$deployment_existed" -eq 1 ]; then
  # The secrets are not part of the Helm release. Restart the pod so Kaneo
  # reads their current values.
  echo "  Restarting Kaneo to load the current secrets..."
  kubectl rollout restart deployment/kaneo -n "$NAMESPACE" > /dev/null
fi

echo "  Waiting for the CNPG cluster to be ready..."
kubectl wait --for=condition=Ready "clusters.postgresql.cnpg.io/kaneo-cluster" -n "$NAMESPACE" --timeout=300s > /dev/null

echo "  Waiting for Kaneo to be ready..."
kubectl rollout status deployment/kaneo -n "$NAMESPACE" --timeout=600s

echo ""
echo "=== Done ==="
echo "  UI:       https://kaneo.sklein.internal"
echo "  MCP:      https://kaneo.sklein.internal/api/mcp"
echo "  Database: kubectl cnpg status kaneo-cluster -n kaneo"
echo "  Note:     no backup configured (evaluation deployment)"
echo "  First run: create the admin account in the browser, then set"
echo "             kaneo.env.disableRegistration to true and deploy again."
