#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

# Check every fnox.toml in the repository and enforce the project convention.
# This script resolves secrets, so run it when the Gopass store is unlocked.

mapfile -t files < <(
  find . -name fnox.toml \
    -not -path './.git/*' \
    -not -path './.jj/*' \
    -not -path './.terraform/*' \
    -not -path '*/node_modules/*' \
    | sort
)

if [ "${#files[@]}" -eq 0 ]; then
  echo "No fnox.toml found." >&2
  exit 1
fi

echo "=== Checking fnox.toml conventions ==="
for file in "${files[@]}"; do
  for setting in \
    'root = true' \
    'if_missing = "error"' \
    'env = "exec"' \
    'redact_exec = true' \
    '[providers.gopass]'; do
    if ! grep -qxF "$setting" "$file"; then
      echo "ERROR: $file is missing: $setting" >&2
      exit 1
    fi
  done
  echo "  OK  $file"
done

echo ""
echo "=== Resolving secrets ==="
for file in "${files[@]}"; do
  dir="$(dirname "$file")"
  echo "==> $dir"
  (cd "$dir" && fnox check --all --strict)
done

echo ""
echo "=== Done ==="
