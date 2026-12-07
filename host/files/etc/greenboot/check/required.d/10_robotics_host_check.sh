#!/usr/bin/env bash
set -euo pipefail

echo "[greenboot] Verifying classroom robotics host services..."

required_units=(
  "cockpit.socket"
  "avahi-daemon.service"
)

for unit in "${required_units[@]}"; do
  if ! systemctl is-active --quiet "${unit}"; then
    echo "[greenboot] ERROR: Required unit '${unit}' is not active." >&2
    systemctl status --no-pager "${unit}" || true
    exit 1
  fi
done

echo "[greenboot] All required robotics host services are active."
