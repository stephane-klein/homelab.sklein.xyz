#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="the-artifact"

: "${ARTIFACT_S3_ACCESS_KEY:?ARTIFACT_S3_ACCESS_KEY is missing (run through fnox exec)}"
: "${ARTIFACT_S3_SECRET_KEY:?ARTIFACT_S3_SECRET_KEY is missing (run through fnox exec)}"
: "${ARTIFACT_ENCRYPTION_KEY:?ARTIFACT_ENCRYPTION_KEY is missing (run through fnox exec)}"
: "${ARTIFACT_SETUP_CODE:?ARTIFACT_SETUP_CODE is missing (run through fnox exec)}"
: "${ARTIFACT_SMTP_PASSWORD:?ARTIFACT_SMTP_PASSWORD is missing (run through fnox exec)}"
: "${CNPG_BACKUPS_ACCESS_KEY:?CNPG_BACKUPS_ACCESS_KEY is missing (run through fnox exec)}"
: "${CNPG_BACKUPS_SECRET_KEY:?CNPG_BACKUPS_SECRET_KEY is missing (run through fnox exec)}"
: "${ARTIFACT_BACKUP_CRYPT_PASSWORD:?ARTIFACT_BACKUP_CRYPT_PASSWORD is missing (run through fnox exec)}"
: "${ARTIFACT_BACKUP_CRYPT_SALT:?ARTIFACT_BACKUP_CRYPT_SALT is missing (run through fnox exec)}"

echo "=== Deploying The Artifact ==="

echo "  Ensuring namespace..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null

# RustFS root credentials. The chart reads them from this secret, and the
# application reads the same keys as its S3 credentials (values.yaml,
# externalS3.existingSecret). Source of truth: Gopass.
echo "  Ensuring RustFS credentials secret..."
kubectl create secret generic rustfs-credentials \
  -n "$NAMESPACE" \
  --from-literal=RUSTFS_ACCESS_KEY="$ARTIFACT_S3_ACCESS_KEY" \
  --from-literal=RUSTFS_SECRET_KEY="$ARTIFACT_S3_SECRET_KEY" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

# Application settings. The chart imports the whole secret with envFrom, so the
# keys keep their setting names.
#   ENCRYPTION_KEY  encrypts the keys the server keeps in its database
#   SETUP_CODE      code needed to create the first account (the instance admin)
#   SMTP_PASS       Fastmail app password
echo "  Ensuring application settings secret..."
kubectl create secret generic the-artifact-settings \
  -n "$NAMESPACE" \
  --from-literal=ENCRYPTION_KEY="$ARTIFACT_ENCRYPTION_KEY" \
  --from-literal=SETUP_CODE="$ARTIFACT_SETUP_CODE" \
  --from-literal=SMTP_PASS="$ARTIFACT_SMTP_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

# CNPG backups go to the shared Scaleway bucket.
echo "  Ensuring CNPG backup credentials secret..."
kubectl create secret generic the-artifact-cluster-backup-s3-creds \
  -n "$NAMESPACE" \
  --from-literal=ACCESS_KEY_ID="$CNPG_BACKUPS_ACCESS_KEY" \
  --from-literal=ACCESS_SECRET_KEY="$CNPG_BACKUPS_SECRET_KEY" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

# rclone crypt secrets for the content backup CronJob. The values stay in
# Gopass; losing them makes the Scaleway backup unreadable.
echo "  Ensuring content backup crypt secret..."
kubectl create secret generic the-artifact-backup-crypt \
  -n "$NAMESPACE" \
  --from-literal=CRYPT_PASSWORD="$ARTIFACT_BACKUP_CRYPT_PASSWORD" \
  --from-literal=CRYPT_SALT="$ARTIFACT_BACKUP_CRYPT_SALT" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Installing the Chromium seccomp profile on the nodes..."
./scripts/install-seccomp-profile.sh

echo "  Applying Helmfile (CNPG cluster, RustFS, The Artifact)..."
helmfile -f helmfile.yaml apply

echo "  Applying daily content-backup CronJob..."
kubectl apply -f backup/cronjob-backup.yaml > /dev/null

echo "  Waiting for the application pod..."
kubectl -n "$NAMESPACE" rollout status deploy/the-artifact --timeout=600s

echo ""
echo "=== Done ==="
echo "  App:      https://artifact.stephane-klein.info"
echo "  Content:  https://artifact-content.stephane-klein.info"
echo "  Setup code: fnox get ARTIFACT_SETUP_CODE"
echo "  Backup: daily 03:45 Europe/Paris to s3://homelab-artifact-backups/artifact-content-encrypted (rclone crypt)"
echo "  Manual backup: mise run //apps/the-artifact:backup"
echo ""
echo "  Next: open the app and create the first account with the setup code."
echo "  It becomes the instance admin. Then, in Server admin, set the sign-up"
echo "  policy to 'invited only' and add a passkey to that account."
