#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

echo "=== Destroying Authelia ==="

echo "  Removing Helm release..."
helmfile -f helmfile.yaml destroy

echo "  Deleting persistent volume claim..."
kubectl delete pvc authelia --namespace authelia --ignore-not-found > /dev/null 2>&1 || true

echo "  Deleting Traefik Middleware..."
kubectl delete middleware forwardauth-authelia --namespace traefik --ignore-not-found > /dev/null 2>&1 || true

echo "  Deleting ConfigMap and OIDC Secret..."
kubectl delete configmap authelia-users --namespace authelia --ignore-not-found > /dev/null 2>&1 || true
kubectl delete secret authelia-oidc --namespace authelia --ignore-not-found > /dev/null 2>&1 || true
kubectl delete secret authelia-smtp --namespace authelia --ignore-not-found > /dev/null 2>&1 || true

echo ""
echo "=== Authelia destroyed ==="
echo "  Namespace 'authelia' was kept (delete manually with: kubectl delete namespace authelia)"
