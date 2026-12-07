#!/usr/bin/env bash
# Install the screensaver page, units and CLI in the tv-browser instance.
set -euo pipefail

cd "$(dirname "$0")/../"

INSTANCE="incus1:tv-browser1"
DIR="/var/lib/tv-screensaver"

echo "=== Installing the TV screensaver ==="

incus exec "$INSTANCE" -- dnf -y install google-noto-serif-fonts swayidle jq </dev/null
incus exec "$INSTANCE" -- mkdir -p "$DIR/profile" </dev/null

incus file push screensaver/index.html "$INSTANCE$DIR/index.html" --mode 0644
incus file push screensaver/style.css "$INSTANCE$DIR/style.css" --mode 0644
incus file push screensaver/app.js "$INSTANCE$DIR/app.js" --mode 0644
incus file push screensaver/user.js "$INSTANCE$DIR/profile/user.js" --mode 0644

incus file push files/tv-screensaver "$INSTANCE/usr/local/bin/tv-screensaver" --mode 0755
incus file push files/tv-screensaver-ui "$INSTANCE/usr/local/bin/tv-screensaver-ui" --mode 0755
incus file push files/tv-screensaver.service \
    "$INSTANCE/etc/systemd/system/tv-screensaver.service" --mode 0644
incus file push files/tv-screensaver-web.service \
    "$INSTANCE/etc/systemd/system/tv-screensaver-web.service" --mode 0644

incus exec "$INSTANCE" -- systemctl daemon-reload </dev/null
incus exec "$INSTANCE" -- systemctl enable --now tv-screensaver-web.service </dev/null

echo "Done. Publish pictures with:"
echo "  mise run //apps/tv-browser:screensaver-publish"
