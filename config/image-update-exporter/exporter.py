#!/usr/bin/env python3
"""Image update exporter for Kubernetes workloads.

Lists container images used by workloads, queries OCI registries for the latest
matching tag, and serves Prometheus metrics on /metrics.
"""

import concurrent.futures
import json
import os
import re
import ssl
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Lock, Thread

REFRESH_INTERVAL = int(os.environ.get("REFRESH_INTERVAL", "3600"))
TAG_CACHE_TTL = int(os.environ.get("TAG_CACHE_TTL", "21600"))
MAX_REPO_SECONDS = int(os.environ.get("MAX_REPO_SECONDS", "25"))
LISTEN = os.environ.get("LISTEN", "0.0.0.0:9302")
USER_AGENT = "homelab-image-update-exporter/1.0"

SA_TOKEN_PATH = "/var/run/secrets/kubernetes.io/serviceaccount/token"
SA_CA_PATH = "/var/run/secrets/kubernetes.io/serviceaccount/ca.crt"
KUBE_API = "https://kubernetes.default.svc"
MAX_TAG_PAGES = 40

DATE_TAG_RE = re.compile(r"^(\d{4})\.(\d{2})\.(\d{2})(?:-(.*))?$")
# Accept tags with at least two numeric parts, such as 3.13-alpine or 18.4.
SEMVER_TAG_RE = re.compile(r"^(v?)(\d+(?:\.\d+)+)(.*)$")

KUBE_SSL_CONTEXT = (
    ssl.create_default_context(cafile=SA_CA_PATH)
    if os.path.exists(SA_CA_PATH)
    else ssl.create_default_context()
)

_lock = Lock()
_tag_cache_lock = Lock()
_tag_cache = {}
_data = {}
_last_success = 0


def parse_image(ref):
    digest = None
    name_with_tag = ref
    if "@" in ref:
        name_with_tag, digest = ref.split("@", 1)
    slash = name_with_tag.rfind("/")
    colon = name_with_tag.rfind(":")
    if colon > slash:
        name = name_with_tag[:colon]
        tag = name_with_tag[colon + 1 :]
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


def normalize_image(ref):
    info = parse_image(ref)
    registry = info["registry"]
    repo = info["repo"]
    if registry in ("docker.io", "index.docker.io", "registry-1.docker.io"):
        registry = "index.docker.io"
        if "/" not in repo:
            repo = "library/" + repo
    return registry, repo, info["tag"]


def display_registry(registry):
    return "docker.io" if registry == "index.docker.io" else registry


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
    date_match = DATE_TAG_RE.match(tag)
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
    semver_match = SEMVER_TAG_RE.match(tag)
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

    endpoint = "registry-1.docker.io" if registry == "index.docker.io" else registry
    base = f"https://{endpoint}"
    headers = {"User-Agent": USER_AGENT}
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
    started = time.monotonic()
    try:
        for _ in range(MAX_TAG_PAGES):
            if time.monotonic() - started > MAX_REPO_SECONDS:
                raise TimeoutError("tag listing took more than %ds" % MAX_REPO_SECONDS)
            data, response_headers, final_url = request(next_url)
            tags.extend(data.get("tags") or [])
            link = response_headers.get("Link") or ""
            match = re.search(r'<([^>]+)>;\s*rel="next"', link)
            if not match:
                break
            next_url = urllib.parse.urljoin(final_url, match.group(1))
    except Exception as exc:
        print(
            "[exporter] registry request failed for %s: %s" % (cache_key, exc),
            flush=True,
        )
        tags = None

    with _tag_cache_lock:
        _tag_cache[cache_key] = {"time": now, "tags": tags}
    return tags


def k8s_get(path):
    with open(SA_TOKEN_PATH, encoding="utf-8") as handle:
        token = handle.read().strip()
    req = urllib.request.Request(
        KUBE_API + path,
        headers={
            "Authorization": "Bearer " + token,
            "Accept": "application/json",
            "User-Agent": USER_AGENT,
        },
    )
    with urllib.request.urlopen(req, timeout=30, context=KUBE_SSL_CONTEXT) as resp:
        return json.loads(resp.read().decode())


def k8s_list_all(path):
    items = []
    next_path = path
    while next_path:
        data = k8s_get(next_path)
        items.extend(data.get("items") or [])
        continue_token = (data.get("metadata") or {}).get("continue")
        if not continue_token:
            break
        separator = "&" if "?" in path else "?"
        next_path = path + separator + urllib.parse.urlencode({"continue": continue_token})
    return items


def pod_spec_images(pod_spec):
    images = set()
    for key in ("containers", "initContainers"):
        for container in pod_spec.get(key) or []:
            image = container.get("image")
            if image:
                images.add(image)
    return images


def workload_images(item, kind):
    if kind == "CronJob":
        spec = (
            item.get("spec", {})
            .get("jobTemplate", {})
            .get("spec", {})
            .get("template", {})
            .get("spec", {})
        )
    else:
        spec = item.get("spec", {}).get("template", {}).get("spec", {})
    return pod_spec_images(spec)


