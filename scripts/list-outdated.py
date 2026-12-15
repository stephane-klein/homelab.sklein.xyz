#!/usr/bin/env python3
"""List outdated cluster components and their security exposure."""

import concurrent.futures
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

SECURITY = "--security" in sys.argv[1:]
SHOW_ALL = "--all" in sys.argv[1:]
QUIET = "--quiet" in sys.argv[1:]

K3S_CHANNELS_URL = "https://update.k3s.io/v1-release/channels"
K3S_ADVISORIES_URL = "https://api.github.com/repos/k3s-io/k3s/security-advisories?per_page=100"
K3S_RELEASES_URL = "https://api.github.com/repos/k3s-io/k3s/releases?per_page=100"
K8S_CVE_FEED_URL = "https://kubernetes.io/docs/reference/issues-security/official-cve-feed/index.json"
FEDORA_COREOS_STREAM_URL = "https://builds.coreos.fedoraproject.org/streams/stable.json"
FEDORA_COREOS_IMAGE = "quay.io/fedora/fedora-coreos"
TAG_CACHE_PATH = Path.home() / ".cache" / "homelab-list-outdated" / "tags.json"
TAG_CACHE_TTL = 6 * 3600
MAX_TAG_PAGES = 40

try:
    import yaml
except ImportError:
    yaml = None


def progress(message):
    if not QUIET:
        print(message, file=sys.stderr, flush=True)


def progress_step(current, total, label, elapsed=None):
    suffix = f" ({elapsed:.1f}s)" if elapsed is not None else ""
    progress(f"  [{current}/{total}] {label}{suffix}")


def run(cmd, timeout=60):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except Exception:
        return subprocess.CompletedProcess(cmd, 1, "", "")


def fetch_json(url, timeout=15):
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "homelab-list-outdated"})
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return json.loads(resp.read().decode())
    except Exception:
        return None


def k8s_json(*args, timeout=60):
    result = run(["kubectl", *args], timeout)
    if result.returncode != 0:
        return {"items": []}
    try:
        return json.loads(result.stdout)
    except Exception:
        return {"items": []}


# ---------------------------------------------------------------------------
# Version and tag helpers
# ---------------------------------------------------------------------------

def parse_version(value):
    value = (value or "").strip().lstrip("v")
    base = value.split("+")[0].split("-")[0]
    parts = []
    for part in base.split("."):
        match = re.match(r"\d+", part)
        parts.append(int(match.group()) if match else 0)
    while len(parts) < 3:
        parts.append(0)
    return tuple(parts)


def same_version(a, b):
    return (a or "").strip().lower().lstrip("v") == (b or "").strip().lower().lstrip("v")


def version_key(value):
    """Sort key for Helm chart versions."""
    text = (value or "").strip()
    match = re.match(r"^v?(\d+(?:\.\d+)*)(.*)$", text)
    if not match:
        return (0, (0,), 1, text)
    numbers = tuple(int(part) for part in match.group(1).split("."))
    while len(numbers) < 3:
        numbers += (0,)
    suffix = match.group(2) or ""
    prerelease = 1 if re.search(r"(alpha|beta|rc|pre|dev)", suffix, re.I) else 0
    return (1, numbers, prerelease, suffix)


def pick_latest_version(candidates):
    """Choose the highest stable version, falling back to pre-releases."""
    if not candidates:
        return None
    stable = [item for item in candidates if item[0][2] == 0]
    return max(stable or candidates)


TAG_DATE_RE = re.compile(r"^(\d{4})\.(\d{2})\.(\d{2})(?:-(.*))?$")
TAG_SEMVER_RE = re.compile(r"^(v?)(\d+(?:\.\d+){2,})(.*)$")


def date_variant(rest):
    if not rest:
        return ""
    parts = rest.split("-")
    if re.match(r"^[0-9a-f]{6,}$", parts[0], re.I):
        return "-".join(parts[1:])
    return rest


def tag_layout(tag):
    if not tag:
        return None
    date_match = TAG_DATE_RE.match(tag)
    if date_match:
        return (
            "date",
            (
                int(date_match.group(1)),
                int(date_match.group(2)),
                int(date_match.group(3)),
            ),
            date_variant(date_match.group(4)),
        )
    semver_match = TAG_SEMVER_RE.match(tag)
    if semver_match:
        prefix = semver_match.group(1)
        numbers = tuple(int(part) for part in semver_match.group(2).split("."))
        suffix = semver_match.group(3) or ""
        return ("semver", prefix, numbers, suffix)
    return None


def select_latest_tag(current, tags):
    layout = tag_layout(current)
    if not layout or not tags:
        return ("unknown", "unknown")
    if layout[0] == "date":
        current_date, current_variant = layout[1], layout[2]
        candidates = []
        for tag in tags:
            other = tag_layout(tag)
            if not other or other[0] != "date" or other[2] != current_variant:
                continue
            candidates.append((other[1], tag))
        if not candidates:
            return ("unknown", "unknown")
        latest_date, latest_tag = max(candidates)
        if latest_date > current_date:
            return ("outdated", latest_tag)
        return ("up to date", latest_tag)

    _, prefix, current_numbers, suffix = layout
    candidates = []
    for tag in tags:
        other = tag_layout(tag)
        if not other or other[0] != "semver":
            continue
        _, other_prefix, other_numbers, other_suffix = other
        if other_prefix != prefix or other_suffix != suffix:
            continue
        candidates.append((other_numbers, tag))
    if not candidates:
        return ("unknown", "unknown")
    latest_numbers, latest_tag = max(candidates)
    if latest_numbers > current_numbers:
        return ("outdated", latest_tag)
    return ("up to date", latest_tag)


def parse_image(ref):
    digest = None
    name_with_tag = ref
    if "@" in ref:
        name_with_tag, digest = ref.split("@", 1)
    slash = name_with_tag.rfind("/")
    colon = name_with_tag.rfind(":")
    if colon > slash:
        name = name_with_tag[:colon]
        tag = name_with_tag[colon + 1:]
    else:
        name = name_with_tag
        tag = "latest" if not digest else digest
    parts = name.split("/")
    if len(parts) == 1:
        registry = "docker.io"
        repo = "library/" + parts[0]
    elif "." in parts[0] or ":" in parts[0] or parts[0] == "localhost":
        registry = parts[0]
        repo = "/".join(parts[1:])
    else:
        registry = "docker.io"
        repo = name
    return {
        "ref": ref,
        "name": name,
        "registry": registry,
        "repo": repo,
        "tag": tag,
        "digest": digest,
    }


# ---------------------------------------------------------------------------
# OCI registry client
# ---------------------------------------------------------------------------

_tag_cache_lock = threading.Lock()
_tag_cache = {}


def load_tag_cache():
    global _tag_cache
    try:
        if TAG_CACHE_PATH.exists():
            _tag_cache = json.loads(TAG_CACHE_PATH.read_text())
    except Exception:
        _tag_cache = {}


