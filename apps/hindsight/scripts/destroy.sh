#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="hindsight"

echo "=== Deleting unmanaged Hindsight resources ==="
kubectl delete -f backup/cronjob-backup.yaml --ignore-not-found=true > /dev/null
kubectl delete -f mcp/certificate.yaml --ignore-not-found=true > /dev/null
kubectl delete -f mcp/ingress-route.yaml --ignore-not-found=true > /dev/null

echo "=== Deleting Kubernetes secrets created from Gopass ==="
kubectl delete secret \
  hindsight-config \
  hindsight-backup-credentials \
  -n "$NAMESPACE" --ignore-not-found=true > /dev/null

echo "=== Destroying the Hindsight releases (app + CNPG cluster) ==="
# Destructive: this deletes the Hindsight application and its CNPG cluster.
helmfile -f helmfile.yaml destroy

echo "=== Done ==="
echo "  The Hindsight CNPG cluster and its database were destroyed."
echo "  CNPG PVCs may survive depending on the chart reclaim policy."
echo "  Remove them manually if the data must go."
