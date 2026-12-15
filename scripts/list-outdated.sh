#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

python3 - "$@" << 'PYEOF'
import json
import re
import shutil
import subprocess
import sys
import urllib.request
from collections import Counter

SECURITY = "--security" in sys.argv[1:]

K3S_CHANNELS_URL = "https://update.k3s.io/v1-release/channels"
K3S_ADVISORIES_URL = "https://api.github.com/repos/k3s-io/k3s/security-advisories?per_page=100"
K3S_RELEASES_URL = "https://api.github.com/repos/k3s-io/k3s/releases?per_page=100"
K8S_CVE_FEED_URL = "https://kubernetes.io/docs/reference/issues-security/official-cve-feed/index.json"
TRAEFIK_REPO = "https://traefik.github.io/charts"


def run(cmd, timeout=60):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except Exception:
        return subprocess.CompletedProcess(cmd, 1, "", "")


def fetch_json(url):
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "homelab-list-outdated"})
        with urllib.request.urlopen(req, timeout=15) as resp:
            return json.loads(resp.read().decode())
    except Exception:
        return None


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


def k3s_nodes():
    result = run(["kubectl", "get", "nodes", "-o", "json"])
    if result.returncode != 0:
        return []
    try:
        data = json.loads(result.stdout)
    except Exception:
        return []
    nodes = []
    for node in data.get("items", []):
        name = node.get("metadata", {}).get("name", "")
        short = name.split(".")[0]
        version = node.get("status", {}).get("nodeInfo", {}).get("kubeletVersion", "unknown")
        nodes.append((short, version))
    return sorted(nodes)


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


def traefik_releases():
    result = run(["helm", "list", "-n", "traefik", "-o", "json"], 30)
    if result.returncode != 0:
        return []
    try:
        items = json.loads(result.stdout)
    except Exception:
        return []
    releases = []
    for item in items:
        if item.get("status") not in (None, "deployed"):
            continue
        chart = item.get("chart", "")
        match = re.match(r"^(.*)-([0-9][^-]*)$", chart)
        version = match.group(2) if match else chart
        releases.append({
            "name": item.get("name"),
            "chart": version,
            "app": item.get("app_version", "unknown"),
        })
    return sorted(releases, key=lambda r: r["name"] or "")


def traefik_latest_chart():
    run(["helm", "repo", "add", "traefik", TRAEFIK_REPO, "--force-update"], 60)
    run(["helm", "repo", "update", "traefik"], 60)
    result = run(["helm", "search", "repo", "traefik/traefik", "--versions", "-o", "json"], 30)
    if result.returncode != 0:
        return None
    try:
        items = json.loads(result.stdout)
    except Exception:
        return None
    if not items:
        return None
    return max(items, key=lambda x: parse_version(x.get("version", "0")))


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
    if re.search(r"\bprior to\b", prefix, re.I) and not re.match(r"^(<=|>=|<|>|=)", expression):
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
                candidates.append((parsed, found if found.startswith("v") else "v" + found))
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
        findings.append({
            "id": ident,
            "severity": parse_severity(text),
            "fixed": fixed_version(text, version),
            "summary": summary_text(text),
            "url": item.get("url", ""),
        })
    return findings


def split_image(image):
    if "@" in image:
        return tuple(image.split("@", 1))
    slash = image.rfind("/")
    colon = image.rfind(":")
    if colon > slash:
        return image[:colon], image[colon + 1:]
    return image, "latest"


def traefik_pod_images(release_names):
    result = run(["kubectl", "get", "pods", "-n", "traefik", "-o", "json"])
    if result.returncode != 0:
        return {}
    try:
        data = json.loads(result.stdout)
    except Exception:
        return {}
    names = sorted(release_names, key=len, reverse=True)
    images = {name: [] for name in release_names}
    for pod in data.get("items", []):
        if pod.get("status", {}).get("phase") != "Running":
            continue
        pod_name = pod.get("metadata", {}).get("name", "")
        release = next((n for n in names if pod_name.startswith(n + "-")), None)
        if not release:
            continue
        for container in pod.get("spec", {}).get("containers", []):
            image = container.get("image")
            if image and image not in images[release]:
                images[release].append(image)
    return images