def save_tag_cache():
    try:
        TAG_CACHE_PATH.parent.mkdir(parents=True, exist_ok=True)
        TAG_CACHE_PATH.write_text(json.dumps(_tag_cache))
    except Exception:
        pass


def fetch_oci_token(challenge, repo, headers):
    params = dict(re.findall(r'(\w+)="([^"]*)"', challenge))
    realm = params.get("realm")
    if not realm:
        return None
    query = {"scope": params.get("scope") or f"repository:{repo}:pull"}
    if params.get("service"):
        query["service"] = params["service"]
    url = realm + "?" + urllib.parse.urlencode(query)
    try:
        req = urllib.request.Request(url, headers=headers)
        with urllib.request.urlopen(req, timeout=15) as resp:
            data = json.loads(resp.read().decode())
        return data.get("token") or data.get("access_token")
    except Exception:
        return None


def oci_tags(registry, repo):
    cache_key = f"{registry}/{repo}"
    now = time.time()
    with _tag_cache_lock:
        cached = _tag_cache.get(cache_key)
        if cached and now - cached.get("time", 0) < TAG_CACHE_TTL:
            return cached.get("tags")

    endpoint = "registry-1.docker.io" if registry == "docker.io" else registry
    base = f"https://{endpoint}"
    headers = {"User-Agent": "homelab-list-outdated"}
    token = None

    def request(url):
        nonlocal token
        for attempt in range(2):
            request_headers = dict(headers)
            if token:
                request_headers["Authorization"] = "Bearer " + token
            req = urllib.request.Request(url, headers=request_headers)
            try:
                with urllib.request.urlopen(req, timeout=15) as resp:
                    data = json.loads(resp.read().decode())
                    return data, resp.headers, resp.geturl()
            except urllib.error.HTTPError as error:
                if error.code == 401 and attempt == 0:
                    token = fetch_oci_token(
                        error.headers.get("WWW-Authenticate", ""), repo, headers
                    )
                    if token:
                        continue
                raise
        raise RuntimeError("OCI token request failed")

    tags = []
    next_url = f"{base}/v2/{repo}/tags/list?n=1000"
    try:
        for _ in range(MAX_TAG_PAGES):
            data, response_headers, final_url = request(next_url)
            tags.extend(data.get("tags") or [])
            link = response_headers.get("Link") or ""
            match = re.search(r'<([^>]+)>;\s*rel="next"', link)
            if not match:
                break
            next_url = urllib.parse.urljoin(final_url, match.group(1))
    except Exception:
        return None

    with _tag_cache_lock:
        _tag_cache[cache_key] = {"time": now, "tags": tags}
    return tags


def prefetch_image_tags(images):
    repos = set()
    for image in images:
        info = parse_image(image)
        if tag_layout(info["tag"]):
            repos.add((info["registry"], info["repo"]))
    if not repos:
        return
    ordered = sorted(repos)
    progress(f"Fetching registry tags for {len(ordered)} repositories...")
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        futures = {
            pool.submit(oci_tags, registry, repo): (registry, repo)
            for registry, repo in ordered
        }
        for index, future in enumerate(
            concurrent.futures.as_completed(futures), start=1
        ):
            future.result()
            registry, repo = futures[future]
            progress_step(index, len(ordered), f"{registry}/{repo}")
    save_tag_cache()


def image_outdated(image):
    info = parse_image(image)
    if not tag_layout(info["tag"]):
        return {
            "ref": image,
            "tag": info["tag"],
            "status": "unknown",
            "latest": "unknown",
        }
    tags = oci_tags(info["registry"], info["repo"])
    status, latest = select_latest_tag(info["tag"], tags or [])
    return {
        "ref": image,
        "tag": info["tag"],
        "status": status,
        "latest": latest,
    }


# ---------------------------------------------------------------------------
# Helm charts
# ---------------------------------------------------------------------------

def read_project_text(path):
    try:
        return path.read_text(errors="ignore")
    except Exception:
        return ""


def chart_sources():
    alias_urls = {}
    files = []
    for path in ROOT.rglob("helmfile*"):
        relative = path.relative_to(ROOT)
        if not path.is_file() or any(part.startswith(".") for part in relative.parts):
            continue
        files.append(path)
    for path in (ROOT / "scripts").glob("*.sh"):
        files.append(path)
    texts = [read_project_text(path) for path in files]

    for text in texts:
        for name, url in re.findall(
            r"-\s+name:\s*([A-Za-z0-9_.-]+)\s*\n\s+url:\s*(\S+)", text
        ):
            alias_urls[name] = url.strip("\"'")
        for name, url in re.findall(
            r"helm\s+repo\s+add\s+([A-Za-z0-9_.-]+)\s+(\S+)", text
        ):
            alias_urls[name] = url.strip("\"'")

    sources = {}
    ref_patterns = [
        r"chart:\s*[\"']?((?:oci://)?[A-Za-z0-9_./:-]+)",
        r"helm\s+(?:upgrade\s+--install|install|show\s+chart|show\s+crds)\s+\S+\s+([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)",
    ]
    for text in texts:
        for pattern in ref_patterns:
            for ref in re.findall(pattern, text):
                ref = ref.strip("\"'")
                if ref.startswith("oci://"):
                    rest = ref[6:]
                    host, _, path = rest.partition("/")
                    name = path.rsplit("/", 1)[-1]
                    if name:
                        sources[name] = {"kind": "oci", "host": host, "path": path}
                elif "/" in ref:
                    alias, name = ref.split("/", 1)
                    url = alias_urls.get(alias)
                    if url and name:
                        sources[name] = {"kind": "http", "url": url.rstrip("/")}
    return sources


_index_cache = {}


def helm_index(repo_url):
    if repo_url in _index_cache:
        return _index_cache[repo_url]
    if yaml is None:
        _index_cache[repo_url] = None
        return None
    progress(f"Fetching Helm chart index {repo_url}...")
    try:
        req = urllib.request.Request(
            repo_url + "/index.yaml", headers={"User-Agent": "homelab-list-outdated"}
        )
        with urllib.request.urlopen(req, timeout=20) as resp:
            text = resp.read().decode()
        loader = getattr(yaml, "CSafeLoader", yaml.SafeLoader)
        data = yaml.load(text, Loader=loader)
        entries = data.get("entries", {}) if isinstance(data, dict) else {}
    except Exception:
        entries = None
    _index_cache[repo_url] = entries
    return entries


