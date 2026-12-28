#!/usr/bin/env bash
set -euo pipefail

# Read-only overview of the staging deployment. It changes nothing.

NS="notes-staging"
URL="https://staging.notes.sklein.internal"

echo "=== staging Notes status ==="
echo

if ! kubectl get namespace "$NS" > /dev/null 2>&1; then
  echo "Namespace $NS not found: staging is not deployed."
  echo "Run: mise run //apps/notes.sklein.xyz/staging:deploy"
  exit 1
fi

echo "--- Releases ---"
helm list -n "$NS" 2>/dev/null || true
echo

echo "--- Pods ---"
kubectl -n "$NS" get pods -o wide 2>/dev/null || true
echo

echo "--- Volumes ---"
kubectl -n "$NS" get pvc 2>/dev/null || true
echo

echo "--- Ingress ---"
kubectl -n "$NS" get ingress 2>/dev/null || true
echo

echo "--- TLS certificate ---"
kubectl -n "$NS" get certificate 2>/dev/null \
  -o custom-columns='NAME:.metadata.name,READY:.status.conditions[?(@.type=="Ready")].status,EXPIRES:.status.notAfter' \
  || true
echo

echo "--- Elasticsearch ---"
if kubectl -n "$NS" get deployment elasticsearch > /dev/null 2>&1; then
  kubectl -n "$NS" exec deploy/elasticsearch -- \
    curl -fsS "http://127.0.0.1:9200/_cluster/health?pretty" 2>/dev/null \
    || echo "  (cannot read the Elasticsearch cluster health)"
  echo
  echo -n "  documents in notes index: "
  kubectl -n "$NS" exec deploy/elasticsearch -- \
    curl -fsS "http://127.0.0.1:9200/notes/_count" 2>/dev/null \
    || echo "  (notes index missing)"
  echo
else
  echo "  (Elasticsearch deployment not found)"
fi
echo

echo "--- URL ---"
CODE="$(curl -sk -o /dev/null -m 10 -w '%{http_code}' "$URL/" 2>/dev/null || true)"
echo "  $URL/ -> ${CODE:-000} (expected 200, or 302/307 through Authelia)"
echo

echo "=== Done ==="
