#!/usr/bin/env bash
# Install the TV dock and LocalSend in the tv-browser instance.
set -euo pipefail

cd "$(dirname "$0")/../"

INSTANCE="incus1:tv-browser1"
LOCALSEND_VERSION="1.19.0"
LOCALSEND_RPM="https://github.com/localsend/localsend/releases/download/v${LOCALSEND_VERSION}/LocalSend-${LOCALSEND_VERSION}-linux-x86-64.rpm"

echo "=== Installing the TV dock and LocalSend ==="

# nwg-dock comes from Fedora. It uses the overlay layer, so it stays above
# the fullscreen browser. python3-gobject runs the overlay hotspot, and
# xdg-utils lets LocalSend or Thunar open a received file. Thunar is lighter
# than Nautilus; Tumbler provides the thumbnails, and dbus-daemon provides
# dbus-run-session for the sway session.
incus exec "$INSTANCE" -- dnf -y install \
    nwg-dock python3-gobject xdg-utils \
    thunar tumbler dbus-daemon </dev/null

# LocalSend is not in the Fedora repositories. Install the pinned RPM once.
if ! incus exec "$INSTANCE" -- rpm -q localsend_app >/dev/null 2>&1; then
    incus exec "$INSTANCE" -- dnf -y install "$LOCALSEND_RPM" </dev/null
fi

# LocalSend listens on 53317. Open the port when firewalld is active; the
# Netbird interface is often already in a trusted zone.
if incus exec "$INSTANCE" -- systemctl is-active --quiet firewalld; then
    incus exec "$INSTANCE" -- firewall-cmd --permanent \
        --add-port=53317/tcp --add-port=53317/udp </dev/null
    incus exec "$INSTANCE" -- firewall-cmd --reload </dev/null
fi

incus exec "$INSTANCE" -- mkdir -p \
    /var/lib/tv-browser/.cache \
    /var/lib/tv-browser/.config/nwg-dock \
    /var/lib/tv-browser/Downloads \
    /usr/local/share/applications </dev/null

incus file push files/tv-browser-focus \
    "$INSTANCE/usr/local/bin/tv-browser-focus" --mode 0755
incus file push files/tv-localsend \
    "$INSTANCE/usr/local/bin/tv-localsend" --mode 0755
incus file push files/tv-dock-hotspot \
    "$INSTANCE/usr/local/bin/tv-dock-hotspot" --mode 0755
incus file push files/tv-files \
    "$INSTANCE/usr/local/bin/tv-files" --mode 0755
incus file push files/thunar.desktop \
    "$INSTANCE/usr/local/share/applications/thunar.desktop" --mode 0644
incus file push files/librewolf.desktop \
    "$INSTANCE/usr/local/share/applications/librewolf.desktop" --mode 0644
incus file push files/org.localsend.localsend_app.desktop \
    "$INSTANCE/usr/local/share/applications/org.localsend.localsend_app.desktop" --mode 0644
incus file push files/nwg-dock.css \
    "$INSTANCE/var/lib/tv-browser/.config/nwg-dock/style.css" --mode 0644
incus file push files/nwg-dock-pinned \
    "$INSTANCE/var/lib/tv-browser/.cache/nwg-dock-pinned" --mode 0644

if [ "${1:-}" = "--restart" ]; then
    echo "=== Restarting the sway session ==="
    incus exec "$INSTANCE" -- systemctl restart tv-session.service </dev/null
    incus exec "$INSTANCE" -- systemctl restart tv-browser.service </dev/null
fi

echo "Done."