def latest_chart(source, chart_name):
    if not source:
        return None
    if source["kind"] == "oci":
        tags = oci_tags(source["host"], source["path"])
        if not tags:
            return None
        candidates = []
        for tag in tags:
            if re.match(r"^v?\d+\.\d+\.\d+(?:[-+].*)?$", tag or ""):
                candidates.append((version_key(tag), tag))
        candidate = pick_latest_version(candidates)
        if candidate is None:
            return None
        return {"version": candidate[1], "app_version": None}
    entries = helm_index(source["url"])
    if not entries:
        return None
    versions = entries.get(chart_name)
    if not versions:
        return None
    candidates = []
    for item in versions:
        version = item.get("version")
        if version:
            candidates.append((version_key(version), item))
    candidate = pick_latest_version(candidates)
    if candidate is None:
        return None
    latest = candidate[1]
    return {
        "version": latest.get("version"),
        "app_version": latest.get("appVersion"),
    }


def helm_releases(sources):
    result = run(["helm", "list", "-A", "-o", "json"], 60)
    if result.returncode != 0:
        return []
    try:
        items = json.loads(result.stdout)
    except Exception:
        return []
    deployed_items = [
        item for item in items if item.get("status") in (None, "deployed")
    ]
    progress(f"Checking {len(deployed_items)} Helm releases...")
    releases = []
    for index, item in enumerate(deployed_items, start=1):
        name = item.get("name")
        namespace = item.get("namespace")
        progress_step(index, len(deployed_items), f"{namespace}/{name}")
        meta_result = run(
            ["helm", "get", "metadata", name, "-n", namespace, "-o", "json"], 30
        )
        chart = None
        version = None
        app_version = item.get("app_version", "unknown")
        if meta_result.returncode == 0:
            try:
                meta = json.loads(meta_result.stdout)
                chart = meta.get("chart")
                version = meta.get("version")
                app_version = meta.get("appVersion") or app_version
            except Exception:
                pass
        if not chart or not version:
            chart_field = item.get("chart", "")
            match = re.match(r"^(.*)-([0-9v][^-]*)$", chart_field)
            if match:
                chart, version = match.group(1), match.group(2)
            else:
                chart = chart or chart_field
                version = version or chart_field
        latest = latest_chart(sources.get(chart), chart)
        if latest is None:
            status = "unknown"
            latest_version = "unknown"
            latest_app = None
        else:
            latest_version = latest.get("version") or "unknown"
            latest_app = latest.get("app_version")
            same_chart = same_version(version, latest_version)
            same_app = (
                latest_app is None
                or same_version(app_version, latest_app)
                if app_version
                else True
            )
            status = "up to date" if same_chart and same_app else "outdated"
        releases.append(
            {
                "name": name,
                "namespace": namespace,
                "chart": chart,
                "version": version,
                "app": app_version,
                "latest_version": latest_version,
                "latest_app": latest_app,
                "status": status,
                "display": f"{version} ({app_version})"
                if app_version
                else f"{version}",
                "latest_display": (
                    f"{latest_version} ({latest_app})"
                    if latest_app
                    else str(latest_version)
                ),
            }
        )
    return sorted(releases, key=lambda r: (r["status"] != "outdated", r["namespace"], r["name"]))


# ---------------------------------------------------------------------------
# Kubernetes inventory and exposure
# ---------------------------------------------------------------------------

def host_flags(pod_spec):
    flags = set()
    if pod_spec.get("hostNetwork"):
        flags.add("hostNetwork")
    if pod_spec.get("hostPID"):
        flags.add("hostPID")
    if pod_spec.get("hostIPC"):
        flags.add("hostIPC")
    for container in pod_spec.get("containers", []) + pod_spec.get("initContainers", []):
        security = container.get("securityContext") or {}
        if security.get("privileged"):
            flags.add("privileged")
    for volume in pod_spec.get("volumes", []) or []:
        if volume.get("hostPath"):
            flags.add("hostPath")
    return sorted(flags)


def containers_from_spec(pod_spec):
    containers = []
    for container in pod_spec.get("containers", []) + pod_spec.get("initContainers", []):
        image = container.get("image")
        if image:
            containers.append({"name": container.get("name") or "container", "image": image})
    return containers


def inventory_workloads():
    workloads = []
    resources = [
        ("Deployment", "deployments"),
        ("StatefulSet", "statefulsets"),
        ("DaemonSet", "daemonsets"),
        ("CronJob", "cronjobs"),
    ]
    for kind, resource in resources:
        data = k8s_json("get", resource, "-A", "-o", "json")
        for item in data.get("items", []):
            metadata = item.get("metadata", {})
            namespace = metadata.get("namespace", "")
            name = metadata.get("name", "")
            if kind == "CronJob":
                template = (
                    item.get("spec", {})
                    .get("jobTemplate", {})
                    .get("spec", {})
                    .get("template", {})
                )
            else:
                template = item.get("spec", {}).get("template", {})
            pod_spec = template.get("spec", {})
            annotations = metadata.get("annotations") or {}
            workloads.append(
                {
                    "kind": kind,
                    "namespace": namespace,
                    "name": name,
                    "labels": template.get("metadata", {}).get("labels") or {},
                    "containers": containers_from_spec(pod_spec),
                    "host_flags": host_flags(pod_spec),
                    "release": annotations.get("meta.helm.sh/release-name"),
                    "release_namespace": annotations.get("meta.helm.sh/release-namespace"),
                }
            )

    # CloudNativePG clusters create Pods directly, not Deployments or StatefulSets.
    pods = k8s_json("get", "pods", "-A", "-o", "json")
    cluster_pods = {}
    for pod in pods.get("items", []):
        if pod.get("status", {}).get("phase") != "Running":
            continue
        metadata = pod.get("metadata", {})
        owners = metadata.get("ownerReferences") or []
        if not owners or owners[0].get("kind") != "Cluster":
            continue
        key = (metadata.get("namespace", ""), owners[0].get("name", ""))
        pod_spec = pod.get("spec", {})
        cluster_pods[key] = {
            "labels": metadata.get("labels") or {},
            "containers": containers_from_spec(pod_spec),
            "host_flags": host_flags(pod_spec),
        }
    clusters = k8s_json("get", "clusters.postgresql.cnpg.io", "-A", "-o", "json")
    for item in clusters.get("items", []):
        metadata = item.get("metadata", {})
        namespace = metadata.get("namespace", "")
        name = metadata.get("name", "")
        annotations = metadata.get("annotations") or {}
        pod_info = cluster_pods.get((namespace, name))
        containers = []
        labels = {}
        flags = []
        if pod_info:
            containers = pod_info["containers"]
            labels = pod_info["labels"]
            flags = pod_info["host_flags"]
        if not containers:
            image = item.get("spec", {}).get("imageName")
            if image:
                containers = [{"name": "postgresql", "image": image}]
        if not containers:
            continue
        workloads.append(
            {
                "kind": "Cluster",
                "namespace": namespace,
                "name": name,
                "labels": labels,
                "containers": containers,
                "host_flags": flags,
                "release": annotations.get("meta.helm.sh/release-name") or name,
                "release_namespace": annotations.get("meta.helm.sh/release-namespace")
                or namespace,
            }
        )
    return workloads


