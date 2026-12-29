#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

BUCKET="${ACTUAL_BUDGET_BACKUPS_BUCKET:-homelab-actual-budget-backups}"
REGION="${ACTUAL_BUDGET_BACKUPS_REGION:-fr-par}"
RESTIC_REPOSITORY="s3:https://s3.${REGION}.scw.cloud/${BUCKET}/restic"
RESTIC_IMAGE="docker.io/restic/restic:0.20.0"
ACTUAL_IMAGE="ghcr.io/actualbudget/actual:26.12.0"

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

TMP_DIR="$(mktemp -d /tmp/actual-budget-verify.XXXXXX)"
cleanup() {
  rm -rf "$TMP_DIR" 2>/dev/null || true
}
trap cleanup EXIT

echo "=== Checking restic repository ($BUCKET/restic) ==="
podman run --rm "${PODMAN_ENV[@]}" "$RESTIC_IMAGE" check

echo ""
echo "=== Restoring the latest snapshot to a temporary directory ==="
podman run --rm "${PODMAN_ENV[@]}" \
  -v "${TMP_DIR}:/restore:Z" \
  "$RESTIC_IMAGE" restore latest --target /restore

SNAPSHOT_DIR="${TMP_DIR}/snapshot"
if [ ! -d "$SNAPSHOT_DIR" ]; then
  echo "ERROR: the restored snapshot does not contain /snapshot." >&2
  exit 1
fi

echo ""
echo "=== Checking SQLite databases in the restored snapshot ==="
podman run --rm --user 0 --network none \
  -v "${SNAPSHOT_DIR}:/snapshot:ro,Z" \
  -v "${PWD}/backup/verify-snapshot.js:/scripts/verify-snapshot.js:ro,Z" \
  -e NODE_PATH=/app/node_modules \
  -e SNAPSHOT_DIR=/snapshot \
  --workdir /app \
  --entrypoint node \
  "$ACTUAL_IMAGE" /scripts/verify-snapshot.js

echo ""
echo "=== Backup verification passed ==="
