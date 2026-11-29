#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

: "${SVELTEKIT_SMTP_PASSWORD:?SVELTEKIT_SMTP_PASSWORD is missing (run through fnox exec)}"

HOST=$(yq '.smtp.host' values.yaml)
PORT=$(yq '.smtp.port' values.yaml)
USER=$(yq '.smtp.user' values.yaml)
TO=$(yq '.smtp.testTo' values.yaml)
FROM=$(yq '.smtp.from' values.yaml)

swaks --server "${HOST}:${PORT}" \
      --helo homelab.sklein.xyz \
      --tls-on-connect \
      --auth LOGIN \
      --auth-user "$USER" \
      --auth-password "$SVELTEKIT_SMTP_PASSWORD" \
      --to "$TO" \
      --from "$FROM" \
      --body "SMTP test from mise task test-smtp"
