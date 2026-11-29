#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Create the CrowdSec credentials that the deploy scripts consume.
# Run this once before the first `deploy`. It is idempotent.
#
# The LAPI must be reachable, so the script applies the Helmfile first. The
# normal deploy also applies the Helmfile; running it twice is harmless.

NAMESPACE="crowdsec"
LAPI="deploy/crowdsec-lapi"

BI_KEY_PATH="homelab/crowdsec/blocklist-import/bouncer-key"
BI_PWD_PATH="homelab/crowdsec/blocklist-import/machine-password"
EXP_PWD_PATH="homelab/crowdsec/alerts-exporter/machine-password"
BOUNCER_PATH="homelab/crowdsec/bouncer-key"

echo "=== Creating CrowdSec credentials ==="

if ! helm plugin list 2>/dev/null | grep -q "crowdsec-agent-register"; then
  helm plugin install helm-plugins/crowdsec-agent-register
fi

echo "  Ensuring the LAPI is deployed..."
helmfile -f helmfile.yaml apply
kubectl wait --for=condition=Available deployment/crowdsec-lapi -n "$NAMESPACE" --timeout=180s > /dev/null

if ! BI_KEY="$(fnox get CROWDSEC_BLOCKLIST_BOUNCER_KEY 2>/dev/null)" \
  || ! fnox get CROWDSEC_BLOCKLIST_MACHINE_PASSWORD >/dev/null 2>&1; then
  echo "  Registering blocklist machine and bouncer..."
  BI_MACHINE_PASSWORD="$(openssl rand -hex 24)"
  kubectl -n "$NAMESPACE" exec "$LAPI" -- cscli machines add blocklist-import --password "$BI_MACHINE_PASSWORD" --force
  kubectl -n "$NAMESPACE" exec "$LAPI" -- cscli bouncers delete blocklist-import 2>/dev/null || true
  BI_KEY="$(kubectl -n "$NAMESPACE" exec "$LAPI" -- cscli bouncers add blocklist-import -o raw)"
  printf '%s' "$BI_KEY" | fnox set CROWDSEC_BLOCKLIST_BOUNCER_KEY --provider gopass --key-name "$BI_KEY_PATH"
  printf '%s' "$BI_MACHINE_PASSWORD" | fnox set CROWDSEC_BLOCKLIST_MACHINE_PASSWORD --provider gopass --key-name "$BI_PWD_PATH"
else
  echo "  blocklist credentials already present: OK"
fi

if ! fnox get CROWDSEC_EXPORTER_MACHINE_PASSWORD >/dev/null 2>&1; then
  echo "  Registering alerts exporter machine..."
  EXP_MACHINE_PASSWORD="$(openssl rand -hex 24)"
  kubectl -n "$NAMESPACE" exec "$LAPI" -- cscli machines add crowdsec-exporter --password "$EXP_MACHINE_PASSWORD" --force
  printf '%s' "$EXP_MACHINE_PASSWORD" | fnox set CROWDSEC_EXPORTER_MACHINE_PASSWORD --provider gopass --key-name "$EXP_PWD_PATH"
else
  echo "  alerts exporter credentials already present: OK"
fi

if ! fnox get CROWDSEC_BOUNCER_KEY >/dev/null 2>&1; then
  echo "  Registering Traefik bouncer..."
  BOUNCER_KEY="$(kubectl -n "$NAMESPACE" exec "$LAPI" -- cscli bouncers add traefik-bouncer -o raw)"
  printf '%s' "$BOUNCER_KEY" | fnox set CROWDSEC_BOUNCER_KEY --provider gopass --key-name "$BOUNCER_PATH"
else
  echo "  Traefik bouncer key already present: OK"
fi

fnox daemon clear 2>/dev/null || true

echo ""
echo "=== Done ==="
echo "  Next: mise run //apps/crowdsec:deploy"
