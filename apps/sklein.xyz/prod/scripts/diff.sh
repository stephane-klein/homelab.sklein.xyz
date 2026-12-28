#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR/.."

set +e
helmfile -f helmfile.yaml diff --detailed-exitcode
code=$?
set -e

if [ $code -eq 0 ]; then
  echo "No drift: deployed release matches the chart and values."
elif [ $code -eq 2 ]; then
  echo "Drift detected: see the diff above."
fi

exit $code
