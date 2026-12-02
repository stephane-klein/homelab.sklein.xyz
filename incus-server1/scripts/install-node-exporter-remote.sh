#!/usr/bin/env bash
set -euo pipefail

# Push the node_exporter installer to incus-server1 and run it there.
# Idempotent: the installer skips the download when the binary already exists.
#
# Usage:
#   mise run //incus-server1:install-node-exporter
#
# Override the target with INCUS_SERVER1_HOST if needed.

cd "$(dirname "$0")/../"

HOST="${INCUS_SERVER1_HOST:-stephane@incus-server1.homelab.stephane-klein.info}"

echo "=== Installing node_exporter on ${HOST} ==="

scp -q scripts/install-node-exporter.sh "${HOST}:/tmp/install-node-exporter.sh"

ssh "${HOST}" 'sudo install -m 0755 /tmp/install-node-exporter.sh /usr/local/sbin/install-node-exporter.sh &&
  sudo /usr/local/sbin/install-node-exporter.sh &&
  rm -f /tmp/install-node-exporter.sh'

echo ""
echo "=== Done ==="
echo "  Check: ssh ${HOST} 'curl -s localhost:9100/metrics | grep homelab_battery'"
