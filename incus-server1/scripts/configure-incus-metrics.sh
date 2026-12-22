#!/usr/bin/env bash
set -euo pipefail

# Enable the Incus Prometheus metrics endpoint on incus-server1.
# The endpoint listens on :9101 over HTTPS with authentication disabled.
# The installer for a fresh machine sets the same values in the preseed.
#
# Usage:
#   mise run //incus-server1:configure-incus-metrics
#
# Override the target with INCUS_SERVER1_HOST if needed.

HOST="${INCUS_SERVER1_HOST:-stephane@incus-server1.homelab.stephane-klein.info}"

echo "=== Configuring the Incus metrics endpoint on ${HOST} ==="

ssh "${HOST}" 'sudo incus config set core.metrics_address=":9101" &&
  sudo incus config set core.metrics_authentication="false" &&
  sudo incus config get core.metrics_address &&
  sudo incus config get core.metrics_authentication'

echo ""
echo "=== Done ==="
echo "  Check from the workstation: curl -sk https://100.91.222.52:9101/1.0/metrics | head"
