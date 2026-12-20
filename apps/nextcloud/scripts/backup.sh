#!/usr/bin/env bash
set -euo pipefail

echo "=== Triggering immediate backup for nextcloud-cluster ==="

kubectl cnpg backup nextcloud-cluster -n nextcloud

echo ""
echo "  Watch: kubectl get backup -n nextcloud -w"
