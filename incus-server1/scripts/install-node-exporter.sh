#!/usr/bin/env bash
set -euo pipefail

# Install node_exporter on incus-server1 with textfile collectors that publish
# battery wear, IPv4 and IPv6 reachability, NetBird status, LVM thin pool usage
# and a daily speed test.
#
# Runs on the host itself, as root:
#   sudo ./install-node-exporter.sh
#
# The node_exporter listens on :9100 and is scraped by vmagent over NetBird.

NODE_EXPORTER_VERSION="${NODE_EXPORTER_VERSION:-1.9.1}"
SPEEDTEST_VERSION="${SPEEDTEST_VERSION:-1.0.15}"
TEXTFILE_DIR="/var/lib/node_exporter/textfile"
INSTALL_DIR="/opt/node_exporter"
RUN_USER="node_exporter"
METRICS_SCRIPT="/usr/local/sbin/battery-metrics.sh"

case "$(uname -m)" in
  x86_64) ARCH="amd64" ;;
  aarch64) ARCH="arm64" ;;
  *) echo "ERROR: unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: run this script as root" >&2
  exit 1
fi

if ! command -v jq >/dev/null 2>&1; then
  echo "ERROR: jq is required" >&2
  exit 1
fi

echo "=== Installing node_exporter ${NODE_EXPORTER_VERSION} (${ARCH}) ==="

if ! id "${RUN_USER}" >/dev/null 2>&1; then
  echo "  Creating system user ${RUN_USER}..."
  useradd --system --home-dir "/var/lib/${RUN_USER}" --no-create-home \
    --shell /usr/sbin/nologin "${RUN_USER}"
fi

install -d -m 0755 "${INSTALL_DIR}"
install -d -o "${RUN_USER}" -g "${RUN_USER}" -m 0755 "${TEXTFILE_DIR}"

if [ ! -x "${INSTALL_DIR}/node_exporter" ]; then
  echo "  Downloading the binary..."
  TMP_DIR="$(mktemp -d)"
  trap 'rm -rf "${TMP_DIR}"' EXIT
  curl -fsSL \
    "https://github.com/prometheus/node_exporter/releases/download/v${NODE_EXPORTER_VERSION}/node_exporter-${NODE_EXPORTER_VERSION}.linux-${ARCH}.tar.gz" \
    | tar -xz -C "${TMP_DIR}" --strip-components=1
  install -m 0755 "${TMP_DIR}/node_exporter" "${INSTALL_DIR}/node_exporter"
  rm -rf "${TMP_DIR}"
  trap - EXIT
else
  echo "  Binary already installed, keeping it."
fi

"${INSTALL_DIR}/node_exporter" --version

echo "  Writing the battery metrics script..."
cat > "${METRICS_SCRIPT}" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail

# Publish battery metrics for node_exporter's textfile collector.
# Values come from /sys/class/power_supply/BAT0. Charges are in microamp-hours.

BAT="${BAT:-/sys/class/power_supply/BAT0}"
OUT_DIR="${OUT_DIR:-/var/lib/node_exporter/textfile}"
OUT="${OUT_DIR}/homelab_battery.prom"

if [ ! -d "${BAT}" ]; then
  echo "No battery at ${BAT}, nothing to publish." >&2
  exit 0
fi

value_of() {
  local file="${BAT}/$1"
  if [ -r "${file}" ]; then
    cat "${file}"
  fi
}

status_to_number() {
  case "$1" in
    Charging) echo 1 ;;
    Discharging) echo 2 ;;
    Full) echo 3 ;;
    "Not charging") echo 4 ;;
    *) echo 0 ;;
  esac
}

ah() {
  # microamp-hours to amp-hours
  awk -v v="$1" 'BEGIN { printf "%.6f", v / 1000000 }'
}

charge_full="$(value_of charge_full)"
charge_full_design="$(value_of charge_full_design)"
charge_now="$(value_of charge_now)"
capacity="$(value_of capacity)"
cycles="$(value_of cycle_count)"
status="$(value_of status)"
voltage_now="$(value_of voltage_now)"
voltage_min="$(value_of voltage_min_design)"

health=""
if [ -n "${charge_full}" ] && [ -n "${charge_full_design}" ]; then
  health="$(awk -v f="${charge_full}" -v d="${charge_full_design}" \
    'BEGIN { if (d > 0) printf "%.5f", f / d; else print "" }')"
fi