def trivy_vulns(image, cache):
    if image in cache:
        return cache[image]
    if not shutil.which("trivy"):
        cache[image] = None
        return None
    result = run([
        "trivy", "image", "--quiet", "--format", "json",
        "--severity", "HIGH,CRITICAL", "--scanners", "vuln",
        "--no-progress", image,
    ], 300)
    if result.returncode != 0:
        cache[image] = None
        return None
    try:
        data = json.loads(result.stdout)
    except Exception:
        cache[image] = None
        return None
    vulns = []
    for scan in data.get("Results", []):
        for vuln in scan.get("Vulnerabilities") or []:
            vulns.append({
                "id": vuln.get("VulnerabilityID", "unknown"),
                "severity": (vuln.get("Severity") or "").lower(),
                "fixed": vuln.get("FixedVersion", ""),
            })
    cache[image] = vulns
    return vulns


def print_table(headers, rows):
    widths = [len(h) for h in headers]
    for row in rows:
        for i, cell in enumerate(row):
            widths[i] = max(widths[i], len(str(cell)))
    fmt = "  ".join(f"{{:<{w}}}" for w in widths)
    print(fmt.format(*headers).rstrip())
    print("  ".join("-" * w for w in widths))
    for row in rows:
        print(fmt.format(*[str(c) for c in row]).rstrip())


