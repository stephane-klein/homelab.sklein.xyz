#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="meerkat"

echo "=== Destroying Meerkat CRM (destructive) ==="
echo "  The meerkat-data PVC is deleted with the release."
echo "  All contacts, notes, reminders and photos are lost."
echo "  The Scaleway bucket homelab-meerkat-backups and its snapshots are kept."

echo "  Removing the backup CronJob..."
kubectl delete -f backup/cronjob-backup.yaml --ignore-not-found=true >/dev/null 2>&1 || true

helmfile -f helmfile.yaml destroy

kubectl delete secret meerkat-secrets -n "$NAMESPACE" --ignore-not-found=true >/dev/null 2>&1 || true
kubectl delete secret meerkat-restic -n "$NAMESPACE" --ignore-not-found=true >/dev/null 2>&1 || true
kubectl delete secret meerkat-backup-s3-creds -n "$NAMESPACE" --ignore-not-found=true >/dev/null 2>&1 || true

echo "=== Done ==="
