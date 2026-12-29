#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Read-only overview of the Actual Budget deployment: Helm release, versions,
# workload, service, storage, ingress, TLS certificate, live configuration,
# secrets and ConfigMaps, backups, recent logs and endpoint health.
# It never prints secret values and changes nothing.
#
# Exit code: 0 when the /health endpoint answers HTTP 200, 1 otherwise.

NS="actual-budget"
URL="https://actual.sklein.internal"
ROOT="$(cd ../.. && pwd)"
CA_CERT="${ROOT}/certs/ca/ca.crt"

echo "=== Actual Budget status ==="
echo

if ! kubectl get namespace "$NS" >/dev/null 2>&1; then
  echo "Namespace $NS not found: Actual Budget is not deployed."
  echo "Run: mise run //apps/actual-budget:deploy"
  exit 1
fi

echo "--- Releases ---"
helm list -n "$NS" 2>/dev/null || true
echo

echo "--- Versions ---"
NS="$NS" python3 - <<'PY'
import json
import os
import re
import subprocess
import urllib.request

NS = os.environ["NS"]
USER_AGENT = "homelab-actual-budget-status"


def parse_version(value):
    value = (value or "").strip().lstrip("v")
    match = re.match(r"^(\d+)\.(\d+)\.(\d+)", value)
    if not match:
        return None
    return tuple(int(part) for part in match.groups())


def state(current, latest):
    current_parsed = parse_version(current)
    latest_parsed = parse_version(latest)
    if not current_parsed or not latest_parsed:
        return "unknown"
    return "up to date" if current_parsed >= latest_parsed else "outdated"


image = None
try:
    image = subprocess.check_output(
        [
            "kubectl",
            "-n",
            NS,
            "get",
            "deployment",
            "actual-budget",
            "-o",
            "jsonpath={.spec.template.spec.containers[0].image}",
        ],
        text=True,
        stderr=subprocess.DEVNULL,
        timeout=30,
    ).strip()
except Exception:
    pass

image_tag = None
if image and "@" not in image and ":" in image.rsplit("/", 1)[-1]:
    image_tag = image.rsplit(":", 1)[1]

latest = None
try:
    request = urllib.request.Request(
        "https://api.github.com/repos/actualbudget/actual/releases/latest",
        headers={"User-Agent": USER_AGENT},
    )
    with urllib.request.urlopen(request, timeout=15) as response:
        tag = (json.loads(response.read().decode()).get("tag_name") or "").lstrip("v")
    if parse_version(tag):
        latest = tag
except Exception:
    pass

print(f"  Container image: installed {image or 'unknown'}")
print(
    f"                   tag {image_tag or 'unknown'}, "
    f"latest available {latest or 'unknown'} "
    f"({state(image_tag, latest)})"
)
PY
echo

echo "--- Deployment and pods ---"
kubectl -n "$NS" get deployment actual-budget 2>/dev/null \
  || echo "  deployment actual-budget not found"
kubectl -n "$NS" get pods -o wide 2>/dev/null || true
echo

echo "--- Service, PVC and Ingress ---"
kubectl -n "$NS" get service,ingress 2>/dev/null || true
kubectl -n "$NS" get endpoints actual-budget 2>/dev/null || true
kubectl -n "$NS" get pvc actual-budget-data 2>/dev/null \
  || echo "  PVC actual-budget-data not found"
echo

echo "--- TLS certificate ---"
kubectl -n "$NS" get certificate 2>/dev/null \
  -o custom-columns='NAME:.metadata.name,READY:.status.conditions[?(@.type=="Ready")].status,EXPIRES:.status.notAfter,SECRET:.spec.secretName' \
  || true
if kubectl -n "$NS" get secret actual-budget-tls >/dev/null 2>&1; then
  echo "  secret actual-budget-tls: present"
else
  echo "  secret actual-budget-tls: missing"
fi
echo

echo "--- Storage usage ---"
DATA_USAGE="$(kubectl -n "$NS" exec deploy/actual-budget -c actual-budget -- \
  du -sh /data /data/server-files /data/user-files 2>/dev/null || true)"
if [ -n "$DATA_USAGE" ]; then
  printf '%s\n' "$DATA_USAGE" | sed 's/^/  /'
else
  echo "  (cannot read data volume usage: pod not running)"
fi
ACCOUNT_STATS="$(kubectl -n "$NS" exec deploy/actual-budget -c actual-budget -- \
  node -e '
const Database = require("better-sqlite3");
const db = new Database("/data/server-files/account.sqlite", { readonly: true });
const count = (sql) => {
  try {
    return db.prepare(sql).get().n;
  } catch (error) {
    return "?";
  }
};
console.log(
  "budgets=" + count("SELECT count(*) AS n FROM files WHERE deleted = 0") +
  " users=" + count("SELECT count(*) AS n FROM users") +
  " api_keys=" + count("SELECT count(*) AS n FROM api_keys")
);
db.close();
' 2>/dev/null || true)"
if [ -n "$ACCOUNT_STATS" ]; then
  echo "  Account database: $ACCOUNT_STATS"
else
  echo "  Account database: (cannot read account.sqlite from the pod)"
fi
echo

