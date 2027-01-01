#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

echo "=== Destroying Trivy Operator (destructive) ==="

helmfile -f helmfile.yaml destroy

echo "=== Done ==="
echo "  The CRDs and VulnerabilityReport objects stay in the cluster."
echo "  Delete the CRDs by hand if they are no longer needed."
