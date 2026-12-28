#!/usr/bin/env bash
set -euo pipefail

# Read-only overview of the production deployment. It changes nothing.

NS="notes-prod"
HOST="notes.sklein.xyz"
URL="https://notes.sklein.xyz"
ALIAS="notes.ipv6.ingress.homelab.public.stephane-klein.info"
PUBLIC_IPV4="176.142.86.141"
PUBLIC_IPV6="2001:861:8b91:6620::1000"

echo "=== production Notes status ==="
echo

if ! kubectl get namespace "$NS" > /dev/null 2>&1; then
  echo "Namespace $NS not found: production is not deployed on k3s."
  echo "Run: mise run //apps/notes.sklein.xyz/prod:deploy"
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

echo "--- DNS ---"
if command -v dig > /dev/null; then
  CNAME="$(dig +short CNAME "$HOST" | head -1)"
  A="$(dig +short A "$HOST" | head -1)"
  AAAA="$(dig +short AAAA "$HOST" | head -1)"
  ALIAS_A="$(dig +short A "$ALIAS" | head -1)"
  ALIAS_AAAA="$(dig +short AAAA "$ALIAS" | head -1)"
  echo "  $HOST CNAME: ${CNAME:-none} (expected $ALIAS after cutover)"
  echo "  $HOST A: ${A:-none}, AAAA: ${AAAA:-none}"
  echo "  $ALIAS A: ${ALIAS_A:-none} (expected $PUBLIC_IPV4)"
  echo "  $ALIAS AAAA: ${ALIAS_AAAA:-none} (expected $PUBLIC_IPV6)"
else
  echo "  (dig not installed, skipping)"
fi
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

echo "--- Public URL (follows current DNS) ---"
CODE="$(curl -sS -L -o /dev/null -m 15 -w '%{http_code}' "$URL/" 2>/dev/null || true)"
echo "  $URL/ -> ${CODE:-000} (expected 200 after redirect)"
echo

echo "--- Direct ingress test via $PUBLIC_IPV4 ---"
DIRECT_CODE="$(curl -sS -L --resolve "$HOST:443:$PUBLIC_IPV4" -o /dev/null -m 15 -w '%{http_code}' "https://$HOST/" 2>/dev/null || true)"
echo "  $URL/ via $PUBLIC_IPV4 -> ${DIRECT_CODE:-000} (expected 200 after redirect)"
echo

echo "=== Done ==="
