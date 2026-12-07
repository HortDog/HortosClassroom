#!/usr/bin/env bash
set -euo pipefail

HOSTS=""
OWNER=""
SSH_USER="root"
STUDENT_USER="student"
IMAGE_TAG="45"
DRY_RUN=false

usage() {
  cat <<'EOF'
Usage: ./scripts/bootstrap-fleet.sh --hosts "robot-01.local robot-02.local" --owner <github-owner> [options]

Options:
  --hosts "<list>"       Space-separated list of target Pi hostnames/IPs (required)
  --owner <owner>        GitHub owner/org hosting the public GHCR images (required)
  --user <root>          SSH administrative user (default: root)
  --student <student>    Student username to provision (default: student)
  --tag <45>             Host image tag (default: 45)
  --dry-run              Print planned SSH operations without connecting
  -h, --help             Show this help message
EOF
}

require_value() {
  if [[ "$2" -lt 2 ]]; then
    echo "ERROR: Option '$1' requires a value." >&2
    usage
    exit 1
  fi
}

check_tcp_port() {
  local target_host="$1"
  local target_port="$2"
  if command -v nc >/dev/null 2>&1; then
    nc -z -w 3 "${target_host}" "${target_port}" >/dev/null 2>&1
    return $?
  fi
  if command -v python3 >/dev/null 2>&1; then
    python3 - "${target_host}" "${target_port}" <<'PYEOF'
import socket, sys
s = socket.socket()
s.settimeout(3.0)
try:
    s.connect((sys.argv[1], int(sys.argv[2])))
    sys.exit(0)
except OSError:
    sys.exit(1)
finally:
    s.close()
PYEOF
    return $?
  fi
  return 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --hosts) require_value "$1" "$#"; HOSTS="$2"; shift 2 ;;
    --owner) require_value "$1" "$#"; OWNER="$2"; shift 2 ;;
    --user) require_value "$1" "$#"; SSH_USER="$2"; shift 2 ;;
    --student) require_value "$1" "$#"; STUDENT_USER="$2"; shift 2 ;;
    --tag) require_value "$1" "$#"; IMAGE_TAG="$2"; shift 2 ;;
    --dry-run) DRY_RUN=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage; exit 1 ;;
  esac
done

if [[ "${DRY_RUN}" == "true" ]]; then
  HOSTS="${HOSTS:-robot-01.local}"
  OWNER="${OWNER:-your-github-owner}"
fi

if [[ -z "${HOSTS}" || -z "${OWNER}" ]]; then
  echo "ERROR: --hosts and --owner are required." >&2
  usage
  exit 1
fi

OWNER_LOWER="$(echo "${OWNER}" | tr '[:upper:]' '[:lower:]')"
HOST_IMAGE="ghcr.io/${OWNER_LOWER}/robotics-pi-host:${IMAGE_TAG}"
SSH_OPTS=(-o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new)

read -r -a HOST_ARRAY <<< "${HOSTS}"

