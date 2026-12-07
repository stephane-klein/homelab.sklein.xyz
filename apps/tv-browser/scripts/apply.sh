#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

INSTANCE="incus1:tv-browser1"

echo "=== Applying the TV browser instance on incus1 ==="
incus-apply -y instance.yaml incus1:

echo "=== Waiting for cloud-init to finish (first boot installs the stack) ==="
incus exec "${INSTANCE}" -- cloud-init status --wait </dev/null

echo "=== Pushing runtime files ==="
incus file push files/tvctl "${INSTANCE}/usr/local/bin/tvctl" --mode 0755
incus file push files/tv-browser-ui "${INSTANCE}/usr/local/bin/tv-browser-ui" --mode 0755
incus file push files/tv-browser.service \
  "${INSTANCE}/etc/systemd/system/tv-browser.service" --mode 0644
incus exec "${INSTANCE}" -- mkdir -p /var/lib/tv-browser/profile </dev/null
incus file push files/librewolf-user.js \
  "${INSTANCE}/var/lib/tv-browser/profile/user.js" --mode 0644
incus file push files/tv-audio "${INSTANCE}/usr/local/bin/tv-audio" --mode 0755
incus file push files/tv-audio.service \
  "${INSTANCE}/etc/systemd/system/tv-audio.service" --mode 0644
incus exec "${INSTANCE}" -- mkdir -p /etc/pipewire/pipewire.conf.d </dev/null
incus file push files/pipewire-hdmi.conf \
  "${INSTANCE}/etc/pipewire/pipewire.conf.d/50-hdmi.conf" --mode 0644
incus file push files/sway.conf "${INSTANCE}/etc/sway/config" --mode 0644
incus file push files/tv-session.service \
  "${INSTANCE}/etc/systemd/system/tv-session.service" --mode 0644
incus exec "${INSTANCE}" -- mkdir -p /etc/wayvnc/tls </dev/null
incus file push wayvnc-cert.pem "${INSTANCE}/etc/wayvnc/tls/cert.pem" --mode 0644
incus file push wayvnc-key.pem "${INSTANCE}/etc/wayvnc/tls/key.pem" --mode 0600
incus file push wayvnc.conf "${INSTANCE}/etc/wayvnc/config" --mode 0600
incus file push ip-token "${INSTANCE}/etc/tvctl/ip-token" --mode 0600

echo "=== Installing the screensaver ==="
scripts/screensaver-install.sh

echo "=== Installing the dock and LocalSend ==="
scripts/dock-install.sh

echo "=== Starting the session ==="
incus exec "${INSTANCE}" -- systemctl daemon-reload </dev/null
incus exec "${INSTANCE}" -- systemctl enable tv-audio.service </dev/null
incus exec "${INSTANCE}" -- systemctl restart tv-audio.service </dev/null
incus exec "${INSTANCE}" -- systemctl enable tv-session.service </dev/null
incus exec "${INSTANCE}" -- systemctl restart tv-session.service </dev/null
incus exec "${INSTANCE}" -- systemctl enable tv-browser.service </dev/null
incus exec "${INSTANCE}" -- systemctl restart tv-browser.service </dev/null

echo "Done. The TV should switch to HDMI 3 within a few seconds."
