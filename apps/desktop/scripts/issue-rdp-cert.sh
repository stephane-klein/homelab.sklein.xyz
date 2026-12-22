#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

: "${HOMELAB_CA_CERT:?HOMELAB_CA_CERT is missing (run through fnox exec)}"
: "${HOMELAB_CA_KEY:?HOMELAB_CA_KEY is missing (run through fnox exec)}"

HOSTNAME="desktop1.homelab.stephane-klein.info"
CERT="rdp-cert.pem"
KEY="rdp-key.pem"
DAYS=825

if [ -f "$CERT" ] && [ -f "$KEY" ] \
   && openssl x509 -checkend $((30 * 86400)) -noout -in "$CERT" >/dev/null 2>&1 \
   && openssl x509 -noout -in "$CERT" -ext subjectAltName | grep -q "DNS:$HOSTNAME"; then
    echo "RDP certificate already valid for $HOSTNAME"
    exit 0
fi

echo "Issuing an RDP certificate for $HOSTNAME from the homelab CA"

csr=$(mktemp)
ext=$(mktemp)
trap 'rm -f "$csr" "$ext"' EXIT

# FreeRDP reads a traditional RSA PEM private key. OpenSSL 3 writes PKCS#8
# keys by default, so ask for the traditional format.
openssl genrsa -traditional -out "$KEY" 2048 2>/dev/null
openssl req -new -key "$KEY" -out "$csr" \
    -subj "/CN=$HOSTNAME" 2>/dev/null

cat >"$ext" <<EOF
subjectAltName = DNS:$HOSTNAME
basicConstraints = CA:FALSE
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
EOF

openssl x509 -req -in "$csr" -CA "$HOMELAB_CA_CERT" -CAkey "$HOMELAB_CA_KEY" \
    -CAcreateserial -out "$CERT" -days "$DAYS" -sha256 -extfile "$ext" 2>/dev/null

chmod 600 "$KEY"
echo "Issued $CERT"
