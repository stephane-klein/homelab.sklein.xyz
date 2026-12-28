#!/usr/bin/env bash
set -euo pipefail

# Copy /var/lib/gc.sklein.xyz/goatcounter/ from triton into the GoatCounter PVC.
# The GoatCounter deployment is scaled down during the copy so SQLite is closed.

TRITON_HOST="${TRITON_HOST:-root@triton.servers.stephane-klein.info}"
NS="sklein-xyz"
PVC="sklein-xyz-goatcounter"
DEPLOYMENT="sklein-xyz-goatcounter"
HELPER_POD="sklein-xyz-goatcounter-sync"

echo "=== Syncing GoatCounter data from triton to ${NS}/${PVC} ==="

if ! kubectl get pvc "$PVC" -n "$NS" > /dev/null 2>&1; then
  echo "ERROR: PVC ${PVC} not found in namespace ${NS}. Run deploy first." >&2
  exit 1
fi

cleanup() {
  kubectl delete pod "$HELPER_POD" -n "$NS" --ignore-not-found=true --wait=false > /dev/null 2>&1 || true
  kubectl -n "$NS" scale deployment "$DEPLOYMENT" --replicas=1 > /dev/null 2>&1 || true
}
trap cleanup EXIT

echo "  Scaling GoatCounter down during the copy..."
kubectl -n "$NS" scale deployment "$DEPLOYMENT" --replicas=0 > /dev/null
for _ in $(seq 1 60); do
  remaining="$(kubectl -n "$NS" get pods -l app.kubernetes.io/name=sklein-xyz-goatcounter --no-headers 2>/dev/null | wc -l)"
  if [ "$remaining" -eq 0 ]; then
    break
  fi
  sleep 1
done

kubectl delete pod "$HELPER_POD" -n "$NS" --ignore-not-found=true --wait=true > /dev/null 2>&1 || true

kubectl apply -n "$NS" -f - > /dev/null <<EOF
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
        - name: db
          mountPath: /goatcounter/db
  volumes:
    - name: db
      persistentVolumeClaim:
        claimName: ${PVC}
EOF

kubectl wait --for=condition=Ready "pod/${HELPER_POD}" -n "$NS" --timeout=120s > /dev/null

echo "  Clearing the current GoatCounter data..."
kubectl exec -n "$NS" "$HELPER_POD" -- \
  sh -c 'rm -rf /goatcounter/db/* /goatcounter/db/.[!.]* /goatcounter/db/..?* 2>/dev/null || true'

echo "  Streaming GoatCounter data from ${TRITON_HOST}..."
ssh "$TRITON_HOST" 'tar -C /var/lib/gc.sklein.xyz/goatcounter -cf - .' | \
  kubectl exec -i -n "$NS" "$HELPER_POD" -- \
  tar -C /goatcounter/db -xf -

echo -n "  files copied: "
kubectl exec -n "$NS" "$HELPER_POD" -- \
  sh -c 'find /goatcounter/db -type f | wc -l'

cleanup
kubectl rollout status "deployment/${DEPLOYMENT}" -n "$NS" --timeout=300s > /dev/null
trap - EXIT

echo "=== Done ==="
