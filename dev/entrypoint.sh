#!/usr/bin/env bash
set -euo pipefail

# ROS 2 setup scripts reference optional unset variables, so disable nounset while sourcing
set +u
# shellcheck disable=SC1090
source "/opt/ros/${ROS_DISTRO}/setup.bash"
if [[ -f "${HOME}/workspace/install/setup.bash" ]]; then
  # shellcheck disable=SC1091
  source "${HOME}/workspace/install/setup.bash"
fi
set -u

# Seed pre-installed extensions into the persistent code-server volume when absent
if [[ -d /opt/code-server/extensions ]]; then
  mkdir -p "${HOME}/.local/share/code-server/extensions"
  for ext in /opt/code-server/extensions/*; do
    [[ -e "${ext}" ]] || continue
    dest="${HOME}/.local/share/code-server/extensions/$(basename "${ext}")"
    if [[ ! -e "${dest}" ]]; then
      cp -r "${ext}" "${dest}"
    fi
  done
fi

BRIDGE_PID=""
CODE_PID=""

cleanup() {
  trap - TERM INT EXIT
  for pid in "${CODE_PID}" "${BRIDGE_PID}"; do
    if [[ -n "${pid}" ]] && kill -0 "${pid}" 2>/dev/null; then
      kill -TERM "${pid}" 2>/dev/null || true
    fi
  done
  for pid in "${CODE_PID}" "${BRIDGE_PID}"; do
    if [[ -n "${pid}" ]]; then
      wait "${pid}" 2>/dev/null || true
    fi
  done
}
trap cleanup TERM INT EXIT

# Launch Foxglove WebSocket Bridge in background
ros2 launch foxglove_bridge foxglove_bridge_launch.xml \
  port:=8765 \
  address:=0.0.0.0 &
BRIDGE_PID=$!

AUTH_MODE="${CODE_SERVER_AUTH:-none}"
if [[ -n "${PASSWORD:-}" && "${AUTH_MODE}" == "none" ]]; then
  AUTH_MODE="password"
fi

code-server \
  --bind-addr 0.0.0.0:8080 \
  --auth "${AUTH_MODE}" \
  "${HOME}/workspace" &
CODE_PID=$!

wait "${CODE_PID}"