for host in "${HOST_ARRAY[@]}"; do
  echo "============================================================"
  echo "Target: ${host} -> ${HOST_IMAGE}"
  echo "============================================================"

  if [[ "${DRY_RUN}" == "true" ]]; then
    echo "[dry-run] ssh ${SSH_USER}@${host} 'bootc status'"
    echo "[dry-run] ssh ${SSH_USER}@${host} 'sudo bootc switch ${HOST_IMAGE} && sudo systemctl reboot'"
    echo "[dry-run] Wait for ${host} reboot and verify Greenboot status (Boot Status is GREEN)"
    echo "[dry-run] ssh ${SSH_USER}@${host} 'sudo /usr/local/bin/provision-student ${STUDENT_USER}'"
    echo "[dry-run] Verify HTTP 200/302 on :8080 (code-server), HTTPS 200/302 on :9090 (Cockpit), and TCP :8765 (Foxglove Bridge)"
    continue
  fi

  echo "[1/5] Checking connectivity and current bootc status..."
  ssh "${SSH_OPTS[@]}" "${SSH_USER}@${host}" "bootc status"

  echo "[2/5] Switching host image to ${HOST_IMAGE} and rebooting..."
  ssh "${SSH_OPTS[@]}" "${SSH_USER}@${host}" "sudo bootc switch ${HOST_IMAGE} && sudo systemctl reboot" || true

  echo "[3/5] Waiting for ${host} to return from reboot..."
  sleep 15
  READY=false
  for _ in $(seq 1 40); do
    if ssh "${SSH_OPTS[@]}" "${SSH_USER}@${host}" "true" 2>/dev/null; then
      READY=true
      break
    fi
    sleep 5
  done

  if [[ "${READY}" != "true" ]]; then
    echo "ERROR: Timed out waiting for ${host} to return after reboot." >&2
    exit 1
  fi

  echo "[3b/5] Verifying Greenboot health status (Boot Status is GREEN)..."
  GREENBOOT_OK=false
  GREENBOOT_MOTD=""
  for _ in $(seq 1 12); do
    GREENBOOT_MOTD="$(ssh "${SSH_OPTS[@]}" "${SSH_USER}@${host}" \
      "cat /etc/motd.d/boot-status /run/motd.d/boot-status 2>/dev/null || true")"
    if grep -q "Boot Status is GREEN" <<< "${GREENBOOT_MOTD}"; then
      GREENBOOT_OK=true
      break
    fi
    sleep 5
  done

  if [[ "${GREENBOOT_OK}" != "true" ]]; then
    echo "ERROR: Greenboot did not report 'Boot Status is GREEN' on ${host}." >&2
    echo "Observed MOTD: ${GREENBOOT_MOTD:-<empty>}" >&2
    exit 1
  fi
  echo "  Greenboot MOTD verified: Boot Status is GREEN"

  echo "[4/5] Provisioning student account '${STUDENT_USER}' and robotics-dev Quadlet..."
  ssh "${SSH_OPTS[@]}" "${SSH_USER}@${host}" "sudo /usr/local/bin/provision-student '${STUDENT_USER}'"

  echo "[5/5] Verifying live student endpoints on ${host}..."
  CODE_STATUS="000"
  COCKPIT_STATUS="000"
  FOXGLOVE_OK=false
  for _ in $(seq 1 10); do
    CODE_STATUS="$(curl -s -m 5 -o /dev/null -w '%{http_code}' "http://${host}:8080" || echo "000")"
    COCKPIT_STATUS="$(curl -sk -m 5 -o /dev/null -w '%{http_code}' "https://${host}:9090" || echo "000")"
    if check_tcp_port "${host}" 8765; then
      FOXGLOVE_OK=true
    fi
    if [[ ( "${CODE_STATUS}" == "200" || "${CODE_STATUS}" == "302" ) \
       && ( "${COCKPIT_STATUS}" == "200" || "${COCKPIT_STATUS}" == "302" ) \
       && "${FOXGLOVE_OK}" == "true" ]]; then
      break
    fi
    sleep 3
  done

  echo "  code-server (:8080) HTTP status: ${CODE_STATUS}"
  echo "  Cockpit     (:9090) HTTPS status: ${COCKPIT_STATUS}"
  if [[ "${FOXGLOVE_OK}" == "true" ]]; then
    echo "  Foxglove    (:8765) TCP port: OPEN"
  else
    echo "  Foxglove    (:8765) TCP port: CLOSED" >&2
  fi

  if [[ ( "${CODE_STATUS}" != "200" && "${CODE_STATUS}" != "302" ) \
     || ( "${COCKPIT_STATUS}" != "200" && "${COCKPIT_STATUS}" != "302" ) \
     || "${FOXGLOVE_OK}" != "true" ]]; then
    echo "ERROR: One or more endpoint verification checks failed on ${host}." >&2
    exit 1
  fi
done

echo "Fleet bootstrap run finished."
