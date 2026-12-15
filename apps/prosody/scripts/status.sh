#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Read-only overview of the Prosody XMPP deployment: Helm release, pods,
# service, PVC, certificate, Traefik TCP route, Prosody checks, DNS records,
# public TLS handshake and recent logs. It changes nothing.

NS="xmpp"
DOMAIN="xmpp.stephane-klein.info"
EXPECTED_A="176.142.86.141"
EXPECTED_AAAA="2001:861:8b91:6620::1000"
EXPECTED_SRV="0 5 443 xmpp.stephane-klein.info."

echo "=== Prosody XMPP status ==="
echo

if ! kubectl get namespace "$NS" >/dev/null 2>&1; then
  echo "Namespace $NS not found: Prosody is not deployed."
  echo "Run: mise run //apps/prosody:deploy"
  exit 1
fi

echo "--- Releases ---"
helm list -n "$NS" 2>/dev/null || true
echo

echo "--- Pods ---"
kubectl -n "$NS" get pods -o wide 2>/dev/null || true
echo

echo "--- Service and volume ---"
kubectl -n "$NS" get service,pvc 2>/dev/null || true
echo

echo "--- Certificate ---"
kubectl -n "$NS" get certificate 2>/dev/null \
  -o custom-columns='NAME:.metadata.name,READY:.status.conditions[?(@.type=="Ready")].status,EXPIRES:.status.notAfter' \
  || true
if kubectl -n "$NS" get secret xmpp-tls >/dev/null 2>&1; then
  echo "  secret xmpp-tls: present"
else
  echo "  secret xmpp-tls: missing"
fi
echo

echo "--- Traefik TCP route ---"
kubectl -n "$NS" get ingressroutetcp 2>/dev/null || true
echo

echo "--- Prosody checks ---"
kubectl -n "$NS" exec deploy/prosody -c prosody -- prosodyctl check config 2>&1 || true
kubectl -n "$NS" exec deploy/prosody -c prosody -- prosodyctl check certs 2>&1 || true
echo

echo "--- DNS ---"
if command -v dig >/dev/null; then
  A="$(dig +short A "$DOMAIN" | head -1)"
  AAAA="$(dig +short AAAA "$DOMAIN" | head -1)"
  SRV="$(dig +short SRV "_xmpps-client._tcp.$DOMAIN" | head -1)"
  if [ "$A" = "$EXPECTED_A" ]; then
    echo "  A $DOMAIN -> $A: OK"
  else
    echo "  A $DOMAIN -> ${A:-none} (expected $EXPECTED_A)"
  fi
  if [ "$AAAA" = "$EXPECTED_AAAA" ]; then
    echo "  AAAA $DOMAIN -> $AAAA: OK"
  else
    echo "  AAAA $DOMAIN -> ${AAAA:-none} (expected $EXPECTED_AAAA)"
  fi
  if [ "$SRV" = "$EXPECTED_SRV" ]; then
    echo "  SRV _xmpps-client._tcp.$DOMAIN -> $SRV: OK"
  else
    echo "  SRV _xmpps-client._tcp.$DOMAIN -> ${SRV:-none} (expected $EXPECTED_SRV)"
  fi
else
  echo "  (dig not installed, skipping)"
fi
echo

echo "--- Public TLS handshake ---"
if command -v openssl >/dev/null; then
  timeout 5 openssl s_client -connect "$DOMAIN:443" -servername "$DOMAIN" -brief </dev/null 2>&1 | head -8 || true
else
  echo "  (openssl not installed, skipping)"
fi
echo

echo "--- Recent logs ---"
kubectl -n "$NS" logs deploy/prosody -c prosody --tail=20 2>/dev/null || true
echo

echo "=== Done ==="
