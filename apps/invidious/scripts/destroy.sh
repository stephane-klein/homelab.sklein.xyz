#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="invidious"

echo "=== Destroying the restart CronJob, RBAC and secret ==="
kubectl delete -f restart-cronjob.yaml --ignore-not-found=true > /dev/null
kubectl delete secret invidious-secrets -n "$NAMESPACE" --ignore-not-found=true > /dev/null

echo "=== Destroying the Invidious releases ==="
# Destructive: this deletes the CNPG cluster, its 10 Gi volume, the accounts
# and their subscriptions. The restart CronJob above is not Helm-managed.
helmfile -f helmfile.yaml destroy

echo "=== Done ==="
