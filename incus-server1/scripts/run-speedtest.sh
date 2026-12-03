#!/usr/bin/env bash
set -euo pipefail

# Run the speed test on incus-server1 now, outside its weekly schedule.
# The test transfers about 700 MB and takes under a minute.
#
# Usage:
#   mise run //incus-server1:speedtest

cd "$(dirname "$0")/../"

HOST="${INCUS_SERVER1_HOST:-stephane@incus-server1.homelab.stephane-klein.info}"

echo "=== Running the speed test on ${HOST} ==="

ssh "${HOST}" 'sudo systemctl start speedtest-metrics.service &&
  sudo grep "^homelab_speedtest_" /var/lib/node_exporter/textfile/homelab_speedtest.prom'

echo ""
echo "=== Done ==="
