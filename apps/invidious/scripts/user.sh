#!/usr/bin/env bash
# Manage the local Invidious account straight in PostgreSQL.
#
#   user.sh create         create the account if it does not exist (idempotent)
#   user.sh set-password   reset the password of the existing account
#
# Invidious has no create-user command and its registration is closed
# (registration_enabled: false in values.yaml). The password is hashed with
# pgcrypto's bcrypt, which Invidious verifies with Crypto::Bcrypt: both use the
# standard bcrypt alphabet. The plaintext only travels on psql's stdin, never
# on a command line.
set -euo pipefail

cd "$(dirname "$0")/../"

ACTION="${1:-}"
if [ "$ACTION" != "create" ] && [ "$ACTION" != "set-password" ]; then
  echo "usage: $0 create|set-password" >&2
  exit 1
fi

NAMESPACE="invidious"
CLUSTER="invidious-cluster"
DATABASE="invidious"

: "${INVIDIOUS_USER_EMAIL:?INVIDIOUS_USER_EMAIL is missing (set in mise.toml [env])}"
: "${INVIDIOUS_USER_PASSWORD:?INVIDIOUS_USER_PASSWORD is missing (run through fnox exec)}"

if [[ "$INVIDIOUS_USER_PASSWORD" == *$'\n'* ]]; then
  echo "ERROR: the password must not contain a newline." >&2
  exit 1
fi
if [ "${#INVIDIOUS_USER_PASSWORD}" -lt 8 ] || [ "${#INVIDIOUS_USER_PASSWORD}" -gt 55 ]; then
  echo "ERROR: the password must be between 8 and 55 characters (Invidious truncates at 55)." >&2
  exit 1
fi

# SQL string literal: double the single quotes.
sql_quote() {
  printf '%s' "${1//\'/\'\'}"
}

EMAIL_SQL="$(sql_quote "$INVIDIOUS_USER_EMAIL")"
PASSWORD_SQL="$(sql_quote "$INVIDIOUS_USER_PASSWORD")"

PRIMARY_POD="$(
  kubectl get pods -n "$NAMESPACE" -l "cnpg.io/cluster=$CLUSTER" \
    -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.metadata.labels.cnpg\.io/instanceRole}{"\n"}{end}' |
    awk '$2 == "primary" { print $1; exit }'
)"

if [ -z "$PRIMARY_POD" ]; then
  echo "ERROR: no primary pod for cluster $CLUSTER in namespace $NAMESPACE." >&2
  exit 1
fi

run_sql() {
  kubectl exec -i -n "$NAMESPACE" "$PRIMARY_POD" -c postgres -- \
    psql -U postgres -d "$DATABASE" -v ON_ERROR_STOP=1 -tA
}

case "$ACTION" in
  create)
    existing="$(run_sql <<SQL | tr -d '[:space:]'
SELECT 1 FROM users WHERE lower(email) = lower('$EMAIL_SQL');
SQL
)"
    if [ "$existing" = "1" ]; then
      echo "  Account $INVIDIOUS_USER_EMAIL already exists, left untouched."
      exit 0
    fi

    run_sql <<SQL > /dev/null
CREATE EXTENSION IF NOT EXISTS pgcrypto;

INSERT INTO users (
  updated, notifications, subscriptions, email, preferences,
  password, token, watched, feed_needs_update
)
SELECT
  now(),
  '{}',
  '{}',
  '$EMAIL_SQL',
  NULL,
  crypt('$PASSWORD_SQL', gen_salt('bf', 10)),
  encode(gen_random_bytes(32), 'base64'),
  '{}',
  true;
SQL
    echo "  Account $INVIDIOUS_USER_EMAIL created."
    ;;

  set-password)
    existing="$(run_sql <<SQL | tr -d '[:space:]'
SELECT 1 FROM users WHERE lower(email) = lower('$EMAIL_SQL');
SQL
)"
    if [ "$existing" != "1" ]; then
      echo "ERROR: no account for $INVIDIOUS_USER_EMAIL; run 'mise run //apps/invidious:create-user' first." >&2
      exit 1
    fi

    run_sql <<SQL > /dev/null
CREATE EXTENSION IF NOT EXISTS pgcrypto;

UPDATE users
SET password = crypt('$PASSWORD_SQL', gen_salt('bf', 10)), updated = now()
WHERE lower(email) = lower('$EMAIL_SQL');
SQL
    echo "  Password updated for $INVIDIOUS_USER_EMAIL."
    ;;
esac
