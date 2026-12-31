#!/usr/bin/env bash
set -euo pipefail

TIMESTAMP=$(date +%s)
JOB_NAME="the-artifact-content-backup-manual-${TIMESTAMP}"

echo "=== Triggering manual The Artifact content backup (RustFS -> Scaleway, rclone crypt) ==="
kubectl create job --from=cronjob/the-artifact-content-backup \
  -n the-artifact "${JOB_NAME}"

echo ""
echo "  Job created: ${JOB_NAME}"
echo "  Watch: kubectl get jobs -n the-artifact -w | grep the-artifact-content-backup"
echo "  Logs:  kubectl logs job/${JOB_NAME} -n the-artifact -c rclone"
