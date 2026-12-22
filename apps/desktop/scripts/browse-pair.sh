#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

INSTANCE="incus1:desktop1"
EXTENSION_ID="mfnicocicmmlkpjnaffgihfjhdgjkdjg"
RELAY_HOST="sklein-devbox-dev.devbox.sklein.xyz"
RELAY_PORT="19988"

echo "=== Pairing the desktop1 Chrome extension with the browse relay ==="

if ! command -v browse >/dev/null 2>&1; then
    echo "ERROR: browse is not installed on this computer" >&2
    exit 1
fi

if incus exec "${INSTANCE}" -- systemctl is-active --quiet browse-relay-proxy.socket 2>/dev/null; then
    echo "  Proxy socket: active"
else
    echo "ERROR: browse-relay-proxy.socket is not active; run mise run //apps/desktop:apply first" >&2
    exit 1
fi

# Wait for Chrome to install the extension from the managed policy.
echo "  Waiting for the Chrome extension to be installed..."
installed=false
for _ in $(seq 1 60); do
    if incus exec "${INSTANCE}" -- bash -c "ls /home/stephane/.config/google-chrome/Default/Extensions/${EXTENSION_ID}/*/manifest.json >/dev/null 2>&1" </dev/null; then
        installed=true
        break
    fi
    sleep 1
done
if [ "$installed" != true ]; then
    echo "ERROR: the browse extension is not installed in Chrome; check the policy and restart Chrome" >&2
    exit 1
fi
sleep 2

before_json="$(browse status --json 2>/dev/null || echo '{}')"
existing="$(printf '%s\n' "$before_json" | jq -r '.extension.browsers[]? | select(((.id // "") | test("desktop1"; "i")) or ((.name // "") | test("desktop1"; "i"))) | "\(.id)  \(.name)"' | head -1)"
if [ -n "$existing" ]; then
    echo "  Chrome on desktop1 is already paired:"
    echo "    ${existing}"
    exit 0
fi
before_ids="$(printf '%s\n' "$before_json" | jq -r '.extension.browsers[]?.id // empty' | sort)"

pair_out="$(mktemp)"
trap 'rm -f "$pair_out"; if [ -n "${pair_pid:-}" ]; then kill "$pair_pid" 2>/dev/null || true; fi' EXIT

browse pair --wait-seconds 120 >"$pair_out" 2>&1 &
pair_pid=$!

code=""
for _ in $(seq 1 40); do
    code="$(sed -n 's/^Pairing code: //p' "$pair_out" 2>/dev/null | head -1 | tr -d '\r')"
    [ -n "$code" ] && break
    if ! kill -0 "$pair_pid" 2>/dev/null; then
        break
    fi
    sleep 0.25
done
if [ -z "$code" ]; then
    echo "ERROR: browse pair did not print a pairing code" >&2
    cat "$pair_out" >&2
    exit 1
fi

echo "  Opening the pairing page in desktop1 Chrome..."
incus exec "${INSTANCE}" -- bash -c '
set -euo pipefail
code="$1"
extension_id="$2"
uid="$(id -u stephane)"
runtime_dir="/run/user/${uid}"
bus_address="unix:path=${runtime_dir}/bus"
user_env() {
    runuser -u stephane -- env \
        HOME=/home/stephane \
        XDG_RUNTIME_DIR="${runtime_dir}" \
        DBUS_SESSION_BUS_ADDRESS="${bus_address}" \
        XDG_CURRENT_DESKTOP=GNOME \
        "$@"
}
wayland_display="$(user_env systemctl --user show-environment | sed -n "s/^WAYLAND_DISPLAY=//p" | head -1)"
if [ -z "$wayland_display" ]; then
    wayland_display="wayland-0"
fi
user_env WAYLAND_DISPLAY="${wayland_display}" \
    google-chrome-stable "chrome-extension://${extension_id}/welcome.html#code=${code}"
' _ "$code" "$EXTENSION_ID" </dev/null

if ! wait "$pair_pid"; then
    echo "ERROR: pairing did not complete" >&2
    cat "$pair_out" >&2
    exit 1
fi
pair_pid=""

after_json="$(browse status --json)"
after_ids="$(printf '%s\n' "$after_json" | jq -r '.extension.browsers[]?.id // empty' | sort)"
new_id="$(comm -13 <(printf '%s\n' "$before_ids") <(printf '%s\n' "$after_ids") | head -1)"
if [ -z "$new_id" ]; then
    new_id="$(printf '%s\n' "$after_json" | jq -r '.extension.browsers[]? | select((.id // "") | contains("desktop1")) | .id' | head -1)"
fi
if [ -z "$new_id" ]; then
    echo "ERROR: pairing succeeded but no new browser appears in browse status" >&2
    browse status >&2
    exit 1
fi

browser_name="$(printf '%s\n' "$after_json" | jq -r --arg id "$new_id" '.extension.browsers[] | select(.id == $id) | .name' | head -1)"
echo "  Paired: ${new_id}  ${browser_name}"
echo ""
echo "=== Done ==="
echo "  Use it with: browse navigate https://example.com --browser ${new_id}"
