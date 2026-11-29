#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="crowdsec"

echo "=== Ensuring LAPI machine crowdsec-exporter ==="
: "${CROWDSEC_EXPORTER_MACHINE_PASSWORD:?CROWDSEC_EXPORTER_MACHINE_PASSWORD is missing (run mise run //apps/crowdsec:create-credentials)}"

MACHINE_PWD="$CROWDSEC_EXPORTER_MACHINE_PASSWORD"

echo "  Ensuring credentials secret..."
kubectl create secret generic crowdsec-exporter-credentials \
  -n "$NAMESPACE" \
  --from-literal=machine-id=crowdsec-exporter \
  --from-literal=machine-password="$MACHINE_PWD" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Deploying alerts exporter..."
kubectl apply -f alerts-exporter.yaml
kubectl -n "$NAMESPACE" rollout status deployment/crowdsec-alerts-exporter --timeout=180s > /dev/null

echo ""
echo "=== Done ==="
echo "  Exporter: crowdsec-alerts-exporter.crowdsec.svc:9300/metrics (scraped by vmagent)"
echo "  Grafana dashboard: 'CrowdSec blocked IPs'"