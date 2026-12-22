#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Read-only overview of the Hindsight installation: Helm releases, workloads,
# services, ingress, TLS certificates, live configuration, CNPG database,
# backup CronJob and recent jobs, endpoint health and recent API warnings.
# It never prints secret values and changes nothing.
#
# Exit code: 0 when the API /health endpoint answers HTTP 200, 1 otherwise.

NS="hindsight"
CLUSTER="hindsight-cnpg-cluster"
API_URL="https://api.hindsight.sklein.internal"
UI_URL="https://hindsight.sklein.internal"

echo "=== Hindsight status ==="
echo

if ! kubectl get namespace "$NS" > /dev/null 2>&1; then
  echo "Namespace $NS not found: Hindsight is not deployed."
  echo "Run: mise run //apps/hindsight:deploy"
  exit 1
fi

echo "--- Releases ---"
helm list -n "$NS" 2>/dev/null || true
echo

echo "--- Release updates ---"
if ! python3 - <<'PY'
import json
import re
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request

NAMESPACE = "hindsight"
USER_AGENT = "homelab-hindsight-status"


def helm_list():
    try:
        result = subprocess.run(
            ["helm", "list", "-n", NAMESPACE, "-o", "json"],
            capture_output=True,
            text=True,
            timeout=30,
        )
        if result.returncode != 0:
            return []
        return json.loads(result.stdout)
    except Exception:
        return []


def version_key(value):
    value = (value or "").strip().lstrip("v")
    base = value.split("+")[0]
    core, _, prerelease = base.partition("-")
    parts = []
    for part in core.split("."):
        match = re.match(r"\d+", part)
        parts.append(int(match.group()) if match else 0)
    while len(parts) < 3:
        parts.append(0)
    return (tuple(parts), prerelease == "", value)


def latest_stable(tags):
    valid = [tag for tag in tags if re.match(r"^v?\d+\.\d+\.\d+(?:[-+].*)?$", tag or "")]
    if not valid:
        return None
    stable = [tag for tag in valid if "-" not in tag.split("+")[0]]
    return max(stable or valid, key=version_key)


def oci_tags(registry, repo):
    endpoint = "registry-1.docker.io" if registry == "docker.io" else registry
    url = f"https://{endpoint}/v2/{repo}/tags/list?n=1000"
    headers = {"User-Agent": USER_AGENT}
    try:
        request = urllib.request.Request(url, headers=headers)
        with urllib.request.urlopen(request, timeout=15) as response:
            return json.loads(response.read().decode()).get("tags") or []
    except urllib.error.HTTPError as error:
        if error.code != 401:
            return None
        params = dict(re.findall(r'(\w+)="([^"]*)"', error.headers.get("WWW-Authenticate", "")))
        realm = params.get("realm")
        if not realm:
            return None
        query = {"scope": params.get("scope") or f"repository:{repo}:pull"}
        if params.get("service"):
            query["service"] = params["service"]
        token_url = realm + "?" + urllib.parse.urlencode(query)
        try:
            token_request = urllib.request.Request(token_url, headers=headers)
            with urllib.request.urlopen(token_request, timeout=15) as response:
                token_data = json.loads(response.read().decode())
            token = token_data.get("token") or token_data.get("access_token")
            if not token:
                return None
            auth_headers = dict(headers)
            auth_headers["Authorization"] = "Bearer " + token
            request = urllib.request.Request(url, headers=auth_headers)
            with urllib.request.urlopen(request, timeout=15) as response:
                return json.loads(response.read().decode()).get("tags") or []
        except Exception:
            return None
    except Exception:
        return None


def helm_index_latest(repo_url, chart_name):
    try:
        request = urllib.request.Request(
            repo_url.rstrip("/") + "/index.yaml",
            headers={"User-Agent": USER_AGENT},
        )
        with urllib.request.urlopen(request, timeout=20) as response:
            text = response.read().decode()
        import yaml

        data = yaml.safe_load(text) or {}
        entries = (data.get("entries") or {}).get(chart_name) or []
        versions = [entry.get("version") for entry in entries if entry.get("version")]
        return latest_stable(versions)
    except Exception:
        return None


def latest_for_chart(chart):
    if chart == "hindsight":
        return latest_stable(oci_tags("images.hindsight.ai", "charts/hindsight") or [])
    if chart == "cluster":
        return helm_index_latest("https://cloudnative-pg.github.io/charts", "cluster")
    return None


rows = []
for item in helm_list():
    release = item.get("name", "?")
    chart_field = item.get("chart", "")
    match = re.match(r"^(.*)-([0-9v][^-]*)$", chart_field)
    if match:
        chart, deployed = match.group(1), match.group(2)
    else:
        chart, deployed = chart_field, "unknown"
    latest = latest_for_chart(chart) if deployed != "unknown" else None
    if latest is None:
        rows.append((release, deployed, "unknown", "unknown"))
    else:
        same = deployed.strip().lstrip("v") == latest.strip().lstrip("v")
        rows.append((release, deployed, latest, "up to date" if same else "outdated"))

if not rows:
    print("  (cannot list Helm releases)")
else:
    headers = ["RELEASE", "DEPLOYED", "LATEST", "STATUS"]
    widths = [
        max(len(headers[i]), max(len(str(row[i])) for row in rows))
        for i in range(len(headers))
    ]
    print("  " + "  ".join(headers[i].ljust(widths[i]) for i in range(len(headers))).rstrip())
    for row in rows:
        print("  " + "  ".join(str(row[i]).ljust(widths[i]) for i in range(len(headers))).rstrip())
    if any(row[3] == "outdated" for row in rows):
        print()
        print("  Action: update the chart version in apps/hindsight/helmfile.yaml, then run mise run //apps/hindsight:deploy")
PY
then
  echo "  (cannot check latest versions)"
fi
echo

echo "--- Deployments and pods ---"
kubectl -n "$NS" get deployments -o wide 2>/dev/null || true
kubectl -n "$NS" get pods -o wide 2>/dev/null || true
echo

echo "--- Services ---"
kubectl -n "$NS" get services 2>/dev/null || true
echo

echo "--- Ingress and routes ---"
kubectl -n "$NS" get ingress 2>/dev/null || true
kubectl -n "$NS" get ingressroute 2>/dev/null || true
echo

echo "--- TLS certificates ---"
kubectl -n "$NS" get certificate 2>/dev/null \
  -o custom-columns='NAME:.metadata.name,READY:.status.conditions[?(@.type=="Ready")].status,EXPIRES:.status.notAfter,SECRET:.spec.secretName' \
  || true
echo

echo "--- Hindsight configuration (live API deployment) ---"
kubectl -n "$NS" get deploy hindsight-api -o json 2>/dev/null | python3 -c '
import json
import sys

try:
    deploy = json.load(sys.stdin)
except Exception:
    print("  (cannot read hindsight-api deployment)")
    sys.exit(0)

spec = deploy.get("spec", {}).get("template", {}).get("spec", {})
container = (spec.get("containers") or [{}])[0]
env = {
    item.get("name"): item.get("value")
    for item in (container.get("env") or [])
    if item.get("name")
}

def show(label, key):
    print("  %s: %s" % (label, env.get(key, "-")))

