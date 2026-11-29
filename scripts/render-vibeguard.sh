#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

# Regenerate the local vibeguard configuration from the root fnox.toml.
# The output is gitignored and contains plaintext values, so keep it private.

umask 077
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

fnox export --format json --all | jq '{
  enabled: true,
  debug: false,
  placeholder_prefix: "__VG_",
  session: {
    ttl: "1h",
    max_mappings: 100000
  },
  patterns: {
    keywords: [
      .secrets
      | to_entries[]
      | .value
      | select(type == "string")
      | select(length > 0)
      | select(contains("\n") | not)
      | { value: . }
    ]
  }
}' > "$tmp"

mkdir -p .opencode
mv "$tmp" .opencode/vibeguard.config.json

echo "  .opencode/vibeguard.config.json written"
