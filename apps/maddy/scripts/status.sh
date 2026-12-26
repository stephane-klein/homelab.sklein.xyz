#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Read-only overview of the Maddy deployment: Helm release, pods, service,
# PVC, certificate, Traefik TCP route, accounts, DNS records, TLS handshakes
# and recent logs. It changes nothing.

NS="mail"
DOMAIN="mail.stephane-klein.info"
IMAP_HOST="mail.sklein.internal"
EXPECTED_A="176.142.86.141"
EXPECTED_MX="10 mail.stephane-klein.info."

echo "=== Maddy status ==="
echo

if ! kubectl get namespace "$NS" >/dev/null 2>&1; then
  echo "Namespace $NS not found: Maddy is not deployed."
  echo "Run: mise run //apps/maddy:deploy"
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
for secret in mail-tls mail-internal-tls; do
  if kubectl -n "$NS" get secret "$secret" >/dev/null 2>&1; then
    echo "  secret $secret: present"
  else
    echo "  secret $secret: missing"
  fi
done
echo

echo "--- Traefik TCP route ---"
kubectl -n "$NS" get ingressroutetcp 2>/dev/null || true
echo

echo "--- Maddy accounts ---"
kubectl -n "$NS" exec deploy/maddy -- maddy -config /data/maddy.conf creds list 2>/dev/null || true
kubectl -n "$NS" exec deploy/maddy -- maddy -config /data/maddy.conf imap-acct list 2>/dev/null || true
echo

echo "--- DNS ---"
if command -v dig >/dev/null; then
  A="$(dig +short @1.1.1.1 A "$DOMAIN" | head -1)"
  MX="$(dig +short @1.1.1.1 MX "$DOMAIN" | head -1)"
  LOCAL_IMAP_A="$(dig +short A "$IMAP_HOST" | head -1)"
  if [ "$A" = "$EXPECTED_A" ]; then
    echo "  public A $DOMAIN -> $A: OK"
  else
    echo "  public A $DOMAIN -> ${A:-none} (expected $EXPECTED_A)"
  fi
  if [ "$MX" = "$EXPECTED_MX" ]; then
    echo "  public MX $DOMAIN -> $MX: OK"
  else
    echo "  public MX $DOMAIN -> ${MX:-none} (expected $EXPECTED_MX)"
  fi
  echo "  local resolver A $IMAP_HOST -> ${LOCAL_IMAP_A:-none} (expected 100.91.106.71 over Netbird)"
else
  echo "  (dig not installed, skipping)"
fi
echo

echo "--- Public SMTP STARTTLS (from the LAN; hairpin NAT may not work) ---"
if command -v openssl >/dev/null; then
  timeout 5 openssl s_client -starttls smtp -connect "$EXPECTED_A:25" \
    -servername "$DOMAIN" -brief </dev/null 2>&1 | head -8 || true
else
  echo "  (openssl not installed, skipping)"
fi
echo

echo "--- Internal IMAP ingress on port 443 (Netbird DNS) ---"
if command -v openssl >/dev/null; then
  if [ -f ../../certs/ca/ca.crt ]; then
    timeout 5 openssl s_client -CAfile ../../certs/ca/ca.crt \
      -connect "$IMAP_HOST:443" -servername "$IMAP_HOST" -brief </dev/null 2>&1 | head -8 || true
  else
    timeout 5 openssl s_client -connect "$IMAP_HOST:443" \
      -servername "$IMAP_HOST" -brief </dev/null 2>&1 | head -8 || true
  fi
else
  echo "  (openssl not installed, skipping)"
fi
echo

echo "--- Recent logs ---"
kubectl -n "$NS" logs deploy/maddy --tail=20 2>/dev/null || true
echo

echo "=== Done ==="
