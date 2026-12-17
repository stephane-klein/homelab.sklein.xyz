#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="hindsight"

echo "=== Loading secrets ==="
: "${HINDSIGHT_LLM_API_KEY:?HINDSIGHT_LLM_API_KEY is missing (run through fnox exec)}"
: "${HINDSIGHT_MCP_TOKEN:?HINDSIGHT_MCP_TOKEN is missing (run through fnox exec)}"
: "${HINDSIGHT_API_RERANKER_OPENROUTER_API_KEY:?HINDSIGHT_API_RERANKER_OPENROUTER_API_KEY is missing (run through fnox exec)}"
: "${HINDSIGHT_API_EMBEDDINGS_OPENAI_API_KEY:?HINDSIGHT_API_EMBEDDINGS_OPENAI_API_KEY is missing (run through fnox exec)}"

echo "=== Extracting CNPG app password ==="
POSTGRES_PASSWORD=$(kubectl get secret hindsight-cnpg-cluster-app \
  -n "$NAMESPACE" -o jsonpath='{.data.password}' | base64 -d)

echo "=== Ensuring namespace ==="
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "=== Creating hindsight-config secret ==="
kubectl create secret generic hindsight-config \
  -n "$NAMESPACE" \
  --from-literal=postgres-password="${POSTGRES_PASSWORD}" \
  --from-literal=HINDSIGHT_API_LLM_API_KEY="${HINDSIGHT_LLM_API_KEY}" \
  --from-literal=HINDSIGHT_API_MCP_AUTH_TOKEN="${HINDSIGHT_MCP_TOKEN}" \
  --from-literal=HINDSIGHT_API_EMBEDDINGS_OPENAI_API_KEY="${HINDSIGHT_API_EMBEDDINGS_OPENAI_API_KEY}" \
  --from-literal=HINDSIGHT_API_RERANKER_OPENROUTER_API_KEY="${HINDSIGHT_API_RERANKER_OPENROUTER_API_KEY}" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "=== Deploying Hindsight ==="
helmfile -f helmfile/helmfile.yaml.gotmpl apply --selector name=hindsight

echo "  Waiting for API to be ready (allows up to 10 minutes for migrations)..."
kubectl rollout status deployment hindsight-api \
  -n "$NAMESPACE" --timeout=900s > /dev/null

echo "  Waiting for Control Plane to be ready..."
kubectl rollout status deployment hindsight-control-plane \
  -n "$NAMESPACE" --timeout=180s > /dev/null

echo "=== Creating S3 backup credentials ==="
: "${CNPG_BACKUPS_ACCESS_KEY:?CNPG_BACKUPS_ACCESS_KEY is missing (run through fnox exec)}"
: "${CNPG_BACKUPS_SECRET_KEY:?CNPG_BACKUPS_SECRET_KEY is missing (run through fnox exec)}"

kubectl create secret generic hindsight-backup-credentials \
  -n "$NAMESPACE" \
  --from-literal=accessKey="${CNPG_BACKUPS_ACCESS_KEY}" \
  --from-literal=secretKey="${CNPG_BACKUPS_SECRET_KEY}" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "=== Deploying logical backup CronJob ==="
kubectl apply -f config/hindsight/cronjob-backup.yaml

echo "=== Deploying API certificate for MCP ==="
kubectl apply -f config/hindsight/mcp-certificate.yaml

echo "=== Deploying API IngressRoute for MCP ==="
kubectl apply -f config/hindsight/mcp-ingress.yaml

echo ""
echo "=== Done ==="
echo "  UI: https://hindsight.sklein.internal"
echo "  API: https://api.hindsight.sklein.internal"
echo "  Backup: nightly at 3am Paris (retention 7 days)"
