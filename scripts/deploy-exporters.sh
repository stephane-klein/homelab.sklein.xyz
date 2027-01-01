#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

NAMESPACE="monitoring"

echo "=== Ensuring namespace $NAMESPACE ==="
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null

echo ""
echo "=== Deploying kube-state-metrics ==="
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update > /dev/null
helm upgrade --install kube-state-metrics prometheus-community/kube-state-metrics \
  --namespace "$NAMESPACE" --create-namespace \
  -f config/kube-state-metrics/values.yaml > /dev/null

echo "  Waiting for kube-state-metrics to be ready..."
kubectl wait --for=condition=Available deployment \
  -n "$NAMESPACE" kube-state-metrics \
  --timeout=120s > /dev/null

echo ""
echo "=== Deploying node-exporter ==="
helm upgrade --install node-exporter prometheus-community/prometheus-node-exporter \
  --namespace "$NAMESPACE" \
  -f config/node-exporter/values.yaml > /dev/null

echo ""
echo "=== Deploying process-exporter (per-process CPU/memory) ==="
kubectl apply -f config/process-exporter/process-exporter.yaml > /dev/null
kubectl rollout status daemonset/process-exporter -n "$NAMESPACE" --timeout=120s > /dev/null

echo ""
echo "=== Deploying blackbox-exporter ==="
helm upgrade --install blackbox prometheus-community/prometheus-blackbox-exporter \
  --namespace "$NAMESPACE" \
  -f config/blackbox/values.yaml > /dev/null

echo "  Waiting for blackbox-exporter to be ready..."
kubectl wait --for=condition=Available deployment \
  -n "$NAMESPACE" blackbox-exporter \
  --timeout=120s > /dev/null

echo ""
echo "=== Deploying domain-exporter (RDAP domain expiry, registrar, nameservers) ==="
kubectl apply -f config/domain-exporter/domain-exporter.yaml > /dev/null
kubectl rollout status deployment/domain-exporter -n "$NAMESPACE" --timeout=120s > /dev/null

echo ""
echo "=== Deploying image-update-exporter (latest image tags) ==="
kubectl create configmap image-update-exporter -n "$NAMESPACE" \
  --from-file=exporter.py=config/image-update-exporter/exporter.py \
  --dry-run=client -o yaml | kubectl apply -f - > /dev/null
kubectl apply -f config/image-update-exporter/image-update-exporter.yaml > /dev/null
kubectl rollout restart deployment/image-update-exporter -n "$NAMESPACE" > /dev/null
kubectl rollout status deployment/image-update-exporter -n "$NAMESPACE" --timeout=120s > /dev/null

echo ""
echo "=== Deploying vmagent ==="
helm repo add vm https://victoriametrics.github.io/helm-charts/ --force-update > /dev/null
helm upgrade --install vmagent vm/victoria-metrics-agent \
  --namespace "$NAMESPACE" \
  --set 'remoteWrite[0].url=http://victoria-metrics-victoria-metrics-single-server.victoria-metrics.svc:8428/api/v1/write' \
  -f config/exporters/values.yaml > /dev/null

echo "  Waiting for vmagent to be ready..."
kubectl wait --for=condition=Available deployment \
  -n "$NAMESPACE" vmagent-victoria-metrics-agent \
  --timeout=120s > /dev/null

echo ""
echo "=== Done ==="
echo "  kube-state-metrics, node-exporter, process-exporter, blackbox-exporter, domain-exporter, image-update-exporter, vmagent deployed"
