#!/usr/bin/env python3
"""Check that Keel-managed workloads match the images rendered by Helmfile."""

import argparse
import json
import os
import re
import subprocess
import sys

import yaml

WORKLOAD_KINDS = {
    "Deployment": "deployment",
    "StatefulSet": "statefulset",
    "DaemonSet": "daemonset",
    "CronJob": "cronjob",
}
TRUTHY_VALUES = {"1", "true", "yes", "on"}
SEMVER_TAG_RE = re.compile(r"^v?(\d+)\.(\d+)\.(\d+)(?:[-+].*)?$")


def run(cmd):
    return subprocess.run(cmd, capture_output=True, text=True)


def fail(message):
    print(message, file=sys.stderr)
    return 1


def workload_pod_spec(resource, kind):
    if kind == "CronJob":
        job_template = (resource.get("spec") or {}).get("jobTemplate") or {}
        job_spec = job_template.get("spec") or {}
        template = job_spec.get("template") or {}
        return template.get("spec") or {}
    template = (resource.get("spec") or {}).get("template") or {}
    return template.get("spec") or {}


def build_selector_args(selectors):
    args = []
    for selector in selectors or []:
        args.extend(["--selector", selector])
    return args


def release_namespaces(helmfile_file, selectors):
    cmd = [
        "helmfile",
        "-f",
        helmfile_file,
        "list",
        "--output",
        "json",
        "--skip-charts",
        *build_selector_args(selectors),
    ]
    result = run(cmd)
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()
        raise RuntimeError(f"helmfile list failed:\n{detail}")

    try:
        releases = json.loads(result.stdout or "[]")
    except json.JSONDecodeError as error:
        raise RuntimeError(f"cannot parse helmfile list output: {error}") from error

    namespaces = {
        release.get("namespace") or "default"
        for release in releases
        if release.get("enabled", True)
    }
    return namespaces


def parse_workloads(manifests):
    workloads = []
    for doc in yaml.safe_load_all(manifests):
        if not isinstance(doc, dict):
            continue
        kind = doc.get("kind")
        if kind not in WORKLOAD_KINDS:
            continue

        metadata = doc.get("metadata") or {}
        annotations = metadata.get("annotations") or {}
        if "keel.sh/policy" not in annotations:
            continue

        name = metadata.get("name")
        if not name:
            continue

        include_init = (
            str(annotations.get("keel.sh/initContainers", "")).strip().lower() == "true"
        )
        pod_spec = workload_pod_spec(doc, kind)

        containers = [
            (container.get("name"), container.get("image"))
            for container in pod_spec.get("containers") or []
            if container.get("name") and container.get("image")
        ]
        init_containers = []
        if include_init:
            init_containers = [
                (container.get("name"), container.get("image"))
                for container in pod_spec.get("initContainers") or []
                if container.get("name") and container.get("image")
            ]

        workloads.append(
            {
                "kind": kind,
                "name": name,
                "namespace": metadata.get("namespace"),
                "containers": containers,
                "initContainers": init_containers,
            }
        )
    return workloads


def render_workloads(helmfile_file, selectors, skip_schema_validation):
    cmd = [
        "helmfile",
        "-f",
        helmfile_file,
        "template",
        *build_selector_args(selectors),
    ]
    if skip_schema_validation:
        cmd.append("--skip-schema-validation")

    result = run(cmd)
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()
        raise RuntimeError(f"helmfile template failed:\n{detail}")

    return parse_workloads(result.stdout)


def read_workloads(manifests_file):
    try:
        with open(manifests_file, encoding="utf-8") as stream:
            manifests = stream.read()
    except OSError as error:
        raise RuntimeError(f"cannot read manifests file {manifests_file}: {error}") from error
    return parse_workloads(manifests)


def live_workload(kind, namespace, name):
    cmd = [
        "kubectl",
        "get",
        WORKLOAD_KINDS[kind],
        name,
        "-n",
        namespace,
        "--ignore-not-found",
        "-o",
        "json",
    ]
    result = run(cmd)
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()
        raise RuntimeError(
            f"kubectl get {WORKLOAD_KINDS[kind]}/{name} -n {namespace} failed:\n{detail}"
        )
    if not result.stdout.strip():
        return None
    return json.loads(result.stdout)


def image_map(containers):
    return {
        container.get("name"): container.get("image")
        for container in containers or []
        if container.get("name")
    }


def image_tag(image):
    if "@" in image:
        return None
    last_segment = image.rsplit("/", 1)[-1]
    if ":" not in last_segment:
        return None
    return last_segment.rsplit(":", 1)[1]


