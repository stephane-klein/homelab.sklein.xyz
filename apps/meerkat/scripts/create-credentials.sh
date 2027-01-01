#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Create the Meerkat secrets in Gopass via fnox when they are missing.
# Run this once before the first deploy. It never prints secret values.
# The SMTP password is created manually in Fastmail and stored in Gopass
# before this task runs.

echo "=== Creating Meerkat credentials ==="

if fnox get MEERKAT_SMTP_PASSWORD >/dev/null 2>&1; then
  echo "  homelab/meerkat/smtp-password already present: OK"
else
  echo "ERROR: homelab/meerkat/smtp-password is missing in Gopass." >&2
  echo "  Create a Fastmail app password and store it with:" >&2
  echo "    gopass insert -f homelab/meerkat/smtp-password" >&2
  exit 1
fi

for spec in \
  "MEERKAT_JWT_SECRET_KEY:homelab/meerkat/jwt-secret-key:base64_32" \
  "MEERKAT_ENCRYPTION_KEY:homelab/meerkat/encryption-key:base64_32" \
  "MEERKAT_ADMIN_PASSWORD:homelab/meerkat/admin-password:password" \
  "MEERKAT_RESTIC_PASSWORD:homelab/meerkat/restic/password:hex_32"; do
  variable="${spec%%:*}"
  rest="${spec#*:}"
  key_name="${rest%%:*}"
  kind="${rest#*:}"

  if fnox get "$variable" >/dev/null 2>&1; then
    echo "  $key_name already present: OK"
    continue
  fi

  case "$kind" in
    base64_32)
      openssl rand -base64 32 | fnox set "$variable" \
        --provider gopass --key-name "$key_name" >/dev/null
      ;;
    password)
      openssl rand -base64 24 | fnox set "$variable" \
        --provider gopass --key-name "$key_name" >/dev/null
      ;;
    hex_32)
      openssl rand -hex 32 | fnox set "$variable" \
        --provider gopass --key-name "$key_name" >/dev/null
      ;;
    *)
      echo "ERROR: unknown secret kind $kind" >&2
      exit 1
      ;;
  esac
  echo "  created $key_name"
done

fnox daemon clear 2>/dev/null || true

echo ""
echo "=== Done ==="
echo "  Admin password:  gopass show -o homelab/meerkat/admin-password"
echo "  Encryption key:  gopass show -o homelab/meerkat/encryption-key"
echo "  Restic password: gopass show -o homelab/meerkat/restic/password"
echo "  Keep ENCRYPTION_KEY and the restic password with the backups."
echo "  Next: mise run //apps/meerkat:deploy"
