#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

: "${NETBIRD_SETUP_KEY:?NETBIRD_SETUP_KEY is missing (run through fnox exec)}"
: "${HOMELAB_CA_CERT:?HOMELAB_CA_CERT is missing (run through fnox exec)}"
: "${HOMELAB_CA_KEY:?HOMELAB_CA_KEY is missing (run through fnox exec)}"

export NETBIRD_SETUP_KEY

minijinja-cli -a none --env instance.yaml.j2 > instance.yaml
scripts/issue-rdp-cert.sh

echo "Generated instance.yaml and the RDP certificate"
