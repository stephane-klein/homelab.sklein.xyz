#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="crowdsec"

echo "=== Ensuring namespace $NAMESPACE ==="
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "=== Ensuring Helm post-renderer plugin (crowdsec-agent-register) ==="
if ! helm plugin list 2>/dev/null | grep -q "crowdsec-agent-register"; then
  helm plugin install helm-plugins/crowdsec-agent-register
fi

echo "=== Deploying CrowdSec (LAPI + agent) ==="
helmfile -f helmfile.yaml apply

echo "  Waiting for LAPI to be ready..."
kubectl wait --for=condition=Available deployment/crowdsec-lapi -n "$NAMESPACE" --timeout=180s > /dev/null

echo ""
echo "=== Setting up blocklist-import (external threat feeds) ==="

: "${CROWDSEC_BLOCKLIST_BOUNCER_KEY:?CROWDSEC_BLOCKLIST_BOUNCER_KEY is missing (run mise run //apps/crowdsec:create-credentials)}"
: "${CROWDSEC_BLOCKLIST_MACHINE_PASSWORD:?CROWDSEC_BLOCKLIST_MACHINE_PASSWORD is missing (run mise run //apps/crowdsec:create-credentials)}"

BOUNCER_KEY="$CROWDSEC_BLOCKLIST_BOUNCER_KEY"
MACHINE_PWD="$CROWDSEC_BLOCKLIST_MACHINE_PASSWORD"

echo "  Ensuring credentials secret..."
kubectl create secret generic blocklist-import-credentials \
  -n "$NAMESPACE" \
  --from-literal=lapi-key="$BOUNCER_KEY" \
  --from-literal=machine-password="$MACHINE_PWD" \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo "  Deploying blocklist-import CronJob (every 6h, purge before import)..."
kubectl apply -f blocklist-import.yaml

echo ""
echo "=== Deploying alerts exporter (Grafana 'CrowdSec blocked IPs') ==="
"$(dirname "$0")/deploy-crowdsec-alerts-exporter.sh"

echo ""
echo "=== Done ==="
echo "  CrowdSec LAPI + agent deployed in namespace $NAMESPACE"
echo "  blocklist-import CronJob deployed (external threat feeds, every 6h)"
echo ""
if [ -n "${CROWDSEC_BOUNCER_KEY:-}" ]; then
  echo "  Traefik bouncer key available: OK"
  echo "  You can now deploy the public Traefik with the bouncer plugin:"
  echo "    mise run deploy-traefik-public"
else
  echo "  Traefik bouncer key NOT found. Run:"
  echo "    mise run //apps/crowdsec:create-credentials"
fi