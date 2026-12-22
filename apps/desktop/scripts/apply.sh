#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

: "${VNC_PASSWORD:?VNC_PASSWORD is missing (run through fnox exec)}"
: "${RDP_PASSWORD:?RDP_PASSWORD is missing (run through fnox exec)}"

INSTANCE="incus1:desktop1"
USER_NAME="stephane"

echo "=== Applying the desktop instance on incus1 ==="
incus-apply -y instance.yaml incus1:

echo "=== Waiting for cloud-init to finish (first boot installs GNOME and Chrome) ==="
incus exec "${INSTANCE}" -- cloud-init status --wait </dev/null

echo "=== Pushing runtime files ==="
incus exec "${INSTANCE}" -- bash -c "
    install -d -o ${USER_NAME} -g ${USER_NAME} \
        /home/${USER_NAME}/.config \
        /home/${USER_NAME}/.config/autostart \
        /home/${USER_NAME}/.config/dconf \
        /home/${USER_NAME}/.config/environment.d \
        /home/${USER_NAME}/.config/systemd/user \
        /home/${USER_NAME}/.local \
        /home/${USER_NAME}/.local/share \
        /home/${USER_NAME}/.local/share/applications \
        /home/${USER_NAME}/.local/share/gnome-remote-desktop
    chown -R ${USER_NAME}:${USER_NAME} \
        /home/${USER_NAME}/.config \
        /home/${USER_NAME}/.local
" </dev/null
incus exec "${INSTANCE}" -- mkdir -p /etc/systemd/system/gnome-headless-session@.service.d </dev/null
incus exec "${INSTANCE}" -- mkdir -p /etc/opt/chrome/policies/managed </dev/null

incus file push files/gnome-headless-session@.service.d/10-restart.conf \
    "${INSTANCE}/etc/systemd/system/gnome-headless-session@.service.d/10-restart.conf" --mode 0644
incus file push files/browse-extension-policy.json \
    "${INSTANCE}/etc/opt/chrome/policies/managed/browse-extension.json" --mode 0644
incus file push files/browse-relay-proxy.socket \
    "${INSTANCE}/etc/systemd/system/browse-relay-proxy.socket" --mode 0644
incus file push files/browse-relay-proxy.service \
    "${INSTANCE}/etc/systemd/system/browse-relay-proxy.service" --mode 0644
incus file push files/chrome-start \
    "${INSTANCE}/usr/local/bin/chrome-start" --mode 0755
incus file push files/chrome-start-hermes \
    "${INSTANCE}/usr/local/bin/chrome-start-hermes" --mode 0755

incus exec "${INSTANCE}" -- systemctl daemon-reload </dev/null
incus exec "${INSTANCE}" -- systemctl enable --now browse-relay-proxy.socket </dev/null
incus exec "${INSTANCE}" -- systemctl try-restart browse-relay-proxy.service </dev/null
incus file push files/google-chrome.desktop \
    "${INSTANCE}/home/${USER_NAME}/.config/autostart/google-chrome.desktop" --mode 0644
incus file push files/google-chrome-hermes.desktop \
    "${INSTANCE}/home/${USER_NAME}/.config/autostart/google-chrome-hermes.desktop" --mode 0644
incus file push files/google-chrome-hermes.desktop \
    "${INSTANCE}/home/${USER_NAME}/.local/share/applications/google-chrome-hermes.desktop" --mode 0644
incus file push files/desktop-environment.conf \
    "${INSTANCE}/home/${USER_NAME}/.config/environment.d/90-desktop.conf" --mode 0644
incus exec "${INSTANCE}" -- chown "${USER_NAME}:${USER_NAME}" \
    "/home/${USER_NAME}/.config/autostart/google-chrome.desktop" \
    "/home/${USER_NAME}/.config/autostart/google-chrome-hermes.desktop" \
    "/home/${USER_NAME}/.local/share/applications/google-chrome-hermes.desktop" \
    "/home/${USER_NAME}/.config/environment.d/90-desktop.conf" </dev/null

incus file push rdp-cert.pem \
    "${INSTANCE}/home/${USER_NAME}/.local/share/gnome-remote-desktop/tls.crt" --mode 0644
incus file push rdp-key.pem \
    "${INSTANCE}/home/${USER_NAME}/.local/share/gnome-remote-desktop/tls.key" --mode 0600
incus exec "${INSTANCE}" -- chown "${USER_NAME}:${USER_NAME}" \
    "/home/${USER_NAME}/.local/share/gnome-remote-desktop/tls.crt" \
    "/home/${USER_NAME}/.local/share/gnome-remote-desktop/tls.key" </dev/null

incus file push files/provision-desktop \
    "${INSTANCE}/root/provision-desktop" --mode 0755

echo "=== Configuring GNOME, VNC and RDP ==="
incus exec "${INSTANCE}" -- env \
    VNC_PASSWORD="${VNC_PASSWORD}" \
    RDP_PASSWORD="${RDP_PASSWORD}" \
    /root/provision-desktop </dev/null

incus exec "${INSTANCE}" -- rm -f /root/provision-desktop </dev/null

echo "=== Checking the Hermes Chrome profile ==="
EXTENSION_ID="mfnicocicmmlkpjnaffgihfjhdgjkdjg"
hermes_extension_ready() {
    incus exec "${INSTANCE}" -- bash -c \
        "ls /home/stephane/.config/google-chrome-hermes/Default/Extensions/${EXTENSION_ID}/*/manifest.json >/dev/null 2>&1" \
        </dev/null
}
for _ in $(seq 1 60); do
    if hermes_extension_ready; then
        break
    fi
    sleep 1
done
if hermes_extension_ready; then
    echo "  Browse extension installed in the Hermes profile"
else
    echo "WARNING: the browse extension is not installed in the Hermes profile yet; check the Chrome policy and restart the desktop session" >&2
fi

echo "Done. Connect over Netbird with VNC on port 5900 or RDP on port 3389."