# The battery temperature is exposed through a hwmon child of BAT0.
temperature=""
for hwmon in "${BAT}"/hwmon*; do
  if [ -r "${hwmon}/temp1_input" ]; then
    temperature="$(awk -v v="$(cat "${hwmon}/temp1_input")" \
      'BEGIN { printf "%.2f", v / 1000 }')"
    break
  fi
done

mkdir -p "${OUT_DIR}"
TMP_OUT="$(mktemp "${OUT_DIR}/.homelab_battery.XXXXXX")"

{
  echo "# HELP homelab_battery_health_ratio Full charge capacity divided by design capacity."
  echo "# TYPE homelab_battery_health_ratio gauge"
  if [ -n "${health}" ]; then
    echo "homelab_battery_health_ratio ${health}"
  fi

  echo "# HELP homelab_battery_charge_full_ah Current full charge capacity in amp-hours."
  echo "# TYPE homelab_battery_charge_full_ah gauge"
  if [ -n "${charge_full}" ]; then
    echo "homelab_battery_charge_full_ah $(ah "${charge_full}")"
  fi

  echo "# HELP homelab_battery_charge_full_design_ah Design full charge capacity in amp-hours."
  echo "# TYPE homelab_battery_charge_full_design_ah gauge"
  if [ -n "${charge_full_design}" ]; then
    echo "homelab_battery_charge_full_design_ah $(ah "${charge_full_design}")"
  fi

  echo "# HELP homelab_battery_charge_now_ah Current charge in amp-hours."
  echo "# TYPE homelab_battery_charge_now_ah gauge"
  if [ -n "${charge_now}" ]; then
    echo "homelab_battery_charge_now_ah $(ah "${charge_now}")"
  fi

  echo "# HELP homelab_battery_charge_percent Charge level in percent."
  echo "# TYPE homelab_battery_charge_percent gauge"
  if [ -n "${capacity}" ]; then
    echo "homelab_battery_charge_percent ${capacity}"
  fi

  echo "# HELP homelab_battery_cycle_count Number of charge cycles."
  echo "# TYPE homelab_battery_cycle_count gauge"
  if [ -n "${cycles}" ]; then
    echo "homelab_battery_cycle_count ${cycles}"
  fi

  echo "# HELP homelab_battery_status Status: 0 unknown, 1 charging, 2 discharging, 3 full, 4 not charging."
  echo "# TYPE homelab_battery_status gauge"
  if [ -n "${status}" ]; then
    echo "homelab_battery_status $(status_to_number "${status}")"
  fi

  echo "# HELP homelab_battery_temperature_celsius Battery temperature in degrees Celsius."
  echo "# TYPE homelab_battery_temperature_celsius gauge"
  if [ -n "${temperature}" ]; then
    echo "homelab_battery_temperature_celsius ${temperature}"
  fi

  echo "# HELP homelab_battery_voltage_volts Current battery voltage."
  echo "# TYPE homelab_battery_voltage_volts gauge"
  if [ -n "${voltage_now}" ]; then
    echo "homelab_battery_voltage_volts $(awk -v v="${voltage_now}" 'BEGIN { printf "%.3f", v / 1000000 }')"
  fi

  echo "# HELP homelab_battery_voltage_min_design_volts Design minimum voltage."
  echo "# TYPE homelab_battery_voltage_min_design_volts gauge"
  if [ -n "${voltage_min}" ]; then
    echo "homelab_battery_voltage_min_design_volts $(awk -v v="${voltage_min}" 'BEGIN { printf "%.3f", v / 1000000 }')"
  fi
} > "${TMP_OUT}"

mv "${TMP_OUT}" "${OUT}"
SCRIPT
chmod 0755 "${METRICS_SCRIPT}"

echo "  Writing the node_exporter unit..."
cat > /etc/systemd/system/node_exporter.service <<EOF
[Unit]
Description=Prometheus node_exporter
Documentation=https://github.com/prometheus/node_exporter
After=network-online.target
Wants=network-online.target

[Service]
User=${RUN_USER}
Group=${RUN_USER}
ExecStart=${INSTALL_DIR}/node_exporter \\
  --web.listen-address=:9100 \\
  --collector.textfile.directory=${TEXTFILE_DIR}
Restart=always
RestartSec=5
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=${TEXTFILE_DIR}

[Install]
WantedBy=multi-user.target
EOF

echo "  Writing the battery metrics unit and timer..."
cat > /etc/systemd/system/battery-metrics.service <<EOF
[Unit]
Description=Collect battery metrics for node_exporter

[Service]
Type=oneshot
User=${RUN_USER}
Group=${RUN_USER}
ExecStart=${METRICS_SCRIPT}
EOF

