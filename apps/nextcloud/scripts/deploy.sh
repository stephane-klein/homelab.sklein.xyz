#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="nextcloud"

: "${NEXTCLOUD_ADMIN_USERNAME:?NEXTCLOUD_ADMIN_USERNAME is missing (run through fnox exec)}"
: "${NEXTCLOUD_ADMIN_PASSWORD:?NEXTCLOUD_ADMIN_PASSWORD is missing (run through fnox exec)}"
: "${NEXTCLOUD_REDIS_PASSWORD:?NEXTCLOUD_REDIS_PASSWORD is missing (run through fnox exec)}"
: "${NEXTCLOUD_SMTP_PASSWORD:?NEXTCLOUD_SMTP_PASSWORD is missing (run through fnox exec)}"
: "${NEXTCLOUD_RESTIC_PASSWORD:?NEXTCLOUD_RESTIC_PASSWORD is missing (run through fnox exec)}"
: "${CNPG_BACKUPS_ACCESS_KEY:?CNPG_BACKUPS_ACCESS_KEY is missing (run through fnox exec)}"
: "${CNPG_BACKUPS_SECRET_KEY:?CNPG_BACKUPS_SECRET_KEY is missing (run through fnox exec)}"

echo "=== Deploying Nextcloud ==="

echo "  Checking for Keel image drift..."
"$(git rev-parse --show-toplevel)/scripts/check-keel-image-drift.py" --helmfile helmfile.yaml --selector name=nextcloud

echo "  Ensuring namespace and secrets..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Ensuring the music PVC..."
kubectl apply -f music-pvc.yaml > /dev/null

# Admin login and Fastmail SMTP settings read by the Nextcloud chart
# (nextcloud.existingSecret). The SMTP host and username are not secrets, but
# the chart expects them in this Secret when existingSecret is enabled.
kubectl create secret generic nextcloud-credentials \
  -n "$NAMESPACE" \
  --from-literal=nextcloud-username="$NEXTCLOUD_ADMIN_USERNAME" \
  --from-literal=nextcloud-password="$NEXTCLOUD_ADMIN_PASSWORD" \
  --from-literal=smtp-host="smtp.fastmail.com" \
  --from-literal=smtp-username="stephane_klein@fastmail.com" \
  --from-literal=smtp-password="$NEXTCLOUD_SMTP_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Ensuring Redis secret..."
kubectl create secret generic nextcloud-redis \
  -n "$NAMESPACE" \
  --from-literal=redis-password="$NEXTCLOUD_REDIS_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Ensuring S3 backup credentials secret..."
kubectl create secret generic nextcloud-cluster-backup-s3-creds \
  -n "$NAMESPACE" \
  --from-literal=ACCESS_KEY_ID="$CNPG_BACKUPS_ACCESS_KEY" \
  --from-literal=ACCESS_SECRET_KEY="$CNPG_BACKUPS_SECRET_KEY" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Ensuring restic secret..."
kubectl create secret generic nextcloud-restic \
  -n "$NAMESPACE" \
  --from-literal=restic-password="$NEXTCLOUD_RESTIC_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Applying Helmfile (CNPG cluster, Nextcloud)..."
helmfile -f helmfile.yaml apply

echo "  Waiting for the CNPG cluster..."
kubectl wait --for=condition=Ready cluster/nextcloud-cluster -n "$NAMESPACE" --timeout=300s > /dev/null

echo "  Waiting for Nextcloud..."
kubectl rollout status deployment/nextcloud -n "$NAMESPACE" --timeout=600s

echo "  Ensuring Deck app is installed..."
if ! kubectl exec -n "$NAMESPACE" deploy/nextcloud -c nextcloud -- \
  runuser -u www-data -- php /var/www/html/occ app:list --output=json \
  | grep -q '"deck":'; then
  kubectl exec -n "$NAMESPACE" deploy/nextcloud -c nextcloud -- \
    runuser -u www-data -- php /var/www/html/occ app:install --no-interaction deck
fi

echo "  Applying daily data-backup CronJob..."
kubectl apply -f backup/cronjob-backup.yaml > /dev/null

echo ""
echo "=== Done ==="
echo "  URL:            https://nextcloud.sklein.internal"
echo "  Admin login:    homelab/nextcloud/admin/username"
echo "  Admin password: homelab/nextcloud/admin/password"
echo ""
echo "  The admin login is used only at first installation."
echo "  It can take a few minutes on first boot while the schema is created."