def collect_images():
    images = set()
    sources = [
        ("/apis/apps/v1/deployments", "Deployment"),
        ("/apis/apps/v1/statefulsets", "StatefulSet"),
        ("/apis/apps/v1/daemonsets", "DaemonSet"),
        ("/apis/batch/v1/cronjobs", "CronJob"),
    ]
    for path, kind in sources:
        for item in k8s_list_all(path):
            namespace = (item.get("metadata") or {}).get("namespace")
            if not namespace:
                continue
            for ref in workload_images(item, kind):
                registry, repo, tag = normalize_image(ref)
                images.add((namespace, registry, repo, tag))

    for pod in k8s_list_all("/api/v1/pods"):
        if (pod.get("status") or {}).get("phase") in ("Succeeded", "Failed"):
            continue
        namespace = (pod.get("metadata") or {}).get("namespace")
        if not namespace:
            continue
        for ref in pod_spec_images(pod.get("spec") or {}):
            registry, repo, tag = normalize_image(ref)
            images.add((namespace, registry, repo, tag))
    return sorted(images)


def refresh():
    global _data, _last_success
    try:
        images = collect_images()
    except Exception as exc:
        print("[exporter] Kubernetes API failed: %s" % exc, flush=True)
        return

    comparable = [image for image in images if tag_layout(image[3])]
    repos = sorted({(registry, repo) for _, registry, repo, _ in comparable})
    print(
        "[exporter] checking %d images (%d with a comparable tag) across %d registries"
        % (len(images), len(comparable), len(repos)),
        flush=True,
    )
    if repos:
        with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
            futures = {
                pool.submit(oci_tags, registry, repo): (registry, repo)
                for registry, repo in repos
            }
            done = 0
            for future in concurrent.futures.as_completed(futures):
                future.result()
                done += 1
                if done % 10 == 0 or done == len(futures):
                    print(
                        "[exporter] queried %d/%d registries" % (done, len(futures)),
                        flush=True,
                    )

    previous = _data
    entries = {}
    for namespace, registry, repo, tag in images:
        key = (namespace, registry, repo, tag)
        layout = tag_layout(tag)
        if not layout:
            entries[key] = {
                "latest_tag": "unknown",
                "proposed_image": "unknown",
                "status": "unknown",
            }
            continue
        tags = oci_tags(registry, repo)
        if tags is None:
            if key in previous:
                entries[key] = previous[key]
            else:
                entries[key] = {
                    "latest_tag": "unknown",
                    "proposed_image": "unknown",
                    "status": "unknown",
                }
            continue
        status, latest_tag = select_latest_tag(tag, tags)
        if status == "unknown":
            proposed_image = "unknown"
        else:
            proposed_image = "%s/%s:%s" % (display_registry(registry), repo, latest_tag)
        entries[key] = {
            "latest_tag": latest_tag,
            "proposed_image": proposed_image,
            "status": status,
        }

    with _lock:
        _data = entries
        _last_success = int(time.time())

    counts = {}
    for entry in entries.values():
        counts[entry["status"]] = counts.get(entry["status"], 0) + 1
    print(
        "[exporter] refreshed %d images: %s"
        % (len(entries), ", ".join(f"{k}={v}" for k, v in sorted(counts.items()))),
        flush=True,
    )


def _loop():
    while True:
        refresh()
        time.sleep(REFRESH_INTERVAL)


def _esc(value):
    return (
        str(value)
        .replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\n", "\\n")
    )


def render_metrics():
    with _lock:
        entries = sorted(_data.items())
        last_success = _last_success

    lines = [
        "# HELP homelab_image_update_info Image version check result for a namespace and image.",
        "# TYPE homelab_image_update_info gauge",
    ]
    for (namespace, registry, repo, tag), entry in entries:
        labels = (
            'namespace="%s",image_registry="%s",image_repository="%s",image_tag="%s",'
            'latest_tag="%s",proposed_image="%s",status="%s"'
            % (
                _esc(namespace),
                _esc(registry),
                _esc(repo),
                _esc(tag),
                _esc(entry["latest_tag"]),
                _esc(entry["proposed_image"]),
                _esc(entry["status"]),
            )
        )
        lines.append("homelab_image_update_info{%s} 1" % labels)

    lines += [
        "# HELP homelab_image_update_available 1 when a newer tag is available, 0 otherwise.",
        "# TYPE homelab_image_update_available gauge",
    ]
    for (namespace, registry, repo, tag), entry in entries:
        labels = (
            'namespace="%s",image_registry="%s",image_repository="%s",image_tag="%s",'
            'latest_tag="%s",proposed_image="%s",status="%s"'
            % (
                _esc(namespace),
                _esc(registry),
                _esc(repo),
                _esc(tag),
                _esc(entry["latest_tag"]),
                _esc(entry["proposed_image"]),
                _esc(entry["status"]),
            )
        )
        value = 1 if entry["status"] == "outdated" else 0
        lines.append("homelab_image_update_available{%s} %d" % (labels, value))

    lines += [
        "# HELP homelab_image_update_last_success_timestamp_seconds Unix timestamp of the last successful refresh.",
        "# TYPE homelab_image_update_last_success_timestamp_seconds gauge",
        "homelab_image_update_last_success_timestamp_seconds %d" % last_success,
    ]
    return "\n".join(lines) + "\n"


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/metrics":
            body = render_metrics().encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; version=0.0.4")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        elif self.path == "/healthz":
            body = b"ok\n"
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        else:
            self.send_response(404)
            self.end_headers()

    def log_message(self, fmt, *args):
        pass


def main():
    Thread(target=_loop, daemon=True).start()
    host, port = LISTEN.rsplit(":", 1)
    server = ThreadingHTTPServer((host, int(port)), Handler)
    print("[exporter] listening on %s" % LISTEN, flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
