#!/usr/bin/env bash
set -euo pipefail

# Read-only overview of the production sklein.xyz deployment.

NS="sklein-xyz"
PUBLIC_IPV4="176.142.86.141"
MAIN_ALIAS="sklein-xyz.ipv6.ingress.homelab.public.stephane-klein.info"
STATS_ALIAS="stats-sklein-xyz.ipv6.ingress.homelab.public.stephane-klein.info"
ARCHIVES_ALIAS="archives-sklein-xyz.ipv6.ingress.homelab.public.stephane-klein.info"
DATA_ALIAS="data-sklein-xyz.ipv6.ingress.homelab.public.stephane-klein.info"

echo "=== sklein.xyz status ==="
echo

if ! kubectl get namespace "$NS" > /dev/null 2>&1; then
  echo "Namespace $NS not found: sklein.xyz is not deployed on k3s."
  echo "Run: mise run //apps/sklein.xyz/prod:deploy"
  exit 1
fi

echo "--- Releases ---"
helm list -n "$NS" 2>/dev/null || true
echo

echo "--- Pods ---"
kubectl -n "$NS" get pods -o wide 2>/dev/null || true
echo

echo "--- Volumes ---"
kubectl -n "$NS" get pvc 2>/dev/null || true
echo

echo "--- Ingress ---"
kubectl -n "$NS" get ingress 2>/dev/null || true
echo

echo "--- TLS certificates ---"
kubectl -n "$NS" get certificate 2>/dev/null \
  -o custom-columns='NAME:.metadata.name,READY:.status.conditions[?(@.type=="Ready")].status,EXPIRES:.status.notAfter' \
  || true
echo

echo "--- DNS ---"
if command -v dig > /dev/null; then
  for host in sklein.xyz stephane-klein.info garden.stephane-klein.info cv.stephane-klein.info stats.sklein.xyz archives.sklein.xyz data.sklein.xyz replay.sklein.xyz; do
    cname="$(dig +short CNAME "$host" | head -1)"
    a="$(dig +short A "$host" | head -1)"
    aaaa="$(dig +short AAAA "$host" | head -1)"
    echo "  $host CNAME=${cname:-none} A=${a:-none} AAAA=${aaaa:-none}"
  done
  for alias in "$MAIN_ALIAS" "$STATS_ALIAS" "$ARCHIVES_ALIAS" "$DATA_ALIAS"; do
    a="$(dig +short A "$alias" | head -1)"
    aaaa="$(dig +short AAAA "$alias" | head -1)"
    echo "  $alias A=${a:-none} AAAA=${aaaa:-none}"
  done
else
  echo "  (dig not installed, skipping)"
fi
echo

echo "--- Database ---"
kubectl -n "$NS" get cluster sklein-xyz-cluster 2>/dev/null || true
if kubectl -n "$NS" get pod sklein-xyz-cluster-1 > /dev/null 2>&1; then
  echo -n "  pages table rows: "
  kubectl -n "$NS" exec -c postgres sklein-xyz-cluster-1 -- \
    psql -U postgres -d sklein_xyz -tAc 'SELECT count(*) FROM public.pages' 2>/dev/null \
    || echo "(cannot read the pages table)"
else
  echo "  (cluster pod sklein-xyz-cluster-1 not found)"
fi
echo

echo "--- Endpoint checks ---"
for entry in \
  "main|$MAIN_ALIAS" \
  "stats|$STATS_ALIAS" \
  "archives|$ARCHIVES_ALIAS" \
  "data|$DATA_ALIAS"; do
  label="${entry%%|*}"
  host="${entry##*|}"
  code="$(curl -sS -L -o /dev/null -m 15 -w '%{http_code}' "https://${host}/" 2>/dev/null || true)"
  echo "  $label https://${host}/ -> ${code:-000}"
done
MAIN_DIRECT="$(curl -sS -L --resolve "sklein.xyz:443:$PUBLIC_IPV4" -o /dev/null -m 15 -w '%{http_code}' "https://sklein.xyz/" 2>/dev/null || true)"
echo "  main https://sklein.xyz/ via $PUBLIC_IPV4 -> ${MAIN_DIRECT:-000}"
echo

echo "=== Done ==="
