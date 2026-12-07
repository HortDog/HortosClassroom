#!/usr/bin/env bash
set -euo pipefail

IMAGE=""
DEVICE=""
HOSTNAME_VAL=""
SSH_KEY=""
TARGET="rpi4"
WIFI_PROFILE=""
DRY_RUN=false
ASSUME_YES=false

usage() {
  cat <<'EOF'
Usage: ./scripts/flash-pi.sh [options]

Options:
  --image <path>              Path to Fedora IoT 45 aarch64 .raw.xz image (required)
  --device </dev/sdX>         Target removable SD card block device (required)
  --hostname <robot-01>       Hostname to assign to the Pi (required)
  --ssh-key <path.pub>        Admin SSH public key to inject (required)
  --target <rpi4|rpi5>        arm-image-installer board target (default: rpi4)
  --wifi-nmconnection <file>  Optional NetworkManager .nmconnection file (never commit!)
  --dry-run                   Validate arguments and print commands without writing
  --yes                       Skip interactive confirmation prompt
  -h, --help                  Show this help message
EOF
}

require_value() {
  if [[ "$2" -lt 2 ]]; then
    echo "ERROR: Option '$1' requires a value." >&2
    usage
    exit 1
  fi
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --image) require_value "$1" "$#"; IMAGE="$2"; shift 2 ;;
    --device) require_value "$1" "$#"; DEVICE="$2"; shift 2 ;;
    --hostname) require_value "$1" "$#"; HOSTNAME_VAL="$2"; shift 2 ;;
    --ssh-key) require_value "$1" "$#"; SSH_KEY="$2"; shift 2 ;;
    --target) require_value "$1" "$#"; TARGET="$2"; shift 2 ;;
    --wifi-nmconnection) require_value "$1" "$#"; WIFI_PROFILE="$2"; shift 2 ;;
    --dry-run) DRY_RUN=true; shift ;;
    --yes) ASSUME_YES=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage; exit 1 ;;
  esac
done

if [[ "${DRY_RUN}" == "true" ]]; then
  IMAGE="${IMAGE:-Fedora-IoT-raw-45.aarch64.raw.xz}"
  DEVICE="${DEVICE:-/dev/sdX}"
  HOSTNAME_VAL="${HOSTNAME_VAL:-robot-01}"
  SSH_KEY="${SSH_KEY:-${HOME:-/root}/.ssh/id_ed25519.pub}"
fi

if [[ -z "${IMAGE}" || -z "${DEVICE}" || -z "${HOSTNAME_VAL}" || -z "${SSH_KEY}" ]]; then
  echo "ERROR: --image, --device, --hostname, and --ssh-key are required." >&2
  usage
  exit 1
fi

INSTALL_CMD=(
  sudo arm-image-installer
  "--image=${IMAGE}"
  "--target=${TARGET}"
  "--media=${DEVICE}"
  --resizefs
  "--addkey=${SSH_KEY}"
  --norootpass
  -y
)

if [[ "${DRY_RUN}" == "true" ]]; then
  echo "[dry-run] Would validate removable unmounted block device: ${DEVICE}"
  echo "[dry-run] Would execute:"
  printf ' '
  printf ' %q' "${INSTALL_CMD[@]}"
  echo ""
  echo "[dry-run] Would set hostname '${HOSTNAME_VAL}' on flashed root filesystem."
  if [[ -n "${WIFI_PROFILE}" ]]; then
    echo "[dry-run] Would copy NetworkManager profile '${WIFI_PROFILE}' (mode 0600) to /etc/NetworkManager/system-connections/."
  fi
  exit 0
fi

# Live safety checks
if ! command -v arm-image-installer >/dev/null 2>&1; then
  echo "ERROR: arm-image-installer not found. Install with: sudo dnf install arm-image-installer" >&2
  exit 1
fi

if [[ ! -f "${IMAGE}" ]]; then
  echo "ERROR: Image file not found: ${IMAGE}" >&2
  exit 1
fi

