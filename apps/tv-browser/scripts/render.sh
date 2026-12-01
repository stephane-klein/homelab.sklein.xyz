#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

: "${TV_TOKEN:?TV_TOKEN is missing (run through fnox exec)}"
: "${TV_IP_TOKEN:?TV_IP_TOKEN is missing (run through fnox exec)}"
: "${NETBIRD_SETUP_KEY:?NETBIRD_SETUP_KEY is missing (run through fnox exec)}"
: "${WAYVNC_PASSWORD:?WAYVNC_PASSWORD is missing (run through fnox exec)}"

export TV_TOKEN TV_IP_TOKEN NETBIRD_SETUP_KEY

minijinja-cli -a none --env instance.yaml.j2 > instance.yaml
minijinja-cli -a none --env files/wayvnc.conf.j2 > wayvnc.conf
printf '%s\n' "$TV_IP_TOKEN" > ip-token

echo "Generated instance.yaml, wayvnc.conf and ip-token"