echo "--- Actual Budget configuration (live deployment) ---"
kubectl -n "$NS" get deploy actual-budget -o json 2>/dev/null | python3 -c '
import json
import sys

try:
    deploy = json.load(sys.stdin)
except Exception:
    print("  (cannot read actual-budget deployment)")
    sys.exit(0)

spec = deploy.get("spec", {}).get("template", {}).get("spec", {})
container = (spec.get("containers") or [{}])[0]
env = {
    item.get("name"): item.get("value")
    for item in (container.get("env") or [])
    if item.get("name") and item.get("value") is not None
}

def show(label, key):
    print("  %s: %s" % (label, env.get(key, "-")))

print("  Image: %s" % container.get("image", "-"))
show("Port", "ACTUAL_PORT")
show("Data dir", "ACTUAL_DATA_DIR")
show("Extra CA certs", "NODE_EXTRA_CA_CERTS")
show("OIDC discovery URL", "ACTUAL_OPENID_DISCOVERY_URL")
show("OIDC client ID", "ACTUAL_OPENID_CLIENT_ID")
show("OIDC server hostname", "ACTUAL_OPENID_SERVER_HOSTNAME")
show("OIDC auth method", "ACTUAL_OPENID_AUTH_METHOD")
show("OIDC enforce", "ACTUAL_OPENID_ENFORCE")
show("OIDC secret file", "ACTUAL_OPENID_CLIENT_SECRET_FILE")
print("  Node selector: %s" % spec.get("nodeSelector", {}))
print("  CPU/memory requests: %s" % container.get("resources", {}).get("requests", {}))
print("  CPU/memory limits: %s" % container.get("resources", {}).get("limits", {}))
print("  Init containers: %s" % ", ".join(c.get("name", "-") for c in (spec.get("initContainers") or [])))
' || echo "  (cannot read actual-budget deployment)"
echo

echo "--- Kubernetes secrets (keys only) ---"
for secret in actual-budget-secrets actual-budget-restic actual-budget-backup-s3-creds actual-budget-tls; do
  if SECRET_JSON="$(kubectl -n "$NS" get secret "$secret" -o json 2>/dev/null)"; then
    KEYS="$(printf '%s' "$SECRET_JSON" | python3 -c '
import json
import sys

secret = json.load(sys.stdin)
keys = sorted((secret.get("data") or {}).keys())
print(", ".join(keys) if keys else "(no keys)")
')"
    echo "  $secret: $KEYS"
  else
    echo "  $secret: missing or unreadable"
  fi
done
echo

echo "--- Kubernetes ConfigMaps (keys only) ---"
for configmap in actual-budget-ca actual-budget-backup-snapshot; do
  if CM_JSON="$(kubectl -n "$NS" get configmap "$configmap" -o json 2>/dev/null)"; then
    KEYS="$(printf '%s' "$CM_JSON" | python3 -c '
import json
import sys

configmap = json.load(sys.stdin)
keys = sorted((configmap.get("data") or {}).keys())
print(", ".join(keys) if keys else "(no keys)")
')"
    echo "  $configmap: $KEYS"
  else
    echo "  $configmap: missing or unreadable"
  fi
done
echo

echo "--- Backups ---"
if kubectl -n "$NS" get cronjob actual-budget-backup >/dev/null 2>&1; then
  kubectl -n "$NS" get cronjob actual-budget-backup
else
  echo "  CronJob actual-budget-backup: missing"
fi
echo "  Recent backup jobs:"
kubectl -n "$NS" get jobs --sort-by=.metadata.creationTimestamp 2>/dev/null \
  | grep -E '^NAME|actual-budget-backup' | tail -8 \
  || echo "  (no backup jobs found)"
echo "  S3 snapshots: mise run //apps/actual-budget:list-backups"
echo "  Verify latest: mise run //apps/actual-budget:verify-backup"
echo

echo "--- Recent errors and warnings ---"
kubectl -n "$NS" logs deploy/actual-budget --tail=300 2>/dev/null \
  | grep -iE 'error|warn|exception|fatal' | tail -10 \
  || echo "  (none in the last 300 log lines)"
echo

echo "--- Endpoints ---"
CURL_OPTS=(-sS -m 10)
if [ -f "$CA_CERT" ]; then
  CURL_OPTS+=(--cacert "$CA_CERT")
fi

HEALTH_BODY="$(mktemp)"
HEALTH_CODE="$(curl "${CURL_OPTS[@]}" -o "$HEALTH_BODY" -w '%{http_code}' "$URL/health" 2>/dev/null || echo 000)"
echo "  $URL/health -> $HEALTH_CODE (expected 200)"
if [ "$HEALTH_CODE" = "200" ]; then
  sed 's/^/    /' "$HEALTH_BODY"
  echo
fi
rm -f "$HEALTH_BODY"

ROOT_CODE="$(curl "${CURL_OPTS[@]}" -o /dev/null -w '%{http_code}' "$URL/" 2>/dev/null || echo 000)"
echo "  $URL/ -> $ROOT_CODE (expected 200)"
echo

if [ "$HEALTH_CODE" != "200" ]; then
  echo "=== Failed: $URL/health answered $HEALTH_CODE ==="
  exit 1
fi

echo "=== Done ==="
