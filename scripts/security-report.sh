#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

if ! command -v opencode >/dev/null 2>&1; then
  echo "Error: opencode is not on PATH." >&2
  exit 1
fi

report_date="$(date +%F)"
output_dir="${SECURITY_REPORT_DIR:-reports}"
output_file="${output_dir}/security-${report_date}.md"
model="${SECURITY_REPORT_MODEL:-}"

mkdir -p /tmp/opencode
tmp_dir="$(mktemp -d /tmp/opencode/security-report.XXXXXX)"
trap 'rm -rf "$tmp_dir"' EXIT

input_file="${tmp_dir}/security-outdated.txt"
report_tmp="${tmp_dir}/report.md"
prompt_file=".opencode/prompts/security-report.md"

echo "Collecting security-outdated data..."
scripts/list-outdated.py --security --quiet > "$input_file"

if [[ ! -s "$input_file" ]]; then
  echo "Error: security-outdated output is empty." >&2
  exit 1
fi

echo "Generating report with OpenCode..."
prompt="Report date: ${report_date}

$(cat "$prompt_file")"

cmd=(
  opencode run
  --agent chat
  --archived
  --format default
  --title "Security report ${report_date}"
)
if [[ -n "$model" ]]; then
  cmd+=(--model "$model")
fi
cmd+=(-f "$input_file" "$prompt")

"${cmd[@]}" > "$report_tmp"

if [[ ! -s "$report_tmp" ]]; then
  echo "Error: OpenCode returned an empty report." >&2
  exit 1
fi

mkdir -p "$output_dir"
mv "$report_tmp" "$output_file"
echo "Report written to ${output_file}"
