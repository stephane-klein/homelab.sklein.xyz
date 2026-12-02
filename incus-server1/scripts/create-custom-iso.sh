#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

mkdir -p images/

tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

coreos-installer download \
    -s stable \
    -a x86_64 \
    -p metal \
    -f iso \
    -d \
    -C "$tmpdir"

mv "$tmpdir"/* images/fedora-coreos-live-iso.x86_64.iso

: "${INCUS_SERVER1_STEPHANE_PASSWORD:?INCUS_SERVER1_STEPHANE_PASSWORD is missing (run through fnox exec)}"
: "${INCUS_SERVER1_WIFI_PSK:?INCUS_SERVER1_WIFI_PSK is missing (run through fnox exec)}"
: "${INCUS_SERVER1_INCUS_CLIENT_CERT:?INCUS_SERVER1_INCUS_CLIENT_CERT is missing (run through fnox exec)}"

export INCUS_SERVER1_NETBIRD_SETUP_KEY="$(tofu -chdir=.. output -raw setup_key_incus_server1)"
: "${INCUS_SERVER1_NETBIRD_SETUP_KEY:?setup_key_incus_server1 is empty (check the OpenTofu state)}"
export INCUS_SERVER1_STEPHANE_PASSWORD_HASH="$(echo "${INCUS_SERVER1_STEPHANE_PASSWORD}" | mkpasswd --method=yescrypt -s)"

# The node_exporter installer is the same file used by
# `mise run //incus-server1:install-node-exporter` on a live host. The template
# injects it with a 10-space indent to fit the YAML block scalar.
export INCUS_SERVER1_NODE_EXPORTER_INSTALLER="$(cat scripts/install-node-exporter.sh)"

# Indent every PEM line after the first one by 14 spaces to match the
# `certificate: |` block indentation in coreos-custom-iso-config.bu.tmpl.
export INCUS_SERVER1_INCUS_CLIENT_CERT="$(printf '%s' "$INCUS_SERVER1_INCUS_CLIENT_CERT" | sed '1!s/^/              /')"

minijinja-cli -a none --env coreos-custom-iso-config.bu.tmpl > coreos-custom-iso-config.bu
minijinja-cli -a none --env wifi-home.nmconnection.j2 > wifi-home.nmconnection
butane coreos-custom-iso-config.bu > coreos-custom-iso-config.ign

rm -f images/fedora-coreos-for-incus-server1.iso

coreos-installer iso customize \
    --pre-install pre-install/run-wipefs.sh \
    --dest-ignition coreos-custom-iso-config.ign \
    --network-keyfile wifi-home.nmconnection \
    --dest-console ttyS0,115200n8 \
    --dest-console tty0 \
    --dest-device /dev/nvme0n1 \
    --live-karg-append "vconsole.keymap=fr-bepo locale.LANG=fr_FR.UTF-8" \
    -o images/fedora-coreos-for-incus-server1.iso \
    images/fedora-coreos-live-iso.x86_64.iso

cat << 'EOF'
CoreOS custom ISO built in: images/fedora-coreos-for-incus-server1.iso

Execute:

$ mise run //incus-server1:write-to-usb

to write the ISO image to a USB key
EOF