def exposure_maps():
    services = k8s_json("get", "services", "-A", "-o", "json").get("items", [])
    ingresses = k8s_json("get", "ingresses", "-A", "-o", "json").get("items", [])
    ingressroutes = k8s_json(
        "get", "ingressroutes.traefik.io", "-A", "-o", "json"
    ).get("items", [])

    services_by_ns = defaultdict(list)
    for service in services:
        metadata = service.get("metadata", {})
        services_by_ns[metadata.get("namespace", "")].append(service)

    routes_by_service = defaultdict(list)

    for ingress in ingresses:
        metadata = ingress.get("metadata", {})
        namespace = metadata.get("namespace", "")
        spec = ingress.get("spec", {})
        exposure = "public" if spec.get("ingressClassName") == "traefik-public" else "vpn"
        annotations = metadata.get("annotations") or {}
        middlewares = annotations.get("traefik.ingress.kubernetes.io/router.middlewares", "")
        authelia = "authelia" in middlewares.lower()
        backend_names = set()
        hosts = set()
        for rule in spec.get("rules", []):
            if rule.get("host"):
                hosts.add(rule.get("host"))
            for path in rule.get("http", {}).get("paths", []) or []:
                backend = path.get("backend", {})
                service_name = (backend.get("service") or {}).get("name")
                if service_name:
                    backend_names.add(service_name)
        default_backend = spec.get("defaultBackend", {})
        default_name = (default_backend.get("service") or {}).get("name")
        if default_name:
            backend_names.add(default_name)
        for service_name in backend_names:
            routes_by_service[(namespace, service_name)].append(
                {
                    "exposure": exposure,
                    "authelia": authelia,
                    "hosts": sorted(hosts),
                }
            )

    for ingressroute in ingressroutes:
        metadata = ingressroute.get("metadata", {})
        namespace = metadata.get("namespace", "")
        spec = ingressroute.get("spec", {})
        exposure = (
            "public"
            if spec.get("ingressClassName") == "traefik-public"
            else "vpn"
        )
        for route in spec.get("routes", []) or []:
            match = route.get("match", "")
            host_match = re.search(r"Host\(`([^)]+)`\)", match)
            hosts = [host_match.group(1)] if host_match else []
            middlewares = route.get("middlewares") or []
            authelia = any(
                "authelia" in (item.get("name", "") + item.get("namespace", "")).lower()
                for item in middlewares
            )
            for service in route.get("services", []) or []:
                service_name = service.get("name")
                if service_name:
                    routes_by_service[(namespace, service_name)].append(
                        {
                            "exposure": exposure,
                            "authelia": authelia,
                            "hosts": hosts,
                        }
                    )
    return services_by_ns, routes_by_service


def workload_exposure(workload, services_by_ns, routes_by_service):
    routes = []
    for service in services_by_ns.get(workload["namespace"], []):
        selector = service.get("spec", {}).get("selector") or {}
        if not selector:
            continue
        if not all(workload["labels"].get(k) == v for k, v in selector.items()):
            continue
        name = service.get("metadata", {}).get("name", "")
        routes.extend(routes_by_service.get((workload["namespace"], name), []))
    if not routes:
        return "internal", []
    exposures = {route["exposure"] for route in routes}
    hosts = sorted({host for route in routes for host in route.get("hosts", [])})
    if "public" in exposures:
        return "public", hosts
    vpn_routes = [route for route in routes if route["exposure"] == "vpn"]
    if vpn_routes and all(route["authelia"] for route in vpn_routes):
        return "vpn+authelia", hosts
    return "vpn", hosts


# ---------------------------------------------------------------------------
# k3s advisories and CVE feed
# ---------------------------------------------------------------------------

def k3s_nodes():
    data = k8s_json("get", "nodes", "-o", "json")
    nodes = []
    for node in data.get("items", []):
        name = node.get("metadata", {}).get("name", "")
        short = name.split(".")[0]
        version = (
            node.get("status", {})
            .get("nodeInfo", {})
            .get("kubeletVersion", "unknown")
        )
        nodes.append((short, version))
    return sorted(nodes)


def node_os_nodes():
    data = k8s_json("get", "nodes", "-o", "json")
    nodes = []
    for node in data.get("items", []):
        name = node.get("metadata", {}).get("name", "").split(".")[0]
        info = node.get("status", {}).get("nodeInfo", {})
        os_image = info.get("osImage", "unknown")
        match = re.search(r"(\d+\.\d+\.\d+\.\d+)", os_image)
        nodes.append(
            {
                "name": name,
                "os_image": os_image,
                "version": match.group(1) if match else "unknown",
                "kernel": info.get("kernelVersion", "unknown"),
            }
        )
    return sorted(nodes, key=lambda node: node["name"])


def fedora_coreos_latest():
    data = fetch_json(FEDORA_COREOS_STREAM_URL)
    if not isinstance(data, dict):
        return None
    architecture = data.get("architectures", {}).get("x86_64", {})
    metal = (architecture.get("artifacts") or {}).get("metal") or {}
    release = metal.get("release")
    if not release:
        kubevirt = (architecture.get("images") or {}).get("kubevirt") or {}
        release = kubevirt.get("release")
    return release


def k3s_latest():
    data = fetch_json(K3S_CHANNELS_URL)
    if not data:
        return None
    for channel in data.get("data", []):
        if channel.get("name") == "stable":
            return channel.get("latest")
    return None


def k3s_release_tags():
    data = fetch_json(K3S_RELEASES_URL)
    if not isinstance(data, list):
        return None
    return [release.get("tag_name", "") for release in data if release.get("tag_name")]


def k3s_latest_branch(version, tags):
    if not tags:
        return None
    match = re.match(r"^v?(\d+)\.(\d+)\.", version or "")
    if not match:
        return None
    prefix = f"{match.group(1)}.{match.group(2)}."
    candidates = []
    for tag in tags:
        tag_match = re.match(r"^v?(\d+\.\d+\.\d+)\+k3s(\d+)$", tag)
        if not tag_match or "-" in tag:
            continue
        if tag_match.group(1).startswith(prefix):
            candidates.append(tag)
    if not candidates:
        return None
    return max(candidates, key=parse_version)


def extract_k8s_version(k3s_version):
    match = re.search(r"(\d+\.\d+\.\d+)", k3s_version or "")
    return match.group(1) if match else None


def compare(op, left, right):
    return {
        "<": left < right,
        "<=": left <= right,
        ">": left > right,
        ">=": left >= right,
        "=": left == right,
    }[op]


