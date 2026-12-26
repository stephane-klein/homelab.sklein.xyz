#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Read-only overview of the Authelia deployment: Helm release, deployment,
# pods, service, PVC, ingress, TLS certificate, configuration resources,
# Traefik Middleware and endpoint health. It never prints secret values and
# changes nothing.
#
# Exit code: 0 when the /api/health endpoint answers HTTP 200, 1 otherwise.

NS="authelia"
AUTH_URL="https://auth.sklein.internal"
MIDDLEWARE_NS="traefik"
MIDDLEWARE="forwardauth-authelia"

echo "=== Authelia status ==="
echo

if ! kubectl get namespace "$NS" >/dev/null 2>&1; then
  echo "Namespace $NS not found: Authelia is not deployed."
  echo "Run: mise run //apps/authelia:deploy"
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
import yaml

NS = os.environ["NS"]
USER_AGENT = "homelab-authelia-status"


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


def fetch(url, expect_json=True):
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=15) as response:
        body = response.read().decode()
    return json.loads(body) if expect_json else yaml.safe_load(body)


chart_current = None
chart_latest = None
image = None
image_latest = None

try:
    output = subprocess.check_output(
        ["helm", "list", "-n", NS, "-o", "json"],
        text=True,
        stderr=subprocess.DEVNULL,
        timeout=30,
    )
    release = next(
        (item for item in json.loads(output) if item.get("name") == "authelia"),
        None,
    )
    if release:
        chart = release.get("chart", "")
        match = re.match(r"^authelia-(.+)$", chart)
        chart_current = match.group(1) if match else chart
except Exception:
    pass

try:
    image = subprocess.check_output(
        [
            "kubectl",
            "-n",
            NS,
            "get",
            "deployment",
            "authelia",
            "-o",
            "jsonpath={.spec.template.spec.containers[0].image}",
        ],
        text=True,
        stderr=subprocess.DEVNULL,
        timeout=30,
    ).strip()
except Exception:
    pass

try:
    index = fetch("https://charts.authelia.com/index.yaml", expect_json=False)
    entries = (index.get("entries") or {}).get("authelia") or []
    versions = []
    for entry in entries:
        version = entry.get("version")
        parsed = parse_version(version)
        if version and parsed and "-" not in version:
            versions.append((parsed, version))
    if versions:
        versions.sort(key=lambda item: item[0])
        chart_latest = versions[-1][1]
except Exception:
    pass

try:
    release = fetch(
        "https://api.github.com/repos/authelia/authelia/releases/latest"
    )
    tag = (release.get("tag_name") or "").lstrip("v")
    if parse_version(tag):
        image_latest = tag
except Exception:
    pass

image_tag = None
if image and "@" not in image and ":" in image.rsplit("/", 1)[-1]:
    image_tag = image.rsplit(":", 1)[1]

print(
    f"  Helm chart:      installed {chart_current or 'unknown'}, "
    f"latest available {chart_latest or 'unknown'} "
    f"({state(chart_current, chart_latest)})"
)
print(f"  Container image: installed {image or 'unknown'}")
print(
    f"                   tag {image_tag or 'unknown'}, "
    f"latest available {image_latest or 'unknown'} "
    f"({state(image_tag, image_latest)})"
)
PY
echo

echo "--- Deployment and pods ---"
kubectl -n "$NS" get deployment authelia 2>/dev/null || echo "  deployment authelia not found"
kubectl -n "$NS" get pods -o wide 2>/dev/null || true
echo

echo "--- Service, PVC and Ingress ---"
kubectl -n "$NS" get service,pvc,ingress 2>/dev/null || true
echo

echo "--- TLS certificate ---"
kubectl -n "$NS" get certificate 2>/dev/null \
  -o custom-columns='NAME:.metadata.name,READY:.status.conditions[?(@.type=="Ready")].status,EXPIRES:.status.notAfter' \
  || true
if kubectl -n "$NS" get secret authelia-tls >/dev/null 2>&1; then
  echo "  secret authelia-tls: present"
else
  echo "  secret authelia-tls: missing"
fi
echo

echo "--- Configuration and generated resources ---"
kubectl -n "$NS" get configmap authelia authelia-users 2>/dev/null || true
kubectl -n "$NS" get secret authelia authelia-oidc 2>/dev/null || true
echo

echo "--- Traefik middleware ---"
if kubectl -n "$MIDDLEWARE_NS" get middleware "$MIDDLEWARE" >/dev/null 2>&1; then
  kubectl -n "$MIDDLEWARE_NS" get middleware "$MIDDLEWARE"
else
  echo "  middleware $MIDDLEWARE in namespace $MIDDLEWARE_NS: missing"
fi
echo

echo "--- Endpoint health ---"
HEALTH_CODE="$(curl -sS -o /dev/null -m 10 -w '%{http_code}' "$AUTH_URL/api/health" 2>/dev/null || echo 000)"
echo "  $AUTH_URL/api/health -> $HEALTH_CODE (expected 200)"
DISCOVERY_CODE="$(curl -sS -o /dev/null -m 10 -w '%{http_code}' "$AUTH_URL/.well-known/openid-configuration" 2>/dev/null || echo 000)"
echo "  $AUTH_URL/.well-known/openid-configuration -> $DISCOVERY_CODE (expected 200)"
echo

if [ "$HEALTH_CODE" != "200" ]; then
  echo "=== Failed: $AUTH_URL/api/health answered $HEALTH_CODE ==="
  exit 1
fi

echo "=== Done ==="
