#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="authelia"
USERS_FILE="users.yml"

echo "=== Deploying Authelia ==="

: "${AUTHELIA_OIDC_HMAC_SECRET:?AUTHELIA_OIDC_HMAC_SECRET is missing (run through fnox exec)}"
: "${AUTHELIA_JWKS_PRIVATE_KEY:?AUTHELIA_JWKS_PRIVATE_KEY is missing (run through fnox exec)}"
: "${AUTHELIA_SMTP_PASSWORD:?AUTHELIA_SMTP_PASSWORD is missing (run through fnox exec)}"

echo "  Ensuring namespace..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null

if [ -f "$USERS_FILE" ]; then
  echo "  Using existing users file: $USERS_FILE"
else
  echo "  $USERS_FILE not found, generating from AUTHELIA_PASSWORD..."
  : "${AUTHELIA_PASSWORD:?AUTHELIA_PASSWORD is missing (run through fnox exec)}"

  echo "  Hashing password with Argon2..."
  if command -v podman &>/dev/null; then
    runner="podman"
  elif command -v docker &>/dev/null; then
    runner="docker"
  else
    echo "  ERROR: Neither podman nor docker found"
    exit 1
  fi

  $runner pull authelia/authelia:4.38 > /dev/null 2>&1 || true
  output=$($runner run --rm authelia/authelia:4.38 authelia crypto hash generate \
    --password "$AUTHELIA_PASSWORD" 2>&1)
  hash=$(echo "$output" | sed -n 's/^\(Password hash\|Digest\): //p')
  if [ -z "$hash" ]; then
    echo "  ERROR: Failed to generate password hash."
    exit 1
  fi

  cat > "$USERS_FILE" <<USERS_EOF
users:
  stephane:
    disabled: false
    displayname: "Stephane Klein"
    password: "$hash"
    email: contact@stephane-klein.info
    groups:
      - admins
    given_name: "Stephane"
    family_name: "Klein"
    gender: male
    locale: fr-FR
    zoneinfo: Europe/Paris
USERS_EOF
  echo "  Generated $USERS_FILE (gitignored)"
fi

echo "  Creating users ConfigMap..."
kubectl create configmap authelia-users \
  --namespace "$NAMESPACE" --dry-run=client -o yaml \
  --from-file=users.yml="$USERS_FILE" | kubectl apply -f - > /dev/null

echo "  Preparing OIDC JWKS private key..."
JWKS_TMP=$(mktemp)
trap 'rm -f "$JWKS_TMP"' EXIT
chmod 600 "$JWKS_TMP"
# Gopass currently stores the PEM value directly. Accept a base64-encoded
# value as well, so either format works.
if [[ "$AUTHELIA_JWKS_PRIVATE_KEY" == *"-----BEGIN"* ]]; then
  printf '%s\n' "$AUTHELIA_JWKS_PRIVATE_KEY" > "$JWKS_TMP"
else
  printf '%s' "$AUTHELIA_JWKS_PRIVATE_KEY" | base64 -d > "$JWKS_TMP"
fi
if ! grep -q "BEGIN .*PRIVATE KEY" "$JWKS_TMP"; then
  echo "  ERROR: AUTHELIA_JWKS_PRIVATE_KEY is neither a PEM key nor base64-encoded PEM."
  exit 1
fi

secret_changed=0
if kubectl -n "$NAMESPACE" get secret authelia-oidc >/dev/null 2>&1; then
  current_hmac_b64="$(kubectl -n "$NAMESPACE" get secret authelia-oidc \
    -o jsonpath='{.data.hmac-secret}' 2>/dev/null || true)"
  current_jwks_b64="$(kubectl -n "$NAMESPACE" get secret authelia-oidc \
    -o jsonpath='{.data.jwks\.pem}' 2>/dev/null || true)"
  desired_hmac_b64="$(printf '%s' "$AUTHELIA_OIDC_HMAC_SECRET" | base64 -w0)"
  desired_jwks_b64="$(base64 -w0 < "$JWKS_TMP")"
  if [ "$current_hmac_b64" != "$desired_hmac_b64" ] || [ "$current_jwks_b64" != "$desired_jwks_b64" ]; then
    secret_changed=1
  fi
fi

echo "  Creating OIDC Secret..."
kubectl create secret generic authelia-oidc \
  --namespace "$NAMESPACE" --dry-run=client -o yaml \
  --from-literal=hmac-secret="$AUTHELIA_OIDC_HMAC_SECRET" \
  --from-file=jwks.pem="$JWKS_TMP" | kubectl apply -f - > /dev/null

smtp_secret_changed=0
if kubectl -n "$NAMESPACE" get secret authelia-smtp >/dev/null 2>&1; then
  current_smtp_b64="$(kubectl -n "$NAMESPACE" get secret authelia-smtp \
    -o jsonpath='{.data.password}' 2>/dev/null || true)"
  desired_smtp_b64="$(printf '%s' "$AUTHELIA_SMTP_PASSWORD" | base64 -w0)"
  if [ "$current_smtp_b64" != "$desired_smtp_b64" ]; then
    smtp_secret_changed=1
  fi
fi

echo "  Creating SMTP Secret..."
kubectl create secret generic authelia-smtp \
  --namespace "$NAMESPACE" --dry-run=client -o yaml \
  --from-literal=password="$AUTHELIA_SMTP_PASSWORD" | kubectl apply -f - > /dev/null

echo "  Applying Helmfile..."
# The Authelia chart uses a values schema with external $ref entries. Helm
# cannot resolve them, so skip schema validation for the diff and the upgrade.
helmfile -f helmfile.yaml apply --skip-schema-validation --diff-args='--skip-schema-validation'

if [ "$secret_changed" -eq 1 ] || [ "$smtp_secret_changed" -eq 1 ]; then
  echo "  Restarting Authelia to load the updated secrets..."
  kubectl rollout restart deployment/authelia -n "$NAMESPACE" > /dev/null
fi

echo "  Waiting for Authelia to be ready..."
kubectl rollout status deployment/authelia -n "$NAMESPACE" --timeout=180s > /dev/null

echo "  Applying Traefik ForwardAuth Middleware..."
kubectl apply -f traefik/middleware.yaml > /dev/null

echo ""
echo "=== Done ==="
echo "  https://auth.sklein.internal"
echo ""
echo "  Users file: $USERS_FILE (edit and run 'mise run //apps/authelia:push-config')"
echo "  To protect an app, add this annotation to its Ingress:"
echo "    traefik.ingress.kubernetes.io/router.middlewares: traefik-forwardauth-authelia@kubernetescrd"
