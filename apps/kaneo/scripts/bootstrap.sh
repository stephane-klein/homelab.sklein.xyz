#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"
umask 077

REPO_ROOT="$(cd ../.. && pwd)"
BASE_URL="${KANEO_BASE_URL:-https://kaneo.sklein.internal}"
CA_CERT="${KANEO_CA_CERT:-${REPO_ROOT}/certs/ca/ca.crt}"

: "${KANEO_ADMIN_NAME:?KANEO_ADMIN_NAME is missing (set in mise.toml [env])}"
: "${KANEO_ADMIN_EMAIL:?KANEO_ADMIN_EMAIL is missing (set in mise.toml [env])}"
: "${KANEO_ADMIN_PASSWORD:?KANEO_ADMIN_PASSWORD is missing (run through fnox exec)}"
: "${KANEO_WORKSPACE_NAME:?KANEO_WORKSPACE_NAME is missing (set in mise.toml [env])}"
: "${KANEO_WORKSPACE_SLUG:?KANEO_WORKSPACE_SLUG is missing (set in mise.toml [env])}"

if [ ! -r "$CA_CERT" ]; then
  echo "ERROR: CA certificate not readable at ${CA_CERT}." >&2
  echo "  Set KANEO_CA_CERT or restore certs/ca/ca.crt." >&2
  exit 1
fi

echo "=== Bootstrapping Kaneo administrator account and first workspace ==="

TMP_DIR="$(mktemp -d /tmp/kaneo-bootstrap.XXXXXX)"
COOKIE_JAR="${TMP_DIR}/cookies.txt"
cleanup() {
  rm -rf "$TMP_DIR" 2>/dev/null || true
}
trap cleanup EXIT

echo "  Waiting for ${BASE_URL}/api/health..."
ready=0
for _ in $(seq 1 60); do
  if curl -fsS --cacert "$CA_CERT" "${BASE_URL}/api/health" >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 2
done

if [ "$ready" -ne 1 ]; then
  echo "ERROR: Kaneo did not become healthy at ${BASE_URL}." >&2
  exit 1
fi

# The first account created on a new instance becomes the instance
# administrator. On later runs, the script signs in with the existing account.

jq -n \
  --arg email "$KANEO_ADMIN_EMAIL" \
  --arg password "$KANEO_ADMIN_PASSWORD" \
  '{email: $email, password: $password}' > "${TMP_DIR}/signin-payload.json"

signin_code="$(curl -sS --cacert "$CA_CERT" \
  -o "${TMP_DIR}/signin-response.json" -w '%{http_code}' \
  -c "$COOKIE_JAR" -b "$COOKIE_JAR" \
  -H "Origin: ${BASE_URL}" \
  -H 'Content-Type: application/json' \
  --data-binary "@${TMP_DIR}/signin-payload.json" \
  "${BASE_URL}/api/auth/sign-in/email")"

if [ "$signin_code" = "200" ]; then
  echo "  Account ${KANEO_ADMIN_EMAIL} already exists: signed in."
else
  echo "  Signing up ${KANEO_ADMIN_EMAIL} as the first account..."
  jq -n \
    --arg name "$KANEO_ADMIN_NAME" \
    --arg email "$KANEO_ADMIN_EMAIL" \
    --arg password "$KANEO_ADMIN_PASSWORD" \
    '{name: $name, email: $email, password: $password}' > "${TMP_DIR}/signup-payload.json"

  signup_code="$(curl -sS --cacert "$CA_CERT" \
    -o "${TMP_DIR}/signup-response.json" -w '%{http_code}' \
    -c "$COOKIE_JAR" -b "$COOKIE_JAR" \
    -H "Origin: ${BASE_URL}" \
    -H 'Content-Type: application/json' \
    --data-binary "@${TMP_DIR}/signup-payload.json" \
    "${BASE_URL}/api/auth/sign-up/email")"

  case "$signup_code" in
    2??)
      echo "  Created the first account (instance administrator)."
      ;;
    *)
      echo "ERROR: sign-up failed with HTTP ${signup_code}:" >&2
      cat "${TMP_DIR}/signup-response.json" >&2
      echo >&2
      echo "  If the account already exists with another password, update" >&2
      echo "  homelab/kaneo/admin-password in Gopass." >&2
      echo "  For the first deploy, keep kaneo.env.disableRegistration false" >&2
      echo "  in values.yaml." >&2
      exit 1
      ;;
  esac
fi

list_code="$(curl -sS --cacert "$CA_CERT" \
  -o "${TMP_DIR}/workspaces.json" -w '%{http_code}' \
  -b "$COOKIE_JAR" \
  -H "Origin: ${BASE_URL}" \
  -H 'Content-Type: application/json' \
  "${BASE_URL}/api/auth/organization/list")"

if [ "$list_code" != "200" ]; then
  echo "ERROR: listing workspaces failed with HTTP ${list_code}:" >&2
  cat "${TMP_DIR}/workspaces.json" >&2
  echo >&2
  exit 1
fi

if jq -e 'type == "array" and length > 0' "${TMP_DIR}/workspaces.json" >/dev/null 2>&1; then
  echo "  Workspace already exists: OK."
else
  echo "  Creating the first workspace ${KANEO_WORKSPACE_NAME}..."
  jq -n \
    --arg name "$KANEO_WORKSPACE_NAME" \
    --arg slug "$KANEO_WORKSPACE_SLUG" \
    '{name: $name, slug: $slug}' > "${TMP_DIR}/workspace-payload.json"

  workspace_code="$(curl -sS --cacert "$CA_CERT" \
    -o "${TMP_DIR}/workspace-response.json" -w '%{http_code}' \
    -b "$COOKIE_JAR" \
    -H "Origin: ${BASE_URL}" \
    -H 'Content-Type: application/json' \
    --data-binary "@${TMP_DIR}/workspace-payload.json" \
    "${BASE_URL}/api/auth/organization/create")"

  case "$workspace_code" in
    2??)
      echo "  Created the workspace ${KANEO_WORKSPACE_NAME}."
      ;;
    *)
      echo "ERROR: workspace creation failed with HTTP ${workspace_code}:" >&2
      cat "${TMP_DIR}/workspace-response.json" >&2
      echo >&2
      exit 1
      ;;
  esac
fi

cleanup
trap - EXIT

echo ""
echo "=== Done ==="
echo "  UI:       ${BASE_URL}"
echo "  Account:  ${KANEO_ADMIN_NAME} <${KANEO_ADMIN_EMAIL}>"
echo "  Password: gopass show -o homelab/kaneo/admin-password"
echo "  MCP:      ${BASE_URL}/api/mcp"
echo "  Next:     set kaneo.env.disableRegistration to true in values.yaml"
echo "            and run mise run //apps/kaneo:deploy again."