cat > /etc/systemd/system/battery-metrics.timer <<'EOF'
[Unit]
Description=Collect battery metrics every 5 minutes

[Timer]
OnBootSec=1min
OnUnitActiveSec=5min
Unit=battery-metrics.service

[Install]
WantedBy=timers.target
EOF

echo "  Writing the network health script..."
cat > /usr/local/sbin/network-health.sh <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail

OUT_DIR="${OUT_DIR:-/var/lib/node_exporter/textfile}"
OUT="${OUT_DIR}/homelab_network.prom"

mkdir -p "${OUT_DIR}"
TMP="$(mktemp "${OUT_DIR}/.homelab_network.XXXXXX")"
trap 'rm -f "${TMP}"' EXIT

has_default_route() {
  if ip -"$1" route show default 2>/dev/null | grep -q default; then
    echo 1
  else
    echo 0
  fi
}

check_egress() {
  # Prints "<ok> <connect_seconds>" for the given family and URL.
  local family="$1" url="$2" seconds
  if seconds="$(curl -"${family}" -sS -o /dev/null \
      --connect-timeout 3 --max-time 5 \
      -w '%{time_connect}' "${url}" 2>/dev/null)"; then
    printf '1 %s\n' "${seconds}"
  else
    printf '0\n'
  fi
}

read -r v4_ok v4_seconds <<<"$(check_egress 4 'http://1.1.1.1/')" || true
read -r v6_ok v6_seconds <<<"$(check_egress 6 'http://[2606:4700:4700::1111]/')" || true

{
  echo '# HELP homelab_network_default_route Presence of a default route for the address family.'
  echo '# TYPE homelab_network_default_route gauge'
  echo "homelab_network_default_route{ip_version=\"4\"} $(has_default_route 4)"
  echo "homelab_network_default_route{ip_version=\"6\"} $(has_default_route 6)"

  echo '# HELP homelab_network_egress_ok TCP connection to a public resolver succeeded.'
  echo '# TYPE homelab_network_egress_ok gauge'
  echo "homelab_network_egress_ok{ip_version=\"4\"} ${v4_ok}"
  echo "homelab_network_egress_ok{ip_version=\"6\"} ${v6_ok}"

  echo '# HELP homelab_network_egress_seconds TCP connect time to a public resolver.'
  echo '# TYPE homelab_network_egress_seconds gauge'
  if [ -n "${v4_seconds:-}" ]; then
    echo "homelab_network_egress_seconds{ip_version=\"4\"} ${v4_seconds}"
  fi
  if [ -n "${v6_seconds:-}" ]; then
    echo "homelab_network_egress_seconds{ip_version=\"6\"} ${v6_seconds}"
  fi
} > "${TMP}"

mv "${TMP}" "${OUT}"
SCRIPT
chmod 0755 /usr/local/sbin/network-health.sh

echo "  Writing the NetBird metrics script..."
cat > /usr/local/sbin/netbird-metrics.sh <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail

OUT_DIR="${OUT_DIR:-/var/lib/node_exporter/textfile}"
OUT="${OUT_DIR}/homelab_netbird.prom"

mkdir -p "${OUT_DIR}"
TMP="$(mktemp "${OUT_DIR}/.homelab_netbird.XXXXXX")"
trap 'rm -f "${TMP}"' EXIT

json="$(netbird status --json 2>/dev/null || true)"

