#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

BUCKET="${ACTUAL_BUDGET_BACKUPS_BUCKET:-homelab-actual-budget-backups}"
REGION="${ACTUAL_BUDGET_BACKUPS_REGION:-fr-par}"
RESTIC_REPOSITORY="s3:https://s3.${REGION}.scw.cloud/${BUCKET}/restic"
RESTIC_IMAGE="docker.io/restic/restic:0.20.0"

: "${ACTUAL_BUDGET_RESTIC_PASSWORD:?ACTUAL_BUDGET_RESTIC_PASSWORD is missing (run through fnox exec)}"
: "${CNPG_BACKUPS_ACCESS_KEY:?CNPG_BACKUPS_ACCESS_KEY is missing (run through fnox exec)}"
: "${CNPG_BACKUPS_SECRET_KEY:?CNPG_BACKUPS_SECRET_KEY is missing (run through fnox exec)}"

export RESTIC_REPOSITORY
export RESTIC_PASSWORD="$ACTUAL_BUDGET_RESTIC_PASSWORD"
export AWS_ACCESS_KEY_ID="$CNPG_BACKUPS_ACCESS_KEY"
export AWS_SECRET_ACCESS_KEY="$CNPG_BACKUPS_SECRET_KEY"
export AWS_DEFAULT_REGION="$REGION"

PODMAN_ENV=(
  -e RESTIC_REPOSITORY
  -e RESTIC_PASSWORD
  -e AWS_ACCESS_KEY_ID
  -e AWS_SECRET_ACCESS_KEY
  -e AWS_DEFAULT_REGION
  -e HOME=/tmp
  -e RESTIC_CACHE_DIR=/tmp/restic-cache
)

echo "=== Recent backup jobs ==="
echo ""

JOBS=$(kubectl get jobs -n actual-budget -o wide 2>/dev/null \
  | grep actual-budget-backup \
  | awk '{ printf "  %s  %s  %s\n", $1, $2, $3 }' \
) || true

if [ -z "$JOBS" ]; then
  echo "  No backup jobs found."
else
  echo "$JOBS"
fi

echo ""
echo "=== Snapshots on S3 (${BUCKET}/restic) ==="
echo ""

if ! podman run --rm "${PODMAN_ENV[@]}" "$RESTIC_IMAGE" snapshots; then
  echo "  No snapshots found or repository not initialized."
fi
