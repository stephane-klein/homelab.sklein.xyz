#!/usr/bin/env bash
set -euo pipefail

TIMESTAMP=$(date +%s)
JOB_NAME="actual-budget-backup-manual-${TIMESTAMP}"

echo "=== Triggering immediate Actual Budget backup (PVC snapshot -> Scaleway S3) ==="
kubectl create job --from=cronjob/actual-budget-backup \
  -n actual-budget "${JOB_NAME}"

echo ""
echo "  Job created: ${JOB_NAME}"
echo "  Watch: kubectl get jobs -n actual-budget -w | grep actual-budget-backup"
echo "  Logs:  kubectl logs job/${JOB_NAME} -n actual-budget -c restic"
echo "  Snapshot logs: kubectl logs job/${JOB_NAME} -n actual-budget -c snapshot-sqlite"