def range_contains(range_text, version):
    if not range_text:
        return False
    current = parse_version(version)
    for part in (p.strip() for p in range_text.split(",") if p.strip()):
        match = re.match(r"^(<=|>=|<|>|=)?\s*(v?[\d.]+\+k3s\d+)\s*$", part)
        if match:
            op = match.group(1) or "="
            if compare(op, current, parse_version(match.group(2))):
                return True
            continue
        match = re.match(r"^(<=|>=|<|>|=)\s*(.*)$", part)
        if not match:
            continue
        op = match.group(1)
        versions = re.findall(r"v?[\d.]+\+k3s\d+", match.group(2))
        if any(compare(op, current, parse_version(v)) for v in versions):
            return True
    return False


def k3s_advisories():
    data = fetch_json(K3S_ADVISORIES_URL)
    return data if isinstance(data, list) else None


def affecting_advisories(advisories, version):
    found = []
    for advisory in advisories:
        for vulnerability in advisory.get("vulnerabilities", []):
            if range_contains(vulnerability.get("vulnerable_version_range", ""), version):
                found.append((advisory, vulnerability))
                break
    return found


CORE_COMPONENTS = re.compile(
    r"\b(kube-apiserver|kube-controller-manager|kube-scheduler|kubelet|kube-proxy|k3s)\b"
)
VERSION_TOKEN = r"v?\d+\.\d+(?:\.\d+)?"


def markdown_section(text, heading):
    pattern = r"^#{2,5}\s*" + heading + r"\s*$(.*?)(?=^#{2,5}\s|\Z)"
    match = re.search(pattern, text, re.M | re.S | re.I)
    return match.group(1) if match else None


def clean_range(text):
    text = text.replace("\\-", "-")
    text = re.sub(r"\([^)]*\)", "", text)
    return text.strip()


def range_clause_matches(clause, version):
    clause = clean_range(clause)
    match = re.match(
        r"^(" + VERSION_TOKEN + r")\s*(?:-|to)\s*(" + VERSION_TOKEN + r")$", clause
    )
    if match:
        start = parse_version(match.group(1))
        end = parse_version(match.group(2))
        return start <= version <= end
    match = re.match(r"^(<=|>=|<|>|=)?\s*(" + VERSION_TOKEN + r")$", clause)
    if match:
        op = match.group(1) or "="
        return compare(op, version, parse_version(match.group(2)))
    return False


def affected_line_matches(line, version):
    stripped = line.lstrip("- ").strip()
    if not CORE_COMPONENTS.search(line):
        if not re.match(r"^(kubernetes\s+)?" + VERSION_TOKEN + r"(\s|$)", stripped, re.I):
            return False
    match = re.search(r"(<=|>=|<|>|=)?\s*" + VERSION_TOKEN, line)
    if not match:
        return False
    prefix = line[: match.start()]
    expression = line[match.start():]
    if re.search(r"\bprior to\b", prefix, re.I) and not re.match(
        r"^(<=|>=|<|>|=)", expression
    ):
        expression = "< " + expression
    expression = clean_range(expression)
    for clause in expression.split(","):
        if range_clause_matches(clause.strip(), version):
            return True
    return False


def parse_severity(text):
    match = re.search(r"rated\s+\*\*(Critical|High|Medium|Low)\*\*", text, re.I)
    if match:
        return match.group(1).lower()
    match = re.search(r"CVSS Rating:.*?\((Critical|High|Medium|Low)\)", text, re.I)
    if match:
        return match.group(1).lower()
    match = re.search(r"-\s*(Critical|High|Medium|Low)\s*\(", text, re.I)
    if match:
        return match.group(1).lower()
    return "unknown"


def summary_text(text):
    for paragraph in text.split("\n\n"):
        clean = " ".join(paragraph.split())
        if not clean:
            continue
        if clean.startswith("CVSS Rating:") or clean.startswith("**Issue Details**"):
            continue
        if len(clean) > 160:
            return clean[:160].rstrip() + "..."
        return clean
    return ""


def fixed_version(text, version):
    section = markdown_section(text, "Fixed Versions")
    if not section:
        return ""
    current = parse_version(version)
    candidates = []
    for raw_line in section.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        stripped = line.lstrip("- ").strip()
        if not CORE_COMPONENTS.search(line):
            if not re.match(r"^(kubernetes\s+)?" + VERSION_TOKEN + r"(\s|$)", stripped, re.I):
                continue
        for found in re.findall(r"v?\d+\.\d+\.\d+", line):
            parsed = parse_version(found)
            if parsed > current:
                candidates.append(
                    (parsed, found if found.startswith("v") else "v" + found)
                )
    if not candidates:
        return ""
    branch = current[:2]
    same_branch = [item for item in candidates if item[0][:2] == branch]
    if same_branch:
        return min(same_branch, key=lambda item: item[0])[1]
    return min(candidates, key=lambda item: item[0])[1]


def parse_k8s_cve_feed(feed, version):
    findings = []
    if not isinstance(feed, dict):
        return None
    current = parse_version(version)
    for item in feed.get("items", []):
        text = item.get("content_text", "")
        affected = markdown_section(text, "Affected Versions")
        if affected is None:
            continue
        matched = False
        for raw_line in affected.splitlines():
            line = raw_line.strip()
            if line and affected_line_matches(line, current):
                matched = True
                break
        if not matched:
            continue
        cve = re.search(r"CVE-\d{4}-\d+", text)
        if cve:
            ident = cve.group(0)
        else:
            issue = re.search(r"/(\d+)$", item.get("url", ""))
            ident = "kubernetes#" + issue.group(1) if issue else "kubernetes advisory"
        findings.append(
            {
                "id": ident,
                "severity": parse_severity(text),
                "fixed": fixed_version(text, version),
                "summary": summary_text(text),
                "url": item.get("url", ""),
            }
        )
    return findings


def node_security_data(nodes):
    advisories = k3s_advisories()
    cve_feed = fetch_json(K8S_CVE_FEED_URL)
    data = {}
    feed_cache = {}
    for name, version in nodes:
        k8s_version = extract_k8s_version(version)
        if cve_feed is None or not k8s_version:
            data[name] = {
                "critical": 0,
                "high": 0,
                "fixable": 0,
                "failed": True,
                "details": [],
                "risk": "CVE feed unavailable",
            }
            continue
        if k8s_version not in feed_cache:
            feed_cache[k8s_version] = parse_k8s_cve_feed(cve_feed, k8s_version) or []
        k8s_findings = feed_cache[k8s_version]
        k3s_found = affecting_advisories(advisories, version) if advisories is not None else []
        critical = sum(1 for f in k8s_findings if f["severity"] == "critical")
        high = sum(1 for f in k8s_findings if f["severity"] == "high")
        fixable = sum(1 for f in k8s_findings if f["fixed"])
        for advisory, vulnerability in k3s_found:
            severity = (advisory.get("severity") or "").lower()
            if severity == "moderate":
                severity = "medium"
            if severity == "critical":
                critical += 1
            elif severity == "high":
                high += 1
            patched = (vulnerability.get("patched_versions") or "").strip()
            if patched and patched != "?":
                fixable += 1
        lines = []
        for finding in k8s_findings[:5]:
            fixed = f", fixed in {finding['fixed']}" if finding["fixed"] else ""
            lines.append(
                (
                    f"  k3s ({version}): {finding['id']} "
                    f"({finding['severity']}{fixed}) - {finding['summary']} {finding['url']}"
                ).rstrip()
            )
        if len(k8s_findings) > 5:
            lines.append(f"  k3s ({version}): ... and {len(k8s_findings) - 5} more")
        for index, (advisory, vulnerability) in enumerate(k3s_found):
            if index >= 5:
                lines.append(f"  k3s ({version}): ... and {len(k3s_found) - index} more")
                break
            ident = advisory.get("cve_id") or advisory.get("ghsa_id")
            severity = advisory.get("severity", "unknown")
            patched = (vulnerability.get("patched_versions") or "?").strip()
            lines.append(
                (
                    f"  k3s ({version}): {ident} ({severity}, fixed in {patched}) - "
                    f"{advisory.get('summary', '')} {advisory.get('html_url', '')}"
                ).rstrip()
            )
        parts = []
        if critical:
            parts.append(f"{critical} critical")
        if high:
            parts.append(f"{high} high")
        if not parts:
            parts.append("no known security advisories")
        data[name] = {
            "critical": critical,
            "high": high,
            "fixable": fixable,
            "failed": False,
            "details": lines,
            "risk": ", ".join(parts),
        }
    return data


