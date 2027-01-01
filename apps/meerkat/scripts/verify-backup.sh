#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

BUCKET="${MEERKAT_BACKUPS_BUCKET:-homelab-meerkat-backups}"
REGION="${MEERKAT_BACKUPS_REGION:-fr-par}"
RESTIC_REPOSITORY="s3:https://s3.${REGION}.scw.cloud/${BUCKET}/restic"
RESTIC_IMAGE="docker.io/restic/restic:0.20.0"

: "${MEERKAT_RESTIC_PASSWORD:?MEERKAT_RESTIC_PASSWORD is missing (run through fnox exec)}"
: "${CNPG_BACKUPS_ACCESS_KEY:?CNPG_BACKUPS_ACCESS_KEY is missing (run through fnox exec)}"
: "${CNPG_BACKUPS_SECRET_KEY:?CNPG_BACKUPS_SECRET_KEY is missing (run through fnox exec)}"

export RESTIC_REPOSITORY
export RESTIC_PASSWORD="$MEERKAT_RESTIC_PASSWORD"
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

TMP_DIR="$(mktemp -d /tmp/meerkat-verify.XXXXXX)"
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

echo ""
echo "=== Checking the newest archive ==="
# Inspect the restored files inside the restic container: the restored
# directories keep the uid/gid 1001 permissions and the host user may not be
# able to traverse them.
podman run --rm -v "${TMP_DIR}:/restore:ro,Z" --entrypoint sh "$RESTIC_IMAGE" -c '
  set -eu
  archive="$(find /restore -type f -name "meerkat-backup-*.tar.gz" | sort | tail -1)"
  if [ -z "$archive" ] || [ ! -f "$archive" ]; then
    echo "ERROR: the restored snapshot contains no meerkat-backup-*.tar.gz archive." >&2
    exit 1
  fi
  echo "  $(basename "$archive")"
  tar -tzf "$archive" > /tmp/archive-list.txt
  if ! grep -qx "meerkat.db" /tmp/archive-list.txt; then
    echo "ERROR: meerkat.db is missing from the archive." >&2
    exit 1
  fi
  if grep -q "^photos/" /tmp/archive-list.txt; then
    echo "  photos/ is present in the archive."
  else
    echo "  no photos/ entry (Meerkat omits the directory while no photo is stored)."
  fi
'

echo ""
echo "=== Backup verification passed ==="
