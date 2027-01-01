#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="trivy-system"

echo "=== Deploying Trivy Operator ==="

echo "  Ensuring namespace..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Applying Helmfile..."
helmfile -f helmfile.yaml apply

echo "  Waiting for Trivy Operator to be ready..."
kubectl rollout status deployment/trivy-operator \
  -n "$NAMESPACE" --timeout=180s

echo ""
echo "=== Done ==="
echo "  Metrics: trivy-operator.trivy-system.svc:80/metrics"
echo "  Reports: kubectl get vulnerabilityreports.aquasecurity.github.io -A"
