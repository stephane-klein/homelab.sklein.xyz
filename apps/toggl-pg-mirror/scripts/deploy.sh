#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="toggl-pg-mirror"

: "${TOGGL_API_TOKEN:?TOGGL_API_TOKEN is missing (run through fnox exec)}"
: "${TOGGL_ADMIN_TOKEN:?TOGGL_ADMIN_TOKEN is missing (run through fnox exec)}"
: "${TOGGL_SMTP_PASSWORD:?TOGGL_SMTP_PASSWORD is missing (run through fnox exec)}"
: "${MCP_READER_POSTGRES_PASSWORD:?MCP_READER_POSTGRES_PASSWORD is missing (run through fnox exec)}"
: "${TOGGL_USERS_JSON:?TOGGL_USERS_JSON is missing (run through fnox exec)}"

echo "=== Waiting for external-secrets operator ==="
kubectl wait --for=condition=Available deployment \
  -n external-secrets external-secrets --timeout=120s > /dev/null

echo "=== Ensuring ClusterSecretStore kubernetes-cnpg-memex ==="
kubectl apply -f ../../config/external-secrets/clustersecretstore-cnpg-memex.yaml

echo "=== Ensuring namespace and toggl-pg-mirror secret ==="
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic toggl-pg-mirror \
  -n "$NAMESPACE" \
  --from-literal=toggl-token="$TOGGL_API_TOKEN" \
  --from-literal=admin-token="$TOGGL_ADMIN_TOKEN" \
  --from-literal=smtp-password="$TOGGL_SMTP_PASSWORD" \
  --from-literal=mcp-reader-postgres-password="$MCP_READER_POSTGRES_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "=== Deploying toggl-pg-mirror ==="
helmfile -f helmfile.yaml apply

echo "=== Sync users ==="

curl -fsS -X PUT -H "Authorization: Bearer $TOGGL_ADMIN_TOKEN" \
    -H "Content-Type: application/json" \
    --data-binary "$TOGGL_USERS_JSON" \
    https://memex.ipv6.ingress.homelab.public.stephane-klein.info/api/v1/admin/users/sync | jq

echo "=== Done ==="
