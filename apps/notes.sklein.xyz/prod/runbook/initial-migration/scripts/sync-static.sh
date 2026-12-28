#!/usr/bin/env bash
set -euo pipefail

# Copy /var/lib/notes.sklein.xyz/static/ from triton into the production nginx PVC.
# Run deploy first so the namespace and the nginx-static PVC exist.

TRITON_HOST="${TRITON_HOST:-root@triton.servers.stephane-klein.info}"
NAMESPACE="notes-prod"
PVC="nginx-static"
HELPER_POD="notes-static-sync"

echo "=== Syncing static files from triton to ${NAMESPACE}/${PVC} ==="

if ! kubectl get pvc "$PVC" -n "$NAMESPACE" > /dev/null 2>&1; then
  echo "ERROR: PVC ${PVC} not found in namespace ${NAMESPACE}. Run deploy first." >&2
  exit 1
fi

cleanup() {
  kubectl delete pod "$HELPER_POD" -n "$NAMESPACE" --ignore-not-found=true --wait=false > /dev/null 2>&1 || true
}
trap cleanup EXIT

kubectl delete pod "$HELPER_POD" -n "$NAMESPACE" --ignore-not-found=true --wait=true > /dev/null 2>&1 || true

kubectl apply -n "$NAMESPACE" -f - > /dev/null <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: ${HELPER_POD}
spec:
  restartPolicy: Never
  containers:
    - name: sync
      image: busybox:1.36
      imagePullPolicy: IfNotPresent
      command: ["sh", "-c", "sleep 3600"]
      volumeMounts:
        - name: static
          mountPath: /usr/share/nginx/html
  volumes:
    - name: static
      persistentVolumeClaim:
        claimName: ${PVC}
EOF

kubectl wait --for=condition=Ready "pod/${HELPER_POD}" -n "$NAMESPACE" --timeout=120s > /dev/null

echo "  Clearing the current static content..."
kubectl exec -n "$NAMESPACE" "$HELPER_POD" -- \
  sh -c 'rm -rf /usr/share/nginx/html/* /usr/share/nginx/html/.[!.]* /usr/share/nginx/html/..?* 2>/dev/null || true'

echo "  Streaming static files from ${TRITON_HOST}..."
ssh "$TRITON_HOST" 'tar -C /var/lib/notes.sklein.xyz/static -cf - .' | \
  kubectl exec -i -n "$NAMESPACE" "$HELPER_POD" -- \
  tar -C /usr/share/nginx/html -xf -

echo -n "  files copied: "
kubectl exec -n "$NAMESPACE" "$HELPER_POD" -- \
  sh -c 'find /usr/share/nginx/html -type f | wc -l'

echo "=== Done ==="
