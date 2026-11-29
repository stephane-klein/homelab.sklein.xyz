#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

INSTANCE="forgejo-runner1"
REMOTE="incus1"
FORGEJO_URL="https://forgejo.sklein.internal/"

TMP_CONFIG="$(mktemp)"
trap 'rm -f "${TMP_CONFIG}"' EXIT

echo "=== Provisioning forgejo-runner in ${REMOTE}:${INSTANCE} ==="

: "${FORGEJO_RUNNER_SECRET:?FORGEJO_RUNNER_SECRET is missing (run mise run //apps/forgejo/runner:register-runner)}"
: "${FORGEJO_RUNNER_UUID:?FORGEJO_RUNNER_UUID is missing (run mise run //apps/forgejo/runner:register-runner)}"

SECRET="$FORGEJO_RUNNER_SECRET"
UUID="$FORGEJO_RUNNER_UUID"

echo "  Using runner secret and UUID from fnox"

echo "  Rendering runner-config.yml..."
export FORGEJO_URL RUNNER_UUID="${UUID}" RUNNER_TOKEN="${SECRET}"
minijinja-cli -a none --env config/runner-config.yml.j2 > "${TMP_CONFIG}"

echo "  Pushing files to ${REMOTE}:${INSTANCE}..."
incus file push --mode 0600 "${TMP_CONFIG}" "${REMOTE}:${INSTANCE}/root/runner-config.yml"
incus file push scripts/provision-runner.sh "${REMOTE}:${INSTANCE}/root/provision-runner.sh"

echo "  Running provision-runner.sh inside the instance..."
incus exec "${REMOTE}:${INSTANCE}" -- /bin/bash /root/provision-runner.sh

echo ""
echo "=== Done ==="
echo "  Watch:  mise run //apps/forgejo/runner:logs"
echo "  Verify: https://forgejo.sklein.internal/admin/actions/runners"
