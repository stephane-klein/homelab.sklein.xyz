#!/usr/bin/env bash
set -euo pipefail

# Restore the local PostgreSQL dump into the sklein-xyz CloudNativePG cluster.
# The target database is updated from the dump. The triton instance is not touched.

NS="sklein-xyz"
CLUSTER="sklein-xyz-cluster"
POD="${CLUSTER}-1"
DB_NAME="sklein_xyz"
APP_USER="sklein_xyz"
MIGRATION_DIR="${SKLEIN_XYZ_MIGRATION_DIR:-$HOME/.local/share/sklein-xyz-migration}"
DUMP_FILE="${MIGRATION_DIR}/postgres/sklein_xyz.sql"

if [ ! -f "$DUMP_FILE" ]; then
  echo "ERROR: no dump found at ${DUMP_FILE}. Run dump-prod-db first." >&2
  exit 1
fi

if ! kubectl get namespace "$NS" > /dev/null 2>&1; then
  echo "ERROR: namespace ${NS} not found. Run deploy first." >&2
  exit 1
fi

echo "=== Restoring the PostgreSQL dump into k3s ==="
echo "  Source: ${DUMP_FILE}"
echo "  Target: ${NS}/${CLUSTER} database ${DB_NAME}"

kubectl wait --for=condition=Ready "cluster/${CLUSTER}" -n "$NS" --timeout=300s > /dev/null

echo "  Applying the dump..."
kubectl -n "$NS" exec -i -c postgres "$POD" -- \
  psql -U postgres -d "$DB_NAME" -v ON_ERROR_STOP=1 < "$DUMP_FILE" > /dev/null

echo "  Granting table and sequence access to the application user..."
kubectl -n "$NS" exec -i -c postgres "$POD" -- \
  psql -U postgres -d "$DB_NAME" -v ON_ERROR_STOP=1 -c "
    GRANT USAGE ON SCHEMA public TO ${APP_USER};
    GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO ${APP_USER};
    GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO ${APP_USER};
    ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO ${APP_USER};
    ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO ${APP_USER};
  " > /dev/null

echo -n "  pages rows after restore: "
kubectl -n "$NS" exec -c postgres "$POD" -- \
  psql -U postgres -d "$DB_NAME" -tAc 'SELECT count(*) FROM public.pages'

echo "=== Done ==="
