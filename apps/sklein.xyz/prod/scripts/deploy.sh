#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR/.."

NAMESPACE="sklein-xyz"

: "${GOATCOUNTER_PASSWORD:?GOATCOUNTER_PASSWORD is missing (run through fnox exec)}"
: "${CNPG_BACKUPS_ACCESS_KEY:?CNPG_BACKUPS_ACCESS_KEY is missing (run through fnox exec)}"
: "${CNPG_BACKUPS_SECRET_KEY:?CNPG_BACKUPS_SECRET_KEY is missing (run through fnox exec)}"

echo "=== Deploying production sklein.xyz ==="

echo "  Ensuring namespace and secrets..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null

kubectl create secret generic sklein-xyz-goatcounter \
  -n "$NAMESPACE" \
  --from-literal=password="$GOATCOUNTER_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

kubectl create secret generic sklein-xyz-cluster-backup-s3-creds \
  -n "$NAMESPACE" \
  --from-literal=ACCESS_KEY_ID="$CNPG_BACKUPS_ACCESS_KEY" \
  --from-literal=ACCESS_SECRET_KEY="$CNPG_BACKUPS_SECRET_KEY" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Applying Helmfile (CNPG cluster and sklein.xyz services)..."
helmfile -f helmfile.yaml apply

echo "  Waiting for the CNPG cluster..."
kubectl wait --for=condition=Ready cluster/sklein-xyz-cluster -n "$NAMESPACE" --timeout=300s > /dev/null

for deployment in sklein-xyz-webapp sklein-xyz-nginx sklein-xyz-goatcounter sklein-xyz-archives sklein-xyz-data; do
  echo "  Waiting for deployment/${deployment}..."
  kubectl rollout status "deployment/${deployment}" -n "$NAMESPACE" --timeout=300s > /dev/null
done

echo ""
echo "=== Done ==="
echo "  Main site: https://sklein.xyz"
echo "  Stats:     https://stats.sklein.xyz"
echo "  Archives:  https://archives.sklein.xyz"
echo "  Data:      https://data.sklein.xyz"
echo "  DNS is not changed by this script. See runbook/initial-migration/README.md."
