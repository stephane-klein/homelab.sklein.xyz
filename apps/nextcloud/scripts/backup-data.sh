#!/usr/bin/env bash
set -euo pipefail

TIMESTAMP=$(date +%s)
JOB_NAME="nextcloud-data-backup-manual-${TIMESTAMP}"

echo "=== Triggering manual Nextcloud data backup (PVCs -> Scaleway with restic) ==="
kubectl create job --from=cronjob/nextcloud-data-backup \
  -n nextcloud "${JOB_NAME}"

echo ""
echo "  Job created: ${JOB_NAME}"
echo "  Watch: kubectl get jobs -n nextcloud -w | grep nextcloud-data"
echo "  Logs:  kubectl logs job/${JOB_NAME} -n nextcloud -c restic"
