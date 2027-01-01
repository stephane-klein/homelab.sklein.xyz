#!/usr/bin/env bash
set -euo pipefail

TIMESTAMP=$(date +%s)
JOB_NAME="meerkat-backup-manual-${TIMESTAMP}"

echo "=== Triggering immediate Meerkat backup (archive -> restic -> Scaleway S3) ==="
kubectl create job --from=cronjob/meerkat-backup \
  -n meerkat "${JOB_NAME}"

echo ""
echo "  Job created: ${JOB_NAME}"
echo "  Waiting for the backup job to finish..."

if ! kubectl -n meerkat wait --for=condition=complete "job/${JOB_NAME}" --timeout=300s > /dev/null; then
  echo "ERROR: the backup job did not complete within 5 minutes." >&2
  kubectl -n meerkat logs "job/${JOB_NAME}" -c restic --tail=50 >&2 || true
  exit 1
fi

echo "  Job completed: ${JOB_NAME}"
echo "  Logs: kubectl logs job/${JOB_NAME} -n meerkat -c restic"