print("  Image: %s" % container.get("image", "-"))
show("LLM provider", "HINDSIGHT_API_LLM_PROVIDER")
show("LLM base URL", "HINDSIGHT_API_LLM_BASE_URL")
show("LLM model", "HINDSIGHT_API_LLM_MODEL")
show("LLM reasoning effort", "HINDSIGHT_API_LLM_REASONING_EFFORT")
show("Embeddings provider", "HINDSIGHT_API_EMBEDDINGS_PROVIDER")
show("Embeddings base URL", "HINDSIGHT_API_EMBEDDINGS_OPENAI_BASE_URL")
show("Embeddings model", "HINDSIGHT_API_EMBEDDINGS_OPENAI_MODEL")
show("Embeddings dimensions", "HINDSIGHT_API_EMBEDDINGS_OPENAI_DIMENSIONS")
show("Vector extension", "HINDSIGHT_API_VECTOR_EXTENSION")
show("Text search extension", "HINDSIGHT_API_TEXT_SEARCH_EXTENSION")
show("pg_search tokenizer", "HINDSIGHT_API_TEXT_SEARCH_EXTENSION_PG_SEARCH_TOKENIZER")
show("Reranker provider", "HINDSIGHT_API_RERANKER_PROVIDER")
show("Sessions enabled", "HINDSIGHT_API_ENABLE_SESSIONS")
show("MCP enabled", "HINDSIGHT_API_MCP_ENABLED")
show("MCP default bank", "HINDSIGHT_MCP_BANK_ID")
print("  CPU/memory requests: %s" % (container.get("resources", {}).get("requests", {})))
print("  CPU/memory limits: %s" % (container.get("resources", {}).get("limits", {})))
print("  Node selector: %s" % (spec.get("nodeSelector", {})))
secret_names = [
    entry.get("secretRef", {}).get("name")
    for entry in (container.get("envFrom") or [])
    if entry.get("secretRef")
]
print("  Environment secrets: %s" % (", ".join(secret_names) if secret_names else "-"))
' || echo "  (cannot read hindsight-api deployment)"
echo

echo "--- Kubernetes secrets (keys only) ---"
for secret in hindsight-config hindsight-backup-credentials hindsight-cnpg-cluster-app; do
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

echo "--- Database ---"
kubectl -n "$NS" get cluster "$CLUSTER" \
  -o custom-columns='NAME:.metadata.name,INSTANCES:.spec.instances,READY:.status.readyInstances,STATUS:.status.phase,PRIMARY:.status.currentPrimary' \
  2>/dev/null || true
kubectl cnpg status "$CLUSTER" -n "$NS" --color never 2>/dev/null \
  || echo "  (cannot read the CNPG cluster status: kubectl cnpg plugin absent, or cluster $CLUSTER missing)"
echo
echo "  Volumes:"
kubectl -n "$NS" get pvc 2>/dev/null || true
echo

echo "--- Backups ---"
kubectl -n "$NS" get cronjob hindsight-logical-backup 2>/dev/null || true
echo "  Recent backup jobs:"
kubectl -n "$NS" get jobs --sort-by=.metadata.creationTimestamp 2>/dev/null \
  | grep -E '^NAME|hindsight-logical-backup' | tail -8 \
  || echo "  (no backup jobs found)"
echo "  Detailed S3 backup list: mise run //apps/hindsight:list-backups"
echo

echo "--- Recent API warnings and errors ---"
kubectl -n "$NS" logs deploy/hindsight-api --tail=300 2>/dev/null \
  | grep -iE 'error|warning|exception' | tail -10 \
  || echo "  (none in the last 300 log lines)"
echo

echo "--- Endpoints ---"
API_BODY="$(mktemp)"
API_CODE="$(curl -sS -m 10 -o "$API_BODY" -w '%{http_code}' "$API_URL/health" 2>/dev/null || echo 000)"
echo "  $API_URL/health -> $API_CODE (expected 200)"
if [ "$API_CODE" = "200" ]; then
  sed 's/^/    /' "$API_BODY"
  echo
fi
rm -f "$API_BODY"
UI_CODE="$(curl -sS -o /dev/null -m 10 -w '%{http_code}' "$UI_URL/" 2>/dev/null || echo 000)"
echo "  $UI_URL/ -> $UI_CODE (expected 302 to Authelia)"
echo

if [ "$API_CODE" != "200" ]; then
  echo "=== Failed: $API_URL/health answered $API_CODE ==="
  exit 1
fi

echo "=== Done ==="
