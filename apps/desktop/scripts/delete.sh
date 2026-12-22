#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

INSTANCE="incus1:desktop1"

if incus info "$INSTANCE" >/dev/null 2>&1; then
    echo "=== Deregistering the Netbird peer ==="
    incus exec "$INSTANCE" -- netbird deregister 2>/dev/null || \
        echo "WARNING: could not deregister the Netbird peer" >&2
fi

echo "=== Deleting desktop1 from incus1 (destructive) ==="

incus-apply -d -y instance.yaml incus1:
