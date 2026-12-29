#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="actual-budget"

echo "=== Destroying Actual Budget (destructive) ==="
echo "  The actual-budget-data PVC is deleted with the release."
echo "  All budgets stored on the SQLite volume are lost."
echo "  The Scaleway bucket homelab-actual-budget-backups and its snapshots are kept."

echo "  Removing the backup CronJob and backup ConfigMap..."
kubectl delete -f backup/cronjob-backup.yaml --ignore-not-found=true >/dev/null 2>&1 || true
kubectl delete configmap actual-budget-backup-snapshot -n "$NAMESPACE" --ignore-not-found=true >/dev/null 2>&1 || true

helmfile -f helmfile.yaml destroy

kubectl delete secret actual-budget-secrets -n "$NAMESPACE" --ignore-not-found=true >/dev/null 2>&1 || true
kubectl delete secret actual-budget-restic -n "$NAMESPACE" --ignore-not-found=true >/dev/null 2>&1 || true
kubectl delete secret actual-budget-backup-s3-creds -n "$NAMESPACE" --ignore-not-found=true >/dev/null 2>&1 || true
kubectl delete configmap actual-budget-ca -n "$NAMESPACE" --ignore-not-found=true >/dev/null 2>&1 || true

echo "=== Done ==="
