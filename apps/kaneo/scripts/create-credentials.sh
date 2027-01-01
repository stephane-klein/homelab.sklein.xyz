#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Create the Kaneo secrets in Gopass via fnox when they are missing.
# Run this once before the first deploy. It never prints secret values.
# The SMTP password is created manually in Fastmail and stored in Gopass
# under fastmail.com/kaneo/smtp before this task runs.

echo "=== Creating Kaneo credentials ==="

if fnox get KANEO_SMTP_PASSWORD >/dev/null 2>&1; then
  echo "  fastmail.com/kaneo/smtp already present: OK"
else
  echo "ERROR: fastmail.com/kaneo/smtp is missing in Gopass." >&2
  echo "  Create a Fastmail app password and store it with:" >&2
  echo "    gopass insert -f fastmail.com/kaneo/smtp" >&2
  exit 1
fi

for spec in \
  "KANEO_AUTH_SECRET:homelab/kaneo/auth-secret:hex_32" \
  "KANEO_DB_PASSWORD:homelab/kaneo/db-password:hex_32" \
  "KANEO_ADMIN_PASSWORD:homelab/kaneo/admin-password:password"; do
  variable="${spec%%:*}"
  rest="${spec#*:}"
  key_name="${rest%%:*}"
  kind="${rest#*:}"

  if fnox get "$variable" >/dev/null 2>&1; then
    echo "  $key_name already present: OK"
    continue
  fi

  case "$kind" in
    hex_32)
      openssl rand -hex 32 | fnox set "$variable" \
        --provider gopass --key-name "$key_name" >/dev/null
      ;;
    password)
      openssl rand -base64 24 | fnox set "$variable" \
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
echo "  AUTH_SECRET: gopass show -o homelab/kaneo/auth-secret"
echo "  DB password: gopass show -o homelab/kaneo/db-password"
echo "  Admin pass:  gopass show -o homelab/kaneo/admin-password"
echo "  Next: mise run secrets-check"
echo "  Then: mise run //apps/kaneo:deploy"
