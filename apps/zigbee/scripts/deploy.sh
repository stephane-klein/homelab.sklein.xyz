#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="zigbee"

echo "=== Deploying Mosquitto + Zigbee2MQTT via Helmfile ==="

kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null

helmfile -f helmfile.yaml apply

echo ""
echo "=== Deploying MQTT → VictoriaMetrics bridge ==="

kubectl create configmap mqtt-bridge -n "$NAMESPACE" \
  --from-file=bridge.py=mqtt-bridge/bridge.py \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null

kubectl apply -n "$NAMESPACE" -f mqtt-bridge/deployment.yaml

echo ""
echo "  Waiting for Zigbee2MQTT to be ready..."
kubectl rollout status statefulset/zigbee2mqtt \
  -n "$NAMESPACE" --timeout=120s > /dev/null

echo "  Waiting for Mosquitto to be ready..."
kubectl rollout status deployment/mosquitto \
  -n "$NAMESPACE" --timeout=120s > /dev/null

echo ""
echo "=== Done ==="
echo "  Mosquitto : mosquitto.zigbee.svc.cluster.local:1883"
echo "  Zigbee2MQTT UI : https://zigbee2mqtt.sklein.internal"
echo "  Bridge : mqtt-bridge deployment in namespace $NAMESPACE"
