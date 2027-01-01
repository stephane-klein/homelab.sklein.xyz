#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="meerkat"

echo "=== Deploying Meerkat CRM (SQLite with Scaleway S3 backups) ==="

: "${MEERKAT_JWT_SECRET_KEY:?MEERKAT_JWT_SECRET_KEY is missing (run through fnox exec)}"
: "${MEERKAT_ENCRYPTION_KEY:?MEERKAT_ENCRYPTION_KEY is missing (run through fnox exec)}"
: "${MEERKAT_SMTP_PASSWORD:?MEERKAT_SMTP_PASSWORD is missing (run through fnox exec)}"
: "${MEERKAT_RESTIC_PASSWORD:?MEERKAT_RESTIC_PASSWORD is missing (run through fnox exec)}"
: "${CNPG_BACKUPS_ACCESS_KEY:?CNPG_BACKUPS_ACCESS_KEY is missing (run through fnox exec)}"
: "${CNPG_BACKUPS_SECRET_KEY:?CNPG_BACKUPS_SECRET_KEY is missing (run through fnox exec)}"

if [ "${#MEERKAT_JWT_SECRET_KEY}" -lt 32 ]; then
  echo "ERROR: MEERKAT_JWT_SECRET_KEY must be at least 32 characters." >&2
  exit 1
fi

encryption_bytes="$(printf '%s' "$MEERKAT_ENCRYPTION_KEY" | base64 -d 2>/dev/null | wc -c || true)"
if [ "$encryption_bytes" -ne 32 ]; then
  echo "ERROR: MEERKAT_ENCRYPTION_KEY must be base64 for exactly 32 bytes (openssl rand -base64 32)." >&2
  exit 1
fi

if [ "$MEERKAT_ENCRYPTION_KEY" = "$MEERKAT_JWT_SECRET_KEY" ]; then
  echo "ERROR: MEERKAT_ENCRYPTION_KEY and MEERKAT_JWT_SECRET_KEY must be different." >&2
  exit 1
fi

echo "  Checking for Keel image drift..."
"$(git rev-parse --show-toplevel)/scripts/check-keel-image-drift.py" --helmfile helmfile.yaml

echo "  Ensuring namespace and secrets..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null
kubectl create secret generic meerkat-secrets \
  -n "$NAMESPACE" \
  --from-literal=jwt-secret-key="$MEERKAT_JWT_SECRET_KEY" \
  --from-literal=encryption-key="$MEERKAT_ENCRYPTION_KEY" \
  --from-literal=smtp-password="$MEERKAT_SMTP_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null
kubectl create secret generic meerkat-restic \
  -n "$NAMESPACE" \
  --from-literal=restic-password="$MEERKAT_RESTIC_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null
kubectl create secret generic meerkat-backup-s3-creds \
  -n "$NAMESPACE" \
  --from-literal=ACCESS_KEY_ID="$CNPG_BACKUPS_ACCESS_KEY" \
  --from-literal=ACCESS_SECRET_KEY="$CNPG_BACKUPS_SECRET_KEY" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

deployment_existed=0
if kubectl get deployment meerkat -n "$NAMESPACE" >/dev/null 2>&1; then
  deployment_existed=1
fi

echo "  Applying Helmfile..."
helmfile -f helmfile.yaml apply

if [ "$deployment_existed" -eq 1 ]; then
  # The secrets are not part of the Helm release. Restart the pod so Meerkat
  # reads their current values.
  echo "  Restarting Meerkat to load the current secrets..."
  kubectl rollout restart deployment/meerkat -n "$NAMESPACE" > /dev/null
fi

echo "  Waiting for Meerkat to be ready (migrations run at startup)..."
kubectl rollout status deployment/meerkat -n "$NAMESPACE" --timeout=600s

echo "  Applying daily backup CronJob..."
kubectl apply -f backup/cronjob-backup.yaml > /dev/null

echo ""
echo "=== Done ==="
echo "  UI:        https://crm.sklein.internal"
echo "  Account:   ${MEERKAT_ADMIN_USERNAME:-stephane} <${MEERKAT_ADMIN_EMAIL:-contact@stephane-klein.info}>"
echo "  CardDAV:   https://crm.sklein.internal/carddav/"
echo "  MCP:       https://crm.sklein.internal/api/v1/mcp"
echo "  Password:  gopass show -o homelab/meerkat/admin-password"
echo "  Backup:    daily 03:30 Europe/Paris to s3://homelab-meerkat-backups/restic"
echo "  First run: mise run //apps/meerkat:bootstrap"
