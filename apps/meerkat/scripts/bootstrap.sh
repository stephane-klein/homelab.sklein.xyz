#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="meerkat"
LOCAL_PORT="${MEERKAT_PORT_FORWARD_PORT:-18081}"

: "${MEERKAT_ADMIN_EMAIL:?MEERKAT_ADMIN_EMAIL is missing (set in mise.toml [env])}"
: "${MEERKAT_ADMIN_USERNAME:?MEERKAT_ADMIN_USERNAME is missing (set in mise.toml [env])}"
: "${MEERKAT_ADMIN_PASSWORD:?MEERKAT_ADMIN_PASSWORD is missing (run through fnox exec)}"

echo "=== Bootstrapping Meerkat CRM account and MCP ==="

TMP_DIR="$(mktemp -d /tmp/meerkat-bootstrap.XXXXXX)"
COOKIE_JAR="${TMP_DIR}/cookies.txt"

kubectl -n "$NAMESPACE" port-forward svc/meerkat "${LOCAL_PORT}:8080" >/dev/null 2>&1 &
pf_pid=$!
cleanup() {
  kill "$pf_pid" 2>/dev/null || true
  wait "$pf_pid" 2>/dev/null || true
  rm -rf "$TMP_DIR" 2>/dev/null || true
}
trap cleanup EXIT

port_forward_ready=0
for _ in $(seq 1 30); do
  if ! kill -0 "$pf_pid" 2>/dev/null; then
    break
  fi
  if curl -fsS "http://127.0.0.1:${LOCAL_PORT}/health" >/dev/null 2>&1; then
    port_forward_ready=1
    break
  fi
  sleep 1
done

if [ "$port_forward_ready" -ne 1 ]; then
  echo "ERROR: the Meerkat port-forward on 127.0.0.1:${LOCAL_PORT} did not become ready." >&2
  exit 1
fi

BASE="http://127.0.0.1:${LOCAL_PORT}/api/v1"

login() {
  local payload
  payload="$(jq -n \
    --arg identifier "$MEERKAT_ADMIN_EMAIL" \
    --arg password "$MEERKAT_ADMIN_PASSWORD" \
    '{identifier: $identifier, password: $password}')"
  curl -sS -o "${TMP_DIR}/login.json" -w '%{http_code}' \
    -c "$COOKIE_JAR" \
    -H 'Content-Type: application/json' \
    -d "$payload" \
    "${BASE}/login"
}

echo "  Signing in as ${MEERKAT_ADMIN_EMAIL}..."
login_code="$(login)"

if [ "$login_code" != "200" ]; then
  echo "  Account not found or password not yet set (HTTP ${login_code}), registering it..."
  register_payload="$(jq -n \
    --arg username "$MEERKAT_ADMIN_USERNAME" \
    --arg email "$MEERKAT_ADMIN_EMAIL" \
    --arg password "$MEERKAT_ADMIN_PASSWORD" \
    '{username: $username, email: $email, password: $password, language: "fr"}')"
  register_code="$(curl -sS -o "${TMP_DIR}/register.json" -w '%{http_code}' \
    -H 'Content-Type: application/json' \
    -d "$register_payload" \
    "${BASE}/register")"
  if [ "$register_code" != "201" ]; then
    echo "ERROR: registration failed with HTTP ${register_code}:" >&2
    cat "${TMP_DIR}/register.json" >&2
    echo >&2
    echo "  The account may already exist with a different password." >&2
    echo "  For the first deploy, set env.disableRegistration to false in values.yaml." >&2
    exit 1
  fi
  echo "  Registered the first account (administrator)."

  login_code="$(login)"
  if [ "$login_code" != "200" ]; then
    echo "ERROR: login failed after registration with HTTP ${login_code}:" >&2
    cat "${TMP_DIR}/login.json" >&2
    echo >&2
    exit 1
  fi
fi

echo "  Enabling MCP for ${MEERKAT_ADMIN_USERNAME}..."
mcp_code="$(curl -sS -o "${TMP_DIR}/mcp.json" -w '%{http_code}' \
  -b "$COOKIE_JAR" \
  -X PATCH \
  -H 'Content-Type: application/json' \
  -d '{"mcp_enabled":true}' \
  "${BASE}/users/mcp")"

if [ "$mcp_code" != "200" ] || ! jq -e '.mcp_enabled == true' "${TMP_DIR}/mcp.json" >/dev/null 2>&1; then
  echo "ERROR: Meerkat did not confirm that MCP is enabled (HTTP ${mcp_code}):" >&2
  cat "${TMP_DIR}/mcp.json" >&2
  echo >&2
  exit 1
fi

if fnox get MEERKAT_MCP_TOKEN >/dev/null 2>&1; then
  echo "  homelab/meerkat/mcp-token already present: OK"
else
  echo "  Creating the opencode API token..."
  token_code="$(curl -sS -o "${TMP_DIR}/token.json" -w '%{http_code}' \
    -b "$COOKIE_JAR" \
    -X POST \
    -H 'Content-Type: application/json' \
    -d '{"name":"opencode"}' \
    "${BASE}/api-tokens")"
  if [ "$token_code" != "201" ]; then
    echo "ERROR: creating the API token failed with HTTP ${token_code}:" >&2
    cat "${TMP_DIR}/token.json" >&2
    echo >&2
    exit 1
  fi
  token="$(jq -r '.token // empty' "${TMP_DIR}/token.json")"
  if [ -z "$token" ]; then
    echo "ERROR: the API token response has no token value." >&2
    exit 1
  fi
  printf '%s' "$token" | fnox set MEERKAT_MCP_TOKEN \
    --provider gopass --key-name homelab/meerkat/mcp-token >/dev/null
  unset token
  echo "  Created and stored homelab/meerkat/mcp-token"
fi

fnox daemon clear 2>/dev/null || true

cleanup
trap - EXIT

echo ""
echo "=== Done ==="
echo "  UI:       https://crm.sklein.internal"
echo "  Account:  ${MEERKAT_ADMIN_USERNAME} <${MEERKAT_ADMIN_EMAIL}>"
echo "  MCP:      https://crm.sklein.internal/api/v1/mcp"
echo "  Token:    gopass show -o homelab/meerkat/mcp-token"
echo "  CardDAV:  https://crm.sklein.internal/carddav/"
echo "  Next:     set env.disableRegistration to true in values.yaml and deploy again."
