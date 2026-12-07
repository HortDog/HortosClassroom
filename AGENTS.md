# Classroom Robotics Pi Fleet — Agent Guardrails

## Architecture Invariants (Do Not Deviate)
1. **Immutable Host OS:** Build from `quay.io/fedora/fedora-bootc:45` targeting `linux/arm64` (`aarch64`). Never rely on post-install `dnf` or `rpm-ostree` package layering on target Pis.
2. **Self-Healing Boot:** Install `greenboot` and `greenboot-default-health-checks` in the host image and enable `greenboot-healthcheck.service`.
3. **No Mid-Class Reboots:** Mask `bootc-fetch-apply-updates.timer` in the host image; fleet upgrades must be explicitly triggered by the instructor.
4. **Student Dev Isolation:** All ROS 2, Foxglove Bridge, and `code-server` workloads run inside a rootless Podman Quadlet managed under `/usr/share/containers/systemd/users/`. Never install ROS 2 or `code-server` directly on the Fedora host.
5. **DDS Isolation:** Default `ROS_AUTOMATIC_DISCOVERY_RANGE=LOCALHOST` and `RMW_IMPLEMENTATION=rmw_cyclonedds_cpp` inside the student container to prevent Wi-Fi DDS cross-talk across classroom robots.
6. **Zero Baked Secrets:** Never commit or bake Wi-Fi PSKs, SSH private keys, `code-server` passwords, or GitHub PATs into Containerfiles, git history, or public GHCR images.
7. **Registry & CI:** Publish images exclusively to `ghcr.io` using native ARM GitHub Actions runners (`ubuntu-24.04-arm`). Do not use Docker Hub as a push target.
8. **Offline-First Documentation:** `docs/index.html` must remain a single self-contained HTML5 file with zero external CSS/JS/font CDN calls so it loads reliably from `file://`, local Pis, or air-gapped classroom networks.

## Human Approval Checkpoints (Mandatory Stop)
Stop and request explicit human approval before executing any of the following:
- Pushing commits or tags to a remote GitHub repository.
- Modifying GitHub repository or GHCR package visibility settings.
- Executing `scripts/flash-pi.sh` against any physical block device (`/dev/sd*`, `/dev/mmcblk*`, `/dev/disk*`).
- Running `bootc switch` or `reboot` over SSH against live Raspberry Pi hardware.

## Code Quality & Verification Standards
- All shell scripts must use `#!/usr/bin/env bash`, `set -euo pipefail`, and pass `shellcheck`.
- All GitHub Actions workflows must pass YAML syntax validation and pin major action versions.
- Every Containerfile must clean package caches in the same `RUN` layer and avoid interactive prompts.
- After scaffolding, run all local verification checks listed in `SPEC.md` Section 7 and report results in a Verification Artifact before requesting deployment sign-off.