# ---------------------------------------------------------------------------
# Trivy
# ---------------------------------------------------------------------------

_vuln_cache = {}


def trivy_vulns(image):
    if image in _vuln_cache:
        return _vuln_cache[image]
    if not shutil.which("trivy"):
        _vuln_cache[image] = None
        return None
    result = run(
        [
            "trivy",
            "image",
            "--quiet",
            "--format",
            "json",
            "--severity",
            "HIGH,CRITICAL",
            "--scanners",
            "vuln",
            "--no-progress",
            image,
        ],
        300,
    )
    if result.returncode != 0:
        _vuln_cache[image] = None
        return None
    try:
        data = json.loads(result.stdout)
    except Exception:
        _vuln_cache[image] = None
        return None
    found = {}
    for scan in data.get("Results", []):
        for vuln in scan.get("Vulnerabilities") or []:
            ident = vuln.get("VulnerabilityID")
            if not ident:
                continue
            title = (vuln.get("Title") or "").strip()
            if not title:
                description = " ".join((vuln.get("Description") or "").split())
                title = (
                    description[:140].rstrip() + "..."
                    if len(description) > 140
                    else description
                )
            package = (vuln.get("PkgName") or "").strip()
            installed = (vuln.get("InstalledVersion") or "").strip()
            fixed = (vuln.get("FixedVersion") or "").strip()
            references = vuln.get("References") or []
            url = (vuln.get("PrimaryURL") or "").strip()
            if not url and references:
                url = (references[0] or "").strip()
            entry = found.get(ident)
            if not entry:
                entry = {
                    "id": ident,
                    "severity": (vuln.get("Severity") or "").lower(),
                    "fixed": fixed,
                    "packages": set(),
                    "installed": set(),
                    "title": title,
                    "url": url,
                }
                found[ident] = entry
            else:
                if entry["severity"] != "critical" and entry["severity"] != "high":
                    entry["severity"] = (vuln.get("Severity") or "").lower()
                elif (vuln.get("Severity") or "").lower() == "critical":
                    entry["severity"] = "critical"
                if not entry["fixed"] and fixed:
                    entry["fixed"] = fixed
                if not entry["title"] and title:
                    entry["title"] = title
                if not entry["url"] and url:
                    entry["url"] = url
            if package:
                entry["packages"].add(package)
            if installed:
                entry["installed"].add(installed)
    for entry in found.values():
        entry["package"] = ", ".join(sorted(entry.pop("packages")))
        entry["installed"] = ", ".join(sorted(entry.pop("installed")))
    vulns = sorted(
        found.values(),
        key=lambda item: (0 if item["severity"] == "critical" else 1, item["id"]),
    )
    _vuln_cache[image] = vulns
    return vulns


def scan_images(images):
    if not images:
        return
    if not shutil.which("trivy"):
        print("Warning: trivy is not on PATH; run 'mise install'.", file=sys.stderr)
        return
    progress(
        f"Scanning {len(images)} images with Trivy (HIGH and CRITICAL only)..."
    )
    # Trivy uses a single file cache with a lock, so scans must run one at a time.
    ordered = sorted(images)
    for index, image in enumerate(ordered, start=1):
        started = time.monotonic()
        vulns = trivy_vulns(image)
        elapsed = time.monotonic() - started
        suffix = " scan failed" if vulns is None else ""
        progress_step(index, len(ordered), f"{image}{suffix}", elapsed)


def tally_image_vulns(images):
    critical = 0
    high = 0
    fixable = 0
    failed = False
    lines = []
    for image in images:
        vulns = trivy_vulns(image)
        if vulns is None:
            failed = True
            continue
        for vuln in vulns:
            if vuln["severity"] == "critical":
                critical += 1
            elif vuln["severity"] == "high":
                high += 1
            if vuln["fixed"]:
                fixable += 1
        for vuln in vulns[:5]:
            meta_parts = [vuln["severity"]]
            package = vuln.get("package", "")
            installed = vuln.get("installed", "")
            if package:
                package_text = package + (f" {installed}" if installed else "")
                meta_parts.append(f"package {package_text}")
            if vuln["fixed"]:
                meta_parts.append(f"fixed in {vuln['fixed']}")
            line = f"  [{image}]: {vuln['id']} ({', '.join(meta_parts)})"
            if vuln.get("title"):
                line += f" - {vuln['title']}"
            if vuln.get("url"):
                line += f" {vuln['url']}"
            lines.append(line.rstrip())
        if len(vulns) > 5:
            lines.append(f"  [{image}]: ... and {len(vulns) - 5} more")
    return critical, high, fixable, failed, lines


# ---------------------------------------------------------------------------
# Risk and output
# ---------------------------------------------------------------------------

RISK_ORDER = {"critical": 0, "high": 1, "medium": 2, "low": 3}
EXPOSURE_ORDER = {"public": 0, "vpn": 1, "vpn+authelia": 2, "internal": 3, "node": 4}


def penetration_risk(exposure, host, critical, high, fixable, outdated):
    total = critical + high
    if exposure == "public":
        if critical > 0 or (high > 0 and fixable > 0):
            return "critical"
        if high > 0 or (host and total > 0):
            return "high"
        if outdated:
            return "medium"
        return "low"
    if exposure == "node":
        if critical > 0 or (high > 0 and fixable > 0):
            return "high"
        if high > 0:
            return "medium"
        if outdated:
            return "medium"
        return "low"
    if host and total > 0:
        return "high"
    if exposure == "vpn":
        if critical > 0:
            return "high"
        if high > 0:
            return "medium"
        return "low"
    if exposure == "vpn+authelia":
        if total > 0:
            return "medium"
        return "low"
    if exposure == "internal":
        if critical > 0:
            return "medium"
        if high > 0 and fixable > 0:
            return "medium"
        return "low"
    return "low"


