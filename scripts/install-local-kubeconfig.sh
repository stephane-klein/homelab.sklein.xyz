#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

echo "=== Restoring kubeconfig from Gopass via fnox ==="
umask 077
fnox get K3S_KUBECONFIG > k3s.kubeconfig
echo "  k3s.kubeconfig restored (0600)"
