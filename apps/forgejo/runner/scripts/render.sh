#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

: "${NETBIRD_SETUP_KEY:?NETBIRD_SETUP_KEY is missing (run through fnox exec)}"
: "${HOMELAB_CA_CERT:?HOMELAB_CA_CERT is missing (run through fnox exec)}"

export NETBIRD_SETUP_KEY
export HOMELAB_CA_B64="$(base64 -w0 < "$HOMELAB_CA_CERT")"

minijinja-cli -a none --env instance.yaml.j2 > instance.yaml

echo "Generated instance.yaml"
