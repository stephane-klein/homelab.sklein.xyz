#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="rustrak"
LOCAL_PORT="${RUSTRAK_PORT_FORWARD_PORT:-18080}"

echo "=== Deploying Rustrak (SQLite, no backup) ==="

: "${RUSTRAK_SESSION_SECRET_KEY:?RUSTRAK_SESSION_SECRET_KEY is missing (run through fnox exec)}"
: "${RUSTRAK_CREATE_SUPERUSER:?RUSTRAK_CREATE_SUPERUSER is missing (run through fnox exec)}"
: "${RUSTRAK_DEPLOY_TOKEN:?RUSTRAK_DEPLOY_TOKEN is missing (run through fnox exec)}"
: "${RUSTRAK_MCP_TOKEN:?RUSTRAK_MCP_TOKEN is missing (run through fnox exec)}"

if [ "${#RUSTRAK_SESSION_SECRET_KEY}" -lt 64 ]; then
  echo "ERROR: RUSTRAK_SESSION_SECRET_KEY must be at least 64 characters (got ${#RUSTRAK_SESSION_SECRET_KEY})." >&2
  exit 1
fi

case "$RUSTRAK_CREATE_SUPERUSER" in
  *:*) ;;
  *)
    echo "ERROR: RUSTRAK_CREATE_SUPERUSER must use the email:password format." >&2
    exit 1
    ;;
esac

for variable in RUSTRAK_DEPLOY_TOKEN RUSTRAK_MCP_TOKEN; do
  value="${!variable}"
  if ! [[ "$value" =~ ^[0-9a-f]{40}$ ]]; then
    echo "ERROR: $variable must be 40 lowercase hexadecimal characters." >&2
    exit 1
  fi
done

echo "  Checking for Keel image drift..."
"$(git rev-parse --show-toplevel)/scripts/check-keel-image-drift.py" --helmfile helmfile.yaml

echo "  Ensuring namespace and secrets..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null
kubectl create secret generic rustrak-secret \
  -n "$NAMESPACE" \
  --from-literal=session-secret-key="$RUSTRAK_SESSION_SECRET_KEY" \
  --from-literal=create-superuser="$RUSTRAK_CREATE_SUPERUSER" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null
kubectl create secret generic rustrak-bootstrap-tokens \
  -n "$NAMESPACE" \
  --from-literal=deploy-token="$RUSTRAK_DEPLOY_TOKEN" \
  --from-literal=mcp-token="$RUSTRAK_MCP_TOKEN" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

deployment_existed=0
if kubectl get deployment rustrak -n "$NAMESPACE" >/dev/null 2>&1; then
  deployment_existed=1
fi

echo "  Applying Helmfile..."
helmfile -f helmfile.yaml apply

if [ "$deployment_existed" -eq 1 ]; then
  # The bootstrap tokens and the superuser secret are not part of the Helm
  # release. Restart the pod so Rustrak reads their current values.
  echo "  Restarting Rustrak to load the current secrets..."
  kubectl rollout restart deployment/rustrak -n "$NAMESPACE" > /dev/null
fi

echo "  Waiting for Rustrak to be ready (migrations run at startup)..."
kubectl rollout status deployment/rustrak -n "$NAMESPACE" --timeout=600s

echo "  Enabling the MCP server through the API..."

kubectl -n "$NAMESPACE" port-forward svc/rustrak "${LOCAL_PORT}:8080" >/dev/null 2>&1 &
pf_pid=$!
cleanup() {
  kill "$pf_pid" 2>/dev/null || true
  wait "$pf_pid" 2>/dev/null || true
}
trap cleanup EXIT

port_forward_ready=0
for _ in $(seq 1 30); do
  if ! kill -0 "$pf_pid" 2>/dev/null; then
    break
  fi
  if curl -fsS "http://127.0.0.1:${LOCAL_PORT}/health/ready" >/dev/null 2>&1; then
    port_forward_ready=1
    break
  fi
  sleep 1
done

if [ "$port_forward_ready" -ne 1 ]; then
  echo "ERROR: the Rustrak port-forward on 127.0.0.1:${LOCAL_PORT} did not become ready." >&2
  exit 1
fi

mcp_status="$(curl -fsS -X PUT \
  -H "Authorization: Bearer ${RUSTRAK_DEPLOY_TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{"enabled":true}' \
  "http://127.0.0.1:${LOCAL_PORT}/api/settings/mcp")"

if ! printf '%s' "$mcp_status" | jq -e '.enabled == true' >/dev/null; then
  echo "ERROR: Rustrak did not confirm that MCP is enabled: $mcp_status" >&2
  exit 1
fi

cleanup
trap - EXIT

echo ""
echo "=== Done ==="
echo "  UI: https://rustrak.sklein.internal"
echo "  Admin: ${RUSTRAK_ADMIN_EMAIL:-see mise.toml [env]} (password: gopass show homelab/rustrak/create-superuser)"
echo "  MCP: https://rustrak.sklein.internal/mcp (token: gopass show -o homelab/rustrak/mcp-token)"
echo "  Storage: SQLite on the rustrak-data PVC, no backup"
