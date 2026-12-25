#!/bin/bash

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "Running betterleaks to check for secrets leaks..."
betterleaks fs --no-banner --redact --config "$ROOT/.betterleaks.toml" "$ROOT"
echo "No leaks detected by betterleaks."