if [[ ! -f "${SSH_KEY}" ]]; then
  echo "ERROR: SSH public key not found: ${SSH_KEY}" >&2
  exit 1
fi

if [[ -n "${WIFI_PROFILE}" && ! -f "${WIFI_PROFILE}" ]]; then
  echo "ERROR: Wi-Fi profile not found: ${WIFI_PROFILE}" >&2
  exit 1
fi

if [[ ! -b "${DEVICE}" ]]; then
  echo "ERROR: Target is not a valid block device: ${DEVICE}" >&2
  exit 1
fi

DEV_NAME="$(basename "${DEVICE}")"
RM_FLAG="$(lsblk -dn -o RM "${DEVICE}" 2>/dev/null | tr -d '[:space:]' || echo "0")"
if [[ "${RM_FLAG}" != "1" ]]; then
  echo "ERROR: Refusing to flash non-removable device '${DEVICE}' (RM=${RM_FLAG})." >&2
  exit 1
fi

if lsblk -n -o MOUNTPOINT "${DEVICE}" | grep -q '[^[:space:]]'; then
  echo "ERROR: Device '${DEVICE}' has mounted partitions. Unmount them before flashing." >&2
  lsblk "${DEVICE}"
  exit 1
fi

echo "Target device summary (${DEV_NAME}):"
lsblk -o NAME,SIZE,MODEL,TRAN,RM "${DEVICE}"

if [[ "${ASSUME_YES}" != "true" ]]; then
  read -r -p "DESTROY ALL DATA on ${DEVICE} and flash '${HOSTNAME_VAL}'? Type YES to continue: " REPLY
  if [[ "${REPLY}" != "YES" ]]; then
    echo "Aborted."
    exit 1
  fi
fi

"${INSTALL_CMD[@]}"
sudo partprobe "${DEVICE}" || true
sleep 2

# Inject hostname and optional Wi-Fi profile into the OSTree deployment's /etc
MNT_DIR="$(mktemp -d)"
cleanup() {
  sudo umount "${MNT_DIR}" >/dev/null 2>&1 || true
  rmdir "${MNT_DIR}" >/dev/null 2>&1 || true
}
trap cleanup EXIT

ROOT_PART="$(lsblk -nr -o PATH,LABEL "${DEVICE}" | awk '$2 ~ /fedora|root/ {print $1; exit}')"
if [[ -z "${ROOT_PART}" ]]; then
  ROOT_PART="$(lsblk -nr -o PATH,TYPE "${DEVICE}" | awk '$2 == "part" {p=$1} END {print p}')"
fi

if [[ -z "${ROOT_PART}" ]]; then
  echo "ERROR: Could not identify root partition on '${DEVICE}'." >&2
  exit 1
fi

sudo mount "${ROOT_PART}" "${MNT_DIR}"

DEPLOY_ETC=""
while IFS= read -r -d '' candidate; do
  DEPLOY_ETC="${candidate}"
  break
done < <(find "${MNT_DIR}/ostree/deploy" -maxdepth 4 -type d -name etc -print0 2>/dev/null)

TARGET_ETC="${DEPLOY_ETC:-${MNT_DIR}/etc}"
echo "${HOSTNAME_VAL}" | sudo tee "${TARGET_ETC}/hostname" >/dev/null
echo "Configured hostname '${HOSTNAME_VAL}' in ${TARGET_ETC}/hostname."

if [[ -n "${WIFI_PROFILE}" ]]; then
  WIFI_BASENAME="$(basename "${WIFI_PROFILE}")"
  sudo install -d -m 0755 "${TARGET_ETC}/NetworkManager/system-connections"
  sudo install -m 0600 "${WIFI_PROFILE}" "${TARGET_ETC}/NetworkManager/system-connections/${WIFI_BASENAME}"
  echo "Installed Wi-Fi profile '${WIFI_BASENAME}'."
fi

sync
echo "Flash complete for ${HOSTNAME_VAL}. Safely remove the SD card and boot the Pi."
