#!/usr/bin/env bash
set -euo pipefail

# Install node_exporter on incus-server1 with a textfile collector that
# publishes the battery wear metrics (capacity health, cycles, charge level).
#
# Runs on the host itself, as root:
#   sudo ./install-node-exporter.sh
#
# The node_exporter listens on :9100 and is scraped by vmagent over NetBird.
# The battery script runs from a systemd timer every 5 minutes.

NODE_EXPORTER_VERSION="${NODE_EXPORTER_VERSION:-1.9.1}"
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

systemctl daemon-reload
systemctl enable --now node_exporter.service
systemctl enable --now battery-metrics.timer
systemctl start battery-metrics.service

echo ""
echo "=== Done ==="
echo "  node_exporter listens on :9100"
echo "  Battery metrics: curl -s localhost:9100/metrics | grep homelab_battery"