def main():
    nodes = k3s_nodes()
    latest_k3s = k3s_latest()
    release_tags = k3s_release_tags()
    releases = traefik_releases()
    latest_chart = traefik_latest_chart()

    if not SECURITY:
        rows = []
        for name, version in nodes:
            latest = latest_k3s or "unknown"
            branch_latest = k3s_latest_branch(version, release_tags) or "unknown"
            if not latest_k3s:
                status = "unknown"
            else:
                status = "up to date" if same_version(version, latest_k3s) else "outdated"
            rows.append(("k3s", name, version, latest, branch_latest, status))
        for release in releases:
            deployed = f"{release['chart']} ({release['app']})"
            if latest_chart:
                latest = f"{latest_chart.get('version')} ({latest_chart.get('app_version')})"
                same_chart = release["chart"] == latest_chart.get("version")
                same_app = release["app"] == latest_chart.get("app_version")
                status = "up to date" if same_chart and same_app else "outdated"
            else:
                latest = "unknown"
                status = "unknown"
            rows.append(("traefik", release["name"], deployed, latest, "-", status))
        if not rows:
            print("No components found (check kubectl and helm access).")
            return
        print_table(
            ["SERVICE", "INSTANCE", "DEPLOYED", "LATEST", "LATEST BRANCH", "STATUS"],
            rows,
        )
        return

    if not shutil.which("trivy"):
        print("Warning: trivy is not on PATH; run 'mise install'.", file=sys.stderr)

    rows = []
    details = []
    seen_details = set()

    def add_detail(message):
        if message not in seen_details:
            seen_details.add(message)
            details.append(message)

    advisories = k3s_advisories()
    cve_feed = fetch_json(K8S_CVE_FEED_URL)
    feed_cache = {}
    for name, version in nodes:
        k8s_version = extract_k8s_version(version)
        if cve_feed is None or not k8s_version:
            risk = "unknown (Kubernetes CVE feed unavailable)"
            rows.append(("k3s", name, version, risk))
            continue
        if k8s_version not in feed_cache:
            feed_cache[k8s_version] = parse_k8s_cve_feed(cve_feed, k8s_version) or []
        k8s_findings = feed_cache[k8s_version]
        k3s_found = affecting_advisories(advisories, version) if advisories is not None else []
        if not k8s_findings and not k3s_found:
            if advisories is None:
                risk = "no known Kubernetes CVEs (k3s advisories unavailable)"
            else:
                risk = "no known security advisories"
        else:
            parts = []
            if k8s_findings:
                counts = Counter(finding["severity"] for finding in k8s_findings)
                severity_text = ", ".join(
                    f"{count} {severity}" for severity, count in sorted(counts.items())
                )
                noun = "CVE" if len(k8s_findings) == 1 else "CVEs"
                parts.append(f"{len(k8s_findings)} Kubernetes {noun} ({severity_text})")
            if k3s_found:
                noun = "advisory" if len(k3s_found) == 1 else "advisories"
                parts.append(f"{len(k3s_found)} k3s {noun}")
            risk = "; ".join(parts)
            for finding in k8s_findings:
                fixed = f", fixed in {finding['fixed']}" if finding["fixed"] else ""
                add_detail(
                    f"  k3s ({version}): {finding['id']} "
                    f"({finding['severity']}{fixed}) - {finding['summary']} {finding['url']}".strip()
                )
            for advisory, vulnerability in k3s_found:
                ident = advisory.get("cve_id") or advisory.get("ghsa_id")
                severity = advisory.get("severity", "unknown")
                patched = (vulnerability.get("patched_versions") or "?").strip()
                add_detail(
                    f"  k3s ({version}): {ident} ({severity}, fixed in {patched}) - "
                    f"{advisory.get('summary', '')} {advisory.get('html_url', '')}".strip()
                )
        rows.append(("k3s", name, version, risk))

    images_by_release = traefik_pod_images([r["name"] for r in releases])
    cache = {}
    latest_app = latest_chart.get("app_version") if latest_chart else None
    for release in releases:
        images = images_by_release.get(release["name"], [])
        if not images:
            rows.append(("traefik", release["name"], release["app"], "no running pod found"))
            continue
        for image in images:
            current = trivy_vulns(image, cache)
            if current is None:
                risk = f"unknown (Trivy scan failed for {image})"
            else:
                critical = sum(1 for v in current if v["severity"] == "critical")
                high = sum(1 for v in current if v["severity"] == "high")
                if critical == 0 and high == 0:
                    risk = "no HIGH/CRITICAL CVEs"
                else:
                    counts = []
                    if critical:
                        counts.append(f"{critical} critical")
                    if high:
                        counts.append(f"{high} high")
                    risk = ", ".join(counts)
                    latest_ids = None
                    if latest_app:
                        repo, _ = split_image(image)
                        latest_image = f"{repo}:{latest_app}"
                        if latest_image == image:
                            latest_ids = {v["id"] for v in current}
                        else:
                            latest_vulns = trivy_vulns(latest_image, cache)
                            if latest_vulns is not None:
                                latest_ids = {v["id"] for v in latest_vulns}
                    if latest_ids is not None:
                        fixed = [v for v in current if v["id"] not in latest_ids]
                        risk += f" ({len(fixed)} fixed in {latest_app})"
                    else:
                        risk += " (latest version not scanned)"
                    for vuln in current[:5]:
                        extra = f", fixed in {vuln['fixed']}" if vuln["fixed"] else ""
                        details.append(
                            f"  traefik/{release['name']}: {vuln['id']} "
                            f"({vuln['severity']}{extra}) [{image}]"
                        )
                    if len(current) > 5:
                        details.append(f"  traefik/{release['name']}: ... and {len(current) - 5} more")
            rows.append(("traefik", release["name"], release["app"], risk))

    if not rows:
        print("No components found (check kubectl and helm access).")
        return
    print_table(["SERVICE", "INSTANCE", "DEPLOYED", "RISK"], rows)
    if details:
        print()
        print("Details:")
        for detail in details:
            print(detail)


main()
PYEOF