def workload_status_display(workload, image_results):
    images = list(dict.fromkeys(c["image"] for c in workload["containers"]))
    names = {}
    for container in workload["containers"]:
        names.setdefault(container["image"], container["name"])
    results = [image_results[image] for image in images]
    statuses = {result["status"] for result in results}
    if "outdated" in statuses:
        status = "outdated"
    elif statuses == {"up to date"}:
        status = "up to date"
    else:
        status = "unknown"
    if len(images) == 1:
        deployed = results[0]["tag"]
        latest = results[0]["latest"]
    else:
        deployed = ", ".join(
            f"{names[image]}:{result['tag']}"
            for image, result in zip(images, results)
        )
        latest = ", ".join(
            f"{names[image]}:{result['latest']}"
            for image, result in zip(images, results)
        )
    return status, deployed, latest, images


def print_table(headers, rows):
    if not rows:
        return
    widths = [len(h) for h in headers]
    for row in rows:
        for index, cell in enumerate(row):
            widths[index] = max(widths[index], len(str(cell)))
    fmt = "  ".join(f"{{:<{w}}}" for w in widths)
    print(fmt.format(*headers).rstrip())
    print("  ".join("-" * w for w in widths))
    for row in rows:
        print(fmt.format(*[str(cell) for cell in row]).rstrip())


def format_vulns(critical, high, fixable, failed):
    if critical == 0 and high == 0 and failed:
        return "scan failed"
    if critical == 0 and high == 0:
        return "none"
    parts = []
    if critical:
        parts.append(f"{critical} critical")
    if high:
        parts.append(f"{high} high")
    text = ", ".join(parts)
    if fixable:
        text += f" ({fixable} fixable)"
    return text


def print_exposure_summary(rows):
    public = sorted({r["service"] for r in rows if r["exposure"] == "public"})
    vpn_direct = sorted(
        {r["service"] for r in rows if r["exposure"] == "vpn"}
    )
    host_rows = sorted(
        {f"{r['namespace']}/{r['service']} ({', '.join(r['host_flags'])})"
         for r in rows if r["host_flags"] and r["kind"] != "node"}
    )
    print()
    print("Exposure summary:")
    print(f"  public: {', '.join(public) if public else '(none)'}")
    print(
        "  vpn without Authelia: "
        + (", ".join(vpn_direct) if vpn_direct else "(none)")
    )
    print(
        "  host access: " + (", ".join(host_rows) if host_rows else "(none)")
    )
    policies = k8s_json("get", "networkpolicy", "-A", "-o", "json").get("items", [])
    if not policies:
        print(
            "  network: no NetworkPolicy found; a compromised pod can reach all cluster services."
        )


