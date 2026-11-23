#!/usr/bin/env bash
# Helm 4 post-renderer for the CrowdSec release.
#
# The crowdsec/crowdsec chart hardcodes a NON-idempotent registration in the
# agent init container: `cscli lapi register --machine "$USERNAME"`. As soon as
# the machine name is already known to the LAPI (container restart within the
# same pod), the register fails (403 "user already exist") and the agent stays
# stuck in init BackOff forever.
#
# Two facts drive the fix below:
#
#   - `cscli machines delete` cannot be used here: it writes to the LAPI
#     database directly, so it must run on the LAPI host, not in an agent pod.
#     Any "delete before register" one-liner fails silently and leaves the
#     duplicate machine in place.
#   - The registration token does NOT make `cscli lapi register` idempotent,
#     the endpoint still answers 403 for an existing machine name.
#
# The credentials written on first registration are kept in the `crowdsec-config`
# emptyDir, which survives container restarts and node reboots. So the init
# container only has to reuse them, and register only when they are missing.
# The fallback with a timestamped name covers the case where a fresh pod lands
# on a machine name the LAPI already knows.
set -euo pipefail

read -r -d '' PATCH_PY <<'PY' || true
import sys
import yaml

NEW_COMMAND = """\
until nc "$LAPI_HOST" "$LAPI_PORT" -z; do echo waiting for lapi to start; sleep 5; done;
[ -e /etc/crowdsec ] || ln -s /staging/etc/crowdsec /etc/crowdsec;
if [ -s /tmp_config/local_api_credentials.yaml ]; then
  echo "reusing existing LAPI credentials for $USERNAME";
elif cscli lapi register --machine "$USERNAME" -u "$LAPI_URL" --token "$REGISTRATION_TOKEN"; then
  cp /etc/crowdsec/local_api_credentials.yaml /tmp_config/local_api_credentials.yaml;
else
  echo "machine $USERNAME already registered, retrying with a unique name";
  cscli lapi register --machine "$USERNAME-$(date +%s)" -u "$LAPI_URL" --token "$REGISTRATION_TOKEN" &&
    cp /etc/crowdsec/local_api_credentials.yaml /tmp_config/local_api_credentials.yaml;
fi
"""

def patch_doc(doc):
    if not isinstance(doc, dict):
        return doc
    if doc.get("kind") != "DaemonSet":
        return doc
    if doc.get("metadata", {}).get("name") != "crowdsec-agent":
        return doc
    init = doc.get("spec", {}).get("template", {}).get("spec", {}).get("initContainers", [])
    for c in init:
        if c.get("name") == "wait-for-lapi-and-register":
            cmd = c.get("command", [])
            if len(cmd) >= 3 and cmd[0] == "sh" and cmd[1] == "-c":
                cmd[2] = NEW_COMMAND
                c["command"] = cmd
    return doc

docs = list(yaml.safe_load_all(sys.stdin))
patched = [patch_doc(d) for d in docs]
yaml.safe_dump_all(patched, sys.stdout, default_flow_style=False, sort_keys=False, allow_unicode=True)
PY

python3 -c "$PATCH_PY"
