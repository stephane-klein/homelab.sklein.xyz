#!/usr/bin/env bash
set -euo pipefail

# Restore the local dump into production Elasticsearch on k3s.
# The production k3s notes index is deleted and recreated from the dump.
# The triton instance is not touched.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NAMESPACE="notes-prod"
LOCAL_PORT="${NOTES_PROD_K3S_ES_LOCAL_PORT:-19204}"
MIGRATION_DIR="${NOTES_MIGRATION_DIR:-$HOME/.local/share/notes-sklein-xyz-migration}"
DUMP_DIR="${MIGRATION_DIR}/prod-es"

if [ ! -f "${DUMP_DIR}/index.json" ] || [ ! -f "${DUMP_DIR}/documents.jsonl" ]; then
  echo "ERROR: no dump found in ${DUMP_DIR}. Run dump-prod-es first." >&2
  exit 1
fi

if ! kubectl get namespace "$NAMESPACE" > /dev/null 2>&1; then
  echo "ERROR: namespace ${NAMESPACE} not found. Run deploy first." >&2
  exit 1
fi

echo "=== Restoring the Elasticsearch dump into production k3s ==="
echo "  Source: ${DUMP_DIR}"
echo "  Target: ${NAMESPACE}/elasticsearch"

kubectl -n "$NAMESPACE" port-forward svc/elasticsearch "${LOCAL_PORT}:9200" > /dev/null 2>&1 &
PF_PID=$!

cleanup() {
  kill "$PF_PID" 2>/dev/null || true
  wait "$PF_PID" 2>/dev/null || true
}
trap cleanup EXIT

forward_ready=0
for _ in $(seq 1 30); do
  if ! kill -0 "$PF_PID" 2>/dev/null; then
    break
  fi
  if curl -fsS "http://127.0.0.1:${LOCAL_PORT}/" > /dev/null 2>&1; then
    forward_ready=1
    break
  fi
  sleep 1
done

if [ "$forward_ready" -ne 1 ]; then
  echo "ERROR: the port-forward to production k3s Elasticsearch did not become ready." >&2
  exit 1
fi

python3 "${SCRIPT_DIR}/es_restore.py" \
  --url "http://127.0.0.1:${LOCAL_PORT}" \
  --index notes \
  --input-dir "$DUMP_DIR"

cleanup
trap - EXIT

echo "=== Done ==="