def main():
    progress("Checking k3s nodes and release channels...")
    nodes = k3s_nodes()
    latest_k3s = k3s_latest()
    release_tags = k3s_release_tags()
    progress("Checking Fedora CoreOS nodes and release stream...")
    os_nodes = node_os_nodes()
    latest_coreos = fedora_coreos_latest()
    progress("Loading Helm chart sources...")
    sources = chart_sources()
    releases = helm_releases(sources)
    progress("Reading workloads from the cluster...")
    workloads = inventory_workloads()
    progress("Done reading cluster inventory.")

    k3s_rows = []
    for name, version in nodes:
        branch_latest = k3s_latest_branch(version, release_tags) or "unknown"
        if not latest_k3s:
            status = "unknown"
        else:
            status = "up to date" if same_version(version, latest_k3s) else "outdated"
        k3s_rows.append(
            {
                "service": "k3s",
                "instance": name,
                "deployed": version,
                "latest": latest_k3s or "unknown",
                "branch": branch_latest,
                "status": status,
            }
        )

    os_rows = []
    for node in os_nodes:
        if not latest_coreos or node["version"] == "unknown":
            os_status = "unknown"
        else:
            os_status = (
                "up to date"
                if same_version(node["version"], latest_coreos)
                else "outdated"
            )
        os_rows.append(
            {
                "service": "fedora-coreos",
                "instance": node["name"],
                "deployed": node["version"],
                "latest": latest_coreos or "unknown",
                "status": os_status,
                "image": (
                    f"{FEDORA_COREOS_IMAGE}:{node['version']}"
                    if node["version"] != "unknown"
                    else None
                ),
            }
        )

    if not SECURITY:
        outdated_nodes = [
            row for row in k3s_rows if SHOW_ALL or row["status"] != "up to date"
        ]
        if outdated_nodes:
            print("K3s nodes:")
            print_table(
                ["SERVICE", "INSTANCE", "DEPLOYED", "LATEST", "LATEST BRANCH", "STATUS"],
                [
                    (
                        row["service"],
                        row["instance"],
                        row["deployed"],
                        row["latest"],
                        row["branch"],
                        row["status"],
                    )
                    for row in outdated_nodes
                ],
            )
            print()
        hidden_nodes = len(k3s_rows) - len(outdated_nodes)
        if hidden_nodes:
            print(f"{hidden_nodes} k3s node(s) up to date hidden (use --all to show them).")

        shown_os = [
            row for row in os_rows if SHOW_ALL or row["status"] != "up to date"
        ]
        if shown_os:
            print("Node OS:")
            print_table(
                ["SERVICE", "INSTANCE", "DEPLOYED", "LATEST", "STATUS"],
                [
                    (
                        row["service"],
                        row["instance"],
                        row["deployed"],
                        row["latest"],
                        row["status"],
                    )
                    for row in shown_os
                ],
            )
            print()
        hidden_os = len(os_rows) - len(shown_os)
        if hidden_os:
            print(
                f"{hidden_os} node OS entry(ies) up to date hidden (use --all to show them)."
            )

        unique_images = sorted(
            {c["image"] for w in workloads for c in w["containers"]}
        )
        prefetch_image_tags(unique_images)
        image_results = {image: image_outdated(image) for image in unique_images}

        service_rows = []
        for workload in workloads:
            status, deployed, latest, _ = workload_status_display(
                workload, image_results
            )
            service_rows.append(
                {
                    "service": workload["name"],
                    "namespace": workload["namespace"],
                    "deployed": deployed,
                    "latest": latest,
                    "status": status,
                }
            )
        if SHOW_ALL:
            shown_services = service_rows
        else:
            shown_services = [row for row in service_rows if row["status"] == "outdated"]
        if shown_services:
            print("Services:")
            print_table(
                ["SERVICE", "NAMESPACE", "DEPLOYED", "LATEST", "STATUS"],
                [
                    (r["service"], r["namespace"], r["deployed"], r["latest"], r["status"])
                    for r in sorted(shown_services, key=lambda r: (r["namespace"], r["service"]))
                ],
            )
            print()
        counts = Counter(row["status"] for row in service_rows)
        hidden_services = len(service_rows) - len(shown_services)
        if hidden_services:
            print(
                f"{hidden_services} service(s) hidden "
                f"({counts.get('up to date', 0)} up to date, {counts.get('unknown', 0)} unknown; "
                "use --all to show them)."
            )

        shown_charts = [
            r for r in releases if SHOW_ALL or r["status"] == "outdated"
        ]
        if shown_charts:
            print()
            print("Helm charts:")
            print_table(
                ["RELEASE", "NAMESPACE", "DEPLOYED", "LATEST", "STATUS"],
                [
                    (
                        r["name"],
                        r["namespace"],
                        r["display"],
                        r["latest_display"],
                        r["status"],
                    )
                    for r in shown_charts
                ],
            )
        hidden_charts = len(releases) - len(shown_charts)
        if hidden_charts:
            chart_counts = Counter(r["status"] for r in releases)
            print(
                f"\n{hidden_charts} Helm chart(s) hidden "
                f"({chart_counts.get('up to date', 0)} up to date, "
                f"{chart_counts.get('unknown', 0)} unknown; use --all to show them)."
            )
        if not k3s_rows and not service_rows and not releases:
            print("No components found (check kubectl and helm access).")
        return

    # Security mode.
    progress("Loading Kubernetes CVE feed and k3s security advisories...")
    node_security = node_security_data(nodes)
    progress("Mapping Ingress rules and exposure...")
    services_by_ns, routes_by_service = exposure_maps()

    unique_images = sorted(
        {c["image"] for w in workloads for c in w["containers"]}
    )
    os_images = sorted(
        {row["image"] for row in os_rows if row.get("image")}
    )
    prefetch_image_tags(unique_images)
    progress("Comparing image versions...")
    image_results = {image: image_outdated(image) for image in unique_images}
    scan_images(sorted(set(unique_images) | set(os_images)))
    progress("Building the security report...")

    rows = []
    details = []

    for node in k3s_rows:
        name = node["instance"]
        sec = node_security.get(name, {})
        critical = sec.get("critical", 0)
        high = sec.get("high", 0)
        fixable = sec.get("fixable", 0)
        failed = sec.get("failed", False)
        outdated = node["status"] == "outdated"
        risk = penetration_risk("node", True, critical, high, fixable, outdated)
        rows.append(
            {
                "kind": "node",
                "service": "k3s",
                "namespace": "cluster",
                "instance": name,
                "exposure": "node",
                "exposure_display": "node",
                "host_flags": [],
                "deployed": node["deployed"],
                "latest": node["latest"],
                "status": node["status"],
                "critical": critical,
                "high": high,
                "fixable": fixable,
                "failed": failed,
                "vulns": format_vulns(critical, high, fixable, failed),
                "risk": risk,
                "details": sec.get("details", []),
            }
        )

    for os_row in os_rows:
        image = os_row.get("image")
        critical, high, fixable, failed, row_details = tally_image_vulns(
            [image] if image else []
        )
        if not image:
            failed = True
        outdated = os_row["status"] == "outdated"
        risk = penetration_risk("node", True, critical, high, fixable, outdated)
        rows.append(
            {
                "kind": "os",
                "service": os_row["service"],
                "namespace": "cluster",
                "instance": os_row["instance"],
                "exposure": "node",
                "exposure_display": "node",
                "host_flags": [],
                "deployed": os_row["deployed"],
                "latest": os_row["latest"],
                "status": os_row["status"],
                "critical": critical,
                "high": high,
                "fixable": fixable,
                "failed": failed,
                "vulns": format_vulns(critical, high, fixable, failed),
                "risk": risk,
                "details": row_details,
            }
        )

    for workload in workloads:
        status, deployed, latest, images = workload_status_display(
            workload, image_results
        )

        exposure, hosts = workload_exposure(
            workload, services_by_ns, routes_by_service
        )
        host = bool(workload["host_flags"])
        exposure_display = exposure + (" (host)" if host else "")

        critical, high, fixable, failed, row_details = tally_image_vulns(images)
        outdated = status == "outdated"
        risk = penetration_risk(
            exposure, host, critical, high, fixable, outdated
        )
        if failed and exposure == "public" and risk == "low":
            risk = "medium"
        rows.append(
            {
                "kind": "workload",
                "service": workload["name"],
                "namespace": workload["namespace"],
                "instance": workload["name"],
                "exposure": exposure,
                "exposure_display": exposure_display,
                "host_flags": workload["host_flags"],
                "hosts": hosts,
                "deployed": deployed,
                "latest": latest,
                "status": status,
                "critical": critical,
                "high": high,
                "fixable": fixable,
                "failed": failed,
                "vulns": format_vulns(critical, high, fixable, failed),
                "risk": risk,
                "details": row_details,
                "release": workload["release"],
                "release_namespace": workload["release_namespace"],
            }
        )

    def actionable(row):
        return (
            row["status"] == "outdated"
            or row["critical"] + row["high"] > 0
            or row["failed"]
            or row["risk"] in ("critical", "high", "medium")
        )

    shown = rows if SHOW_ALL else [row for row in rows if actionable(row)]
    shown.sort(
        key=lambda row: (
            RISK_ORDER.get(row["risk"], 9),
            EXPOSURE_ORDER.get(row["exposure"], 9),
            row["namespace"],
            row["service"],
        )
    )

    if shown:
        print_table(
            ["SERVICE", "NAMESPACE", "EXPOSURE", "DEPLOYED", "LATEST", "STATUS", "CVES", "PENETRATION"],
            [
                (
                    row["service"],
                    row["namespace"],
                    row["exposure_display"],
                    row["deployed"],
                    row["latest"],
                    row["status"],
                    row["vulns"],
                    row["risk"],
                )
                for row in shown
            ],
        )
        seen_details = set()
        for row in shown:
            for line in row["details"]:
                if line not in seen_details:
                    seen_details.add(line)
                    details.append(line)
        if details:
            print()
            print("Details:")
            for line in details:
                print(line)
        hidden = len(rows) - len(shown)
        if hidden:
            print()
            print(
                f"{hidden} service(s) hidden (up to date or no known HIGH/CRITICAL CVE; "
                "use --all to show them)."
            )
    else:
        print("No outdated or vulnerable services found.")

    shown_charts = [r for r in releases if r["status"] == "outdated"]
    if shown_charts:
        print()
        print("Outdated Helm charts:")
        print_table(
            ["RELEASE", "NAMESPACE", "DEPLOYED", "LATEST"],
            [
                (r["name"], r["namespace"], r["display"], r["latest_display"])
                for r in shown_charts
            ],
        )

    print_exposure_summary(rows)


if __name__ == "__main__":
    main()
