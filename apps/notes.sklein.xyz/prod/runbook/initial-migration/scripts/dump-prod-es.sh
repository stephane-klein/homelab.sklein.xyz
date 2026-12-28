#!/usr/bin/env bash
set -euo pipefail

# Export the production notes index from triton through an SSH tunnel.
# The dump contains private notes. It stays outside the git repository.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TRITON_HOST="${TRITON_HOST:-root@triton.servers.stephane-klein.info}"
LOCAL_PORT="${NOTES_PROD_ES_LOCAL_PORT:-19202}"
MIGRATION_DIR="${NOTES_MIGRATION_DIR:-$HOME/.local/share/notes-sklein-xyz-migration}"
DUMP_DIR="${MIGRATION_DIR}/prod-es"

umask 077
mkdir -p "$DUMP_DIR"

echo "=== Dumping production Elasticsearch index ==="
echo "  Source: ${TRITON_HOST} (remote 127.0.0.1:9202)"
echo "  Output: ${DUMP_DIR}"

ssh -N -o ExitOnForwardFailure=yes \
  -L "${LOCAL_PORT}:127.0.0.1:9202" "$TRITON_HOST" &
SSH_PID=$!

cleanup() {
  kill "$SSH_PID" 2>/dev/null || true
  wait "$SSH_PID" 2>/dev/null || true
}
trap cleanup EXIT

tunnel_ready=0
for _ in $(seq 1 30); do
  if ! kill -0 "$SSH_PID" 2>/dev/null; then
    break
  fi
  if curl -fsS "http://127.0.0.1:${LOCAL_PORT}/" > /dev/null 2>&1; then
    tunnel_ready=1
    break
  fi
  sleep 1
done

if [ "$tunnel_ready" -ne 1 ]; then
  echo "ERROR: the SSH tunnel to production Elasticsearch did not become ready." >&2
  exit 1
fi

python3 "${SCRIPT_DIR}/es_dump.py" \
  --url "http://127.0.0.1:${LOCAL_PORT}" \
  --index notes \
  --output-dir "$DUMP_DIR"

cleanup
trap - EXIT

echo "=== Done ==="
