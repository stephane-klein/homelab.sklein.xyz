#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../"

# Writes the kubelet and logind configuration, then makes it active now.
# k3s is restarted only when the running kubelet does not have the expected
# configuration yet, so a second run is a no-op.

SSH_USER="${SSH_USER:-stephane}"
# The agent comes first: if its restart fails, the control plane is still up
# and the cluster stays reachable.
HOSTS=(
  nuc-i3-gen5.homelab.stephane-klein.info
  nuc-i7-gen11.homelab.stephane-klein.info
)

KUBELET_CONF="/var/lib/rancher/k3s/agent/etc/kubelet.conf.d/20-graceful-shutdown.conf"
LOGIND_CONF="/etc/systemd/logind.conf.d/10-inhibit-delay.conf"

GRACE_PERIOD="120s"
# The kubelet renders a 120s grace period as 2m0s in its configuration
# endpoint, so accept both forms.
GRACE_PERIOD_RENDERED="2m0s"
CRITICAL_PERIOD="30s"
INHIBIT_SECONDS=130

write_kubelet_conf() {
  ssh "$SSH_USER@$1" "sudo tee $KUBELET_CONF > /dev/null" <<EOF
apiVersion: kubelet.config.k8s.io/v1beta1
kind: KubeletConfiguration
shutdownGracePeriod: ${GRACE_PERIOD}
shutdownGracePeriodCriticalPods: ${CRITICAL_PERIOD}
EOF
}

write_logind_conf() {
  ssh "$SSH_USER@$1" "sudo tee $LOGIND_CONF > /dev/null" <<EOF
[Login]
InhibitDelayMaxSec=${INHIBIT_SECONDS}
EOF
}

kubelet_grace_period() {
  kubectl --kubeconfig k3s.kubeconfig get --raw \
    "/api/v1/nodes/$1/proxy/configz" 2>/dev/null \
    | jq -r '.kubeletconfig.shutdownGracePeriod // empty' 2>/dev/null || true
}

kubelet_config_active() {
  local value
  value=$(kubelet_grace_period "$1")
  [ "$value" = "$GRACE_PERIOD" ] || [ "$value" = "$GRACE_PERIOD_RENDERED" ]
}

logind_inhibit_seconds() {
  local value
  value=$(ssh "$SSH_USER@$1" \
    'busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager InhibitDelayMaxUSec' \
    2>/dev/null | awk '{printf "%d", $2/1000000}') || value=0
  echo "${value:-0}"
}

for host in "${HOSTS[@]}"; do
  echo "== $host"

  ssh "$SSH_USER@$host" \
    "sudo mkdir -p $(dirname "$KUBELET_CONF") $(dirname "$LOGIND_CONF")"
  write_kubelet_conf "$host"
  write_logind_conf "$host"

  # kubelet: a restart is the only way to load the drop-in.
  if ! kubelet_config_active "$host"; then
    service=$(ssh "$SSH_USER@$host" \
      'systemctl is-active --quiet k3s-agent && echo k3s-agent || echo k3s')
    echo "  restarting $service to load the kubelet config"
    ssh "$SSH_USER@$host" "sudo systemctl restart $service"

    for _ in $(seq 1 30); do
      if kubelet_config_active "$host"; then break; fi
      sleep 2
    done
  else
    echo "  kubelet config already active"
  fi

  if ! kubelet_config_active "$host"; then
    echo "  error: kubelet did not load shutdownGracePeriod=$GRACE_PERIOD" >&2
    exit 1
  fi

  # logind: reload first, restart only if the reload did not re-read the file.
  if [ "$(logind_inhibit_seconds "$host")" -lt "$INHIBIT_SECONDS" ]; then
    ssh "$SSH_USER@$host" 'sudo systemctl reload systemd-logind' || true
    sleep 1
    if [ "$(logind_inhibit_seconds "$host")" -lt "$INHIBIT_SECONDS" ]; then
      ssh "$SSH_USER@$host" 'sudo systemctl restart systemd-logind'
      sleep 1
    fi
  fi

  echo "  kubelet shutdownGracePeriod=$(kubelet_grace_period "$host")"
  echo "  logind InhibitDelayMaxSec=$(logind_inhibit_seconds "$host")s"
done

echo "=== Done: configuration written and active on every node ==="