{
  echo '# HELP homelab_netbird_daemon_up Whether the NetBird daemon is connected.'
  echo '# TYPE homelab_netbird_daemon_up gauge'
  echo '# HELP homelab_netbird_management_up Whether the management server is reachable.'
  echo '# TYPE homelab_netbird_management_up gauge'
  echo '# HELP homelab_netbird_signal_up Whether the signal server is reachable.'
  echo '# TYPE homelab_netbird_signal_up gauge'
  echo '# HELP homelab_netbird_peers_connected Number of connected peers.'
  echo '# TYPE homelab_netbird_peers_connected gauge'
  echo '# HELP homelab_netbird_peers_total Number of known peers.'
  echo '# TYPE homelab_netbird_peers_total gauge'
  echo '# HELP homelab_netbird_peer_up Whether the peer is connected.'
  echo '# TYPE homelab_netbird_peer_up gauge'
  echo '# HELP homelab_netbird_peer_relayed Whether the peer connection uses a relay.'
  echo '# TYPE homelab_netbird_peer_relayed gauge'
  echo '# HELP homelab_netbird_peer_latency_seconds Peer latency in seconds.'
  echo '# TYPE homelab_netbird_peer_latency_seconds gauge'
  echo '# HELP homelab_netbird_peer_last_handshake_age_seconds Seconds since the last WireGuard handshake.'
  echo '# TYPE homelab_netbird_peer_last_handshake_age_seconds gauge'
  echo '# HELP homelab_netbird_peer_receive_bytes_total Bytes received from the peer.'
  echo '# TYPE homelab_netbird_peer_receive_bytes_total counter'
  echo '# HELP homelab_netbird_peer_transmit_bytes_total Bytes sent to the peer.'
  echo '# TYPE homelab_netbird_peer_transmit_bytes_total counter'

  if [ -z "${json}" ]; then
    echo 'homelab_netbird_daemon_up 0'
  else
    daemon="$(jq -r '.daemonStatus // "Unknown"' <<<"${json}")"
    management="$(jq -r '.management.connected // false' <<<"${json}")"
    signal="$(jq -r '.signal.connected // false' <<<"${json}")"
    connected="$(jq -r '.peers.connected // 0' <<<"${json}")"
    total="$(jq -r '.peers.total // 0' <<<"${json}")"

    if [ "${daemon}" = "Connected" ]; then
      echo 'homelab_netbird_daemon_up 1'
    else
      echo 'homelab_netbird_daemon_up 0'
    fi
    if [ "${management}" = "true" ]; then
      echo 'homelab_netbird_management_up 1'
    else
      echo 'homelab_netbird_management_up 0'
    fi
    if [ "${signal}" = "true" ]; then
      echo 'homelab_netbird_signal_up 1'
    else
      echo 'homelab_netbird_signal_up 0'
    fi
    echo "homelab_netbird_peers_connected ${connected}"
    echo "homelab_netbird_peers_total ${total}"

    now="$(date +%s)"
    jq -r '.peers.details[]? | [
      (.fqdn | split(".")[0]),
      .status,
      (.connectionType // ""),
      (.latency // 0),
      (.lastWireguardHandshake // ""),
      (.transferReceived // 0),
      (.transferSent // 0)
    ] | @tsv' <<<"${json}" |
    while IFS=$'\t' read -r peer status ctype latency handshake rx tx; do
      if [ "${status}" = "Connected" ]; then
        up=1
      else
        up=0
      fi
      if [ "${up}" -eq 1 ] && [ "${ctype}" != "P2P" ]; then
        relayed=1
      else
        relayed=0
      fi
      echo "homelab_netbird_peer_up{peer=\"${peer}\",connection_type=\"${ctype}\"} ${up}"
      echo "homelab_netbird_peer_relayed{peer=\"${peer}\"} ${relayed}"
      if [ "${up}" -eq 1 ]; then
        echo "homelab_netbird_peer_latency_seconds{peer=\"${peer}\"} $(awk -v v="${latency}" 'BEGIN { printf "%.9f", v / 1000000000 }')"
        if [ -n "${handshake}" ]; then
          ts="$(date -d "${handshake}" +%s 2>/dev/null || true)"
          if [ -n "${ts}" ]; then
            echo "homelab_netbird_peer_last_handshake_age_seconds{peer=\"${peer}\"} $((now - ts))"
          fi
        fi
        echo "homelab_netbird_peer_receive_bytes_total{peer=\"${peer}\"} ${rx}"
        echo "homelab_netbird_peer_transmit_bytes_total{peer=\"${peer}\"} ${tx}"
      fi
    done
  fi
} > "${TMP}"

chmod 0644 "${TMP}"
mv "${TMP}" "${OUT}"
SCRIPT
chmod 0755 /usr/local/sbin/netbird-metrics.sh

echo "  Writing the LVM thin pool metrics script..."
cat > /usr/local/sbin/thinpool-metrics.sh <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail

# Publish LVM thin pool usage for node_exporter's textfile collector.
# The pool is shared by every instance on the host, so its fill level is the
# real disk limit. lvs needs root to read the LVM metadata.

OUT_DIR="${OUT_DIR:-/var/lib/node_exporter/textfile}"
OUT="${OUT_DIR}/homelab_lvm.prom"

mkdir -p "${OUT_DIR}"
TMP="$(mktemp "${OUT_DIR}/.homelab_lvm.XXXXXX")"
trap 'rm -f "${TMP}"' EXIT

{
  echo '# HELP homelab_lvm_thinpool_data_percent Percentage of the thin pool data space used.'
  echo '# TYPE homelab_lvm_thinpool_data_percent gauge'
  echo '# HELP homelab_lvm_thinpool_metadata_percent Percentage of the thin pool metadata space used.'
  echo '# TYPE homelab_lvm_thinpool_metadata_percent gauge'
  echo '# HELP homelab_lvm_thinpool_size_bytes Size of the thin pool in bytes.'
  echo '# TYPE homelab_lvm_thinpool_size_bytes gauge'
  echo '# HELP homelab_lvm_thinpool_data_used_bytes Data space used in the thin pool, in bytes.'
  echo '# TYPE homelab_lvm_thinpool_data_used_bytes gauge'

  if ! command -v lvs >/dev/null 2>&1; then
    echo "lvs is not installed, nothing to publish." >&2
    exit 0
  fi

  # One line per logical volume. Only thin pools have a data_percent value.
  lvs --noheadings --separator ' ' --units b --nosuffix \
    -o lv_name,vg_name,lv_size,data_percent,metadata_percent 2>/dev/null |
  while read -r lv vg size data_percent metadata_percent; do
    if [ -z "${data_percent}" ] || [ -z "${metadata_percent}" ]; then
      continue
    fi

    used_bytes="$(awk -v s="${size}" -v p="${data_percent}" \
      'BEGIN { printf "%.0f", s * p / 100 }')"
    size_bytes="$(awk -v s="${size}" 'BEGIN { printf "%.0f", s }')"

    echo "homelab_lvm_thinpool_data_percent{pool=\"${lv}\",volume_group=\"${vg}\"} ${data_percent}"
    echo "homelab_lvm_thinpool_metadata_percent{pool=\"${lv}\",volume_group=\"${vg}\"} ${metadata_percent}"
    echo "homelab_lvm_thinpool_size_bytes{pool=\"${lv}\",volume_group=\"${vg}\"} ${size_bytes}"
    echo "homelab_lvm_thinpool_data_used_bytes{pool=\"${lv}\",volume_group=\"${vg}\"} ${used_bytes}"
  done
} > "${TMP}"

chmod 0644 "${TMP}"
mv "${TMP}" "${OUT}"
SCRIPT
chmod 0755 /usr/local/sbin/thinpool-metrics.sh

echo "  Installing librespeed-cli ${SPEEDTEST_VERSION}..."
install -d -m 0755 /opt/speedtest
if [ ! -x /opt/speedtest/librespeed-cli ]; then
  SPEEDTEST_TMP="$(mktemp -d)"
  curl -fsSL \
    "https://github.com/librespeed/speedtest-cli/releases/download/v${SPEEDTEST_VERSION}/librespeed-cli_${SPEEDTEST_VERSION}_linux_${ARCH}.tar.gz" |
    tar -xz -C "${SPEEDTEST_TMP}" librespeed-cli
  install -m 0755 "${SPEEDTEST_TMP}/librespeed-cli" /opt/speedtest/librespeed-cli
  rm -rf "${SPEEDTEST_TMP}"
else
  echo "  librespeed-cli already installed, keeping it."
fi

echo "  Writing the speed test script..."
cat > /usr/local/sbin/speedtest-metrics.sh <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail

OUT_DIR="${OUT_DIR:-/var/lib/node_exporter/textfile}"
OUT="${OUT_DIR}/homelab_speedtest.prom"

mkdir -p "${OUT_DIR}"
TMP="$(mktemp "${OUT_DIR}/.homelab_speedtest.XXXXXX")"
trap 'rm -f "${TMP}"' EXIT

{
  echo '# HELP homelab_speedtest_success Whether the last speed test completed.'
  echo '# TYPE homelab_speedtest_success gauge'
  echo '# HELP homelab_speedtest_download_mbps Download speed in megabits per second.'
  echo '# TYPE homelab_speedtest_download_mbps gauge'
  echo '# HELP homelab_speedtest_upload_mbps Upload speed in megabits per second.'
  echo '# TYPE homelab_speedtest_upload_mbps gauge'
  echo '# HELP homelab_speedtest_ping_ms Latency reported by the speed test.'
  echo '# TYPE homelab_speedtest_ping_ms gauge'
  echo '# HELP homelab_speedtest_jitter_ms Jitter reported by the speed test.'
  echo '# TYPE homelab_speedtest_jitter_ms gauge'
  echo '# HELP homelab_speedtest_info Speed test details.'
  echo '# TYPE homelab_speedtest_info gauge'

  # The default duration is 15 s, which transfers about 3 GB on a gigabit
  # link. Ten seconds already reaches a stable rate and transfers about 2 GB.
  result="$(/opt/speedtest/librespeed-cli --json --duration "${SPEEDTEST_DURATION:-10}" 2>/dev/null || true)"

  if [ -z "${result}" ] || [ "${result}" = "[]" ]; then
    echo 'homelab_speedtest_success 0'
  else
    read -r download upload ping jitter client server <<<"$(jq -r '.[0] | [.download, .upload, .ping, .jitter, .client.ip, .server.name] | @tsv' <<<"${result}")" || true
    case "${client}" in
      *:*) ip_version=6 ;;
      *) ip_version=4 ;;
    esac
    echo 'homelab_speedtest_success 1'
    echo "homelab_speedtest_download_mbps ${download}"
    echo "homelab_speedtest_upload_mbps ${upload}"
    echo "homelab_speedtest_ping_ms ${ping}"
    echo "homelab_speedtest_jitter_ms ${jitter}"
    echo "homelab_speedtest_info{ip_version=\"${ip_version}\",server=\"${server//\"/}\"} 1"
  fi
} > "${TMP}"

chmod 0644 "${TMP}"
mv "${TMP}" "${OUT}"
SCRIPT
chmod 0755 /usr/local/sbin/speedtest-metrics.sh

echo "  Writing the network health unit and timer..."
cat > /etc/systemd/system/network-health.service <<EOF
[Unit]
Description=Collect IPv4 and IPv6 reachability for node_exporter

[Service]
Type=oneshot
User=${RUN_USER}
Group=${RUN_USER}
ExecStart=/usr/local/sbin/network-health.sh
EOF

cat > /etc/systemd/system/network-health.timer <<'EOF'
[Unit]
Description=Collect network health every minute

[Timer]
OnBootSec=2min
OnUnitActiveSec=1min
Unit=network-health.service

[Install]
WantedBy=timers.target
EOF

echo "  Writing the NetBird metrics unit and timer..."
cat > /etc/systemd/system/netbird-metrics.service <<'EOF'
[Unit]
Description=Collect NetBird status for node_exporter
After=netbird.service
Wants=netbird.service

[Service]
Type=oneshot
User=root
ExecStart=/usr/local/sbin/netbird-metrics.sh
EOF

cat > /etc/systemd/system/netbird-metrics.timer <<'EOF'
[Unit]
Description=Collect NetBird status every minute

[Timer]
OnBootSec=3min
OnUnitActiveSec=1min
Unit=netbird-metrics.service

[Install]
WantedBy=timers.target
EOF

echo "  Writing the LVM thin pool unit and timer..."
cat > /etc/systemd/system/thinpool-metrics.service <<'EOF'
[Unit]
Description=Collect LVM thin pool usage for node_exporter

[Service]
Type=oneshot
User=root
ExecStart=/usr/local/sbin/thinpool-metrics.sh
EOF

cat > /etc/systemd/system/thinpool-metrics.timer <<'EOF'
[Unit]
Description=Collect LVM thin pool usage every 5 minutes

[Timer]
OnBootSec=2min
OnUnitActiveSec=5min
Unit=thinpool-metrics.service

[Install]
WantedBy=timers.target
EOF

echo "  Writing the speed test unit and timer..."
cat > /etc/systemd/system/speedtest-metrics.service <<EOF
[Unit]
Description=Run the daily speed test for node_exporter

[Service]
Type=oneshot
User=${RUN_USER}
Group=${RUN_USER}
TimeoutStartSec=300
ExecStart=/usr/local/sbin/speedtest-metrics.sh
EOF

cat > /etc/systemd/system/speedtest-metrics.timer <<'EOF'
[Unit]
Description=Run the speed test every Sunday at 04:00

[Timer]
OnCalendar=Sun *-*-* 04:00:00
Persistent=true
RandomizedDelaySec=5min
Unit=speedtest-metrics.service

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload
systemctl enable --now node_exporter.service
systemctl enable --now battery-metrics.timer
systemctl enable --now network-health.timer
systemctl enable --now netbird-metrics.timer
systemctl enable --now thinpool-metrics.timer
systemctl enable --now speedtest-metrics.timer
systemctl start network-health.service
systemctl start netbird-metrics.service
systemctl start thinpool-metrics.service

echo ""
echo "=== Done ==="
echo "  node_exporter listens on :9100"
echo "  Metrics: curl -s localhost:9100/metrics | grep -E 'homelab_(battery|network|netbird|lvm|speedtest)'"