def semver_key(image):
    tag = image_tag(image)
    if tag is None:
        return None
    match = SEMVER_TAG_RE.match(tag)
    if not match:
        return None
    return tuple(int(part) for part in match.groups())


def live_image_is_ahead(live_image, expected_image):
    if live_image == expected_image:
        return False
    live_key = semver_key(live_image)
    expected_key = semver_key(expected_image)
    if live_key is not None and expected_key is not None:
        return live_key > expected_key
    return True


def main():
    parser = argparse.ArgumentParser(
        description="Block deploys when Keel changed a live image."
    )
    parser.add_argument("--helmfile", default="helmfile.yaml")
    parser.add_argument(
        "--manifests-file",
        help="Read rendered YAML from this file instead of running helmfile template.",
    )
    parser.add_argument(
        "--namespace",
        help="Default namespace for workloads without metadata.namespace in --manifests-file mode.",
    )
    parser.add_argument(
        "--selector",
        action="append",
        default=[],
        help="Helmfile selector. May be repeated.",
    )
    parser.add_argument(
        "--skip-schema-validation",
        action="store_true",
        help="Pass --skip-schema-validation to helmfile template.",
    )
    parser.add_argument(
        "--allow-image-drift",
        action="store_true",
        help="Warn and continue when an image differs from Git.",
    )
    args = parser.parse_args()

    allow_drift = args.allow_image_drift or os.environ.get(
        "KEEL_ALLOW_IMAGE_DRIFT", ""
    ).strip().lower() in TRUTHY_VALUES

    try:
        if args.manifests_file:
            namespaces = {args.namespace} if args.namespace else set()
            workloads = read_workloads(args.manifests_file)
        else:
            namespaces = release_namespaces(args.helmfile, args.selector)
            workloads = render_workloads(
                args.helmfile, args.selector, args.skip_schema_validation
            )
    except RuntimeError as error:
        return fail(f"ERROR: {error}")

    if not workloads:
        print("No Keel-managed workloads found in the rendered manifests.")
        return 0

    drift = []
    checked = 0
    for workload in workloads:
        namespace = workload["namespace"]
        if not namespace:
            if len(namespaces) != 1:
                return fail(
                    "ERROR: cannot determine the namespace for "
                    f"{workload['kind']}/{workload['name']}. "
                    "Set metadata.namespace in the chart or pass --selector or "
                    "--namespace so one release namespace remains."
                )
            namespace = next(iter(namespaces))

        try:
            live = live_workload(workload["kind"], namespace, workload["name"])
        except RuntimeError as error:
            return fail(f"ERROR: {error}")

        if live is None:
            continue

        checked += 1
        live_spec = workload_pod_spec(live, workload["kind"])
        live_groups = {
            "containers": image_map(live_spec.get("containers")),
            "initContainers": image_map(live_spec.get("initContainers")),
        }

        for group in ("containers", "initContainers"):
            for container_name, expected_image in workload[group]:
                live_image = live_groups[group].get(container_name)
                if live_image is None:
                    continue
                if live_image_is_ahead(live_image, expected_image):
                    drift.append(
                        {
                            "kind": workload["kind"],
                            "namespace": namespace,
                            "name": workload["name"],
                            "container": container_name,
                            "expected": expected_image,
                            "live": live_image,
                        }
                    )

    if not drift:
        if checked == 0:
            print("No Keel-managed workload exists in the cluster yet.")
        else:
            print(f"Keel image drift check: OK ({checked} workload(s) checked).")
        return 0

    lines = ["Keel image drift detected before deploy:", ""]
    for item in drift:
        lines.extend(
            [
                f"  {item['kind']} {item['namespace']}/{item['name']}",
                f"    container {item['container']}:",
                f"      git:  {item['expected']}",
                f"      live: {item['live']}",
            ]
        )
    report = "\n".join(lines)

    if allow_drift:
        print(f"WARNING: {report}", file=sys.stderr)
        print(
            "WARNING: continuing because image drift is explicitly allowed.",
            file=sys.stderr,
        )
        return 0

    print(f"ERROR: {report}", file=sys.stderr)
    print(
        "\nUpdate the image tag in values.yaml to match the live image, then deploy again.\n"
        "For an intentional rollback, remove the Keel annotation first.\n"
        "Set KEEL_ALLOW_IMAGE_DRIFT=1 to apply the Git version anyway.",
        file=sys.stderr,
    )
    return 1


if __name__ == "__main__":
    sys.exit(main())
