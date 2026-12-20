#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="nextcloud"

echo "=== Destroying the data-backup CronJob ==="
kubectl delete cronjob nextcloud-data-backup -n "$NAMESPACE" --ignore-not-found=true > /dev/null

echo "=== Destroying the Nextcloud releases ==="
# Destructive: this deletes the CNPG cluster and the Nextcloud release.
# The chart PVCs carry helm.sh/resource-policy: keep and survive; remove them
# manually if the data must go.
helmfile -f helmfile.yaml destroy

echo "=== Deleting Kubernetes secrets created from Gopass ==="
kubectl delete secret \
  nextcloud-credentials \
  nextcloud-redis \
  nextcloud-restic \
  nextcloud-cluster-backup-s3-creds \
  -n "$NAMESPACE" --ignore-not-found=true > /dev/null

echo "=== Done ==="
