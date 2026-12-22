#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

echo "=== Shell into desktop1 (user stephane) ==="

incus exec incus1:desktop1 -- su - stephane
