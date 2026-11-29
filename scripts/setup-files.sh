#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Materialize the local files that some tools still expect on disk.
# `HOMELAB_CA_CERT` and `HOMELAB_CA_KEY` are `as_file` secrets: fnox gives us
# private temporary paths, and deletes them when this command exits.

: "${HOMELAB_CA_CERT:?HOMELAB_CA_CERT is missing (run through fnox exec)}"
: "${HOMELAB_CA_KEY:?HOMELAB_CA_KEY is missing (run through fnox exec)}"

umask 077
mkdir -p certs/ca

cat "$HOMELAB_CA_CERT" > certs/ca/ca.crt
cat "$HOMELAB_CA_KEY" > certs/ca/ca.key

echo "  certs/ca/ca.crt written (0600)"
echo "  certs/ca/ca.key written (0600)"
