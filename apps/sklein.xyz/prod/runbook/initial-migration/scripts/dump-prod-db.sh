#!/usr/bin/env bash
set -euo pipefail

# Dump the production PostgreSQL database from triton into a private local file.
# The dump contains private pages. It stays outside the git repository.

TRITON_HOST="${TRITON_HOST:-root@triton.servers.stephane-klein.info}"
MIGRATION_DIR="${SKLEIN_XYZ_MIGRATION_DIR:-$HOME/.local/share/sklein-xyz-migration}"
DUMP_DIR="${MIGRATION_DIR}/postgres"
DUMP_FILE="${DUMP_DIR}/sklein_xyz.sql"

umask 077
mkdir -p "$DUMP_DIR"

echo "=== Dumping production PostgreSQL database ==="
echo "  Source: ${TRITON_HOST} (/srv/sklein_xyz postgres service)"
echo "  Output: ${DUMP_FILE}"

ssh "$TRITON_HOST" '
  cd /srv/sklein_xyz
  if docker compose version >/dev/null 2>&1; then
    docker compose exec -T postgres pg_dump -U postgres --clean --if-exists --no-owner --no-privileges postgres
  else
    docker-compose exec -T postgres pg_dump -U postgres --clean --if-exists --no-owner --no-privileges postgres
  fi
' > "$DUMP_FILE"

if [ ! -s "$DUMP_FILE" ]; then
  echo "ERROR: the PostgreSQL dump is empty." >&2
  exit 1
fi

echo "  dump size: $(wc -c < "$DUMP_FILE") bytes"
echo "=== Done ==="
