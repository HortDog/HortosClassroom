# Classroom Robotics Pi Fleet (Fedora 45 Immutable + ROS 2)

A reproducible, GitOps-managed fleet setup for classroom robotics Raspberry Pis using **Fedora 45 `bootc`**, **Cockpit**, **Greenboot**, **rootless Podman Quadlets**, **Ubuntu + ROS 2**, **Foxglove Bridge**, and **code-server**, built natively for `linux/arm64` via GitHub Actions and published to **GitHub Container Registry (`ghcr.io`)**.

## Student Quick-Start URLs
Replace `01` with the bench robot number (or open [`docs/index.html`](docs/index.html) locally in any browser for an interactive selector):

| Service | Endpoint | Purpose |
| :--- | :--- | :--- |
| **code-server (VS Code)** | `http://robot-01.local:8080` | Browser IDE + integrated ROS 2 terminal |
| **Foxglove / Lichtblick** | `ws://robot-01.local:8765` | Live telemetry plots, topics, and 3D TF visualization |
| **Cockpit Web Console** | `https://robot-01.local:9090` | CPU/RAM graphs, Wi-Fi status, `dmesg` logs, Podman control |
| **SSH (Host Shell)** | `ssh student@robot-01.local` | Host diagnostics and `reset-env` recovery |

## Using with Google Antigravity
1. Open this folder in Google Antigravity (`AGENTS.md` is loaded automatically).
2. Run:
   ```text
   /plan Implement SPEC.md. Ask me for any missing values from Section 2 before generating the Implementation Plan and Task List.
   ```
3. Review the Implementation Plan and approve each phase checkpoint.

## Quick Deployment Summary
1. Copy `.env.example` to `.env` (gitignored) and set your `GITHUB_OWNER`, `ROS_DISTRO`, and fleet settings.
2. Push this repository to GitHub; `.github/workflows/build.yml` builds both `aarch64` images natively on `ubuntu-24.04-arm` and pushes them to `ghcr.io`.
3. **One-time step:** In GitHub **Packages**, switch both `robotics-pi-host` and `robotics-dev` visibility from **Private** to **Public** so Pis can pull anonymously.
4. Flash an upstream Fedora IoT 45 `aarch64` `.raw.xz` image onto a pilot SD card:
   ```bash
   ./scripts/flash-pi.sh \
     --image Fedora-IoT-raw-45.aarch64.raw.xz \
     --device /dev/sdX \
     --hostname robot-01 \
     --ssh-key ~/.ssh/id_ed25519.pub \
     --dry-run
   ```
5. Switch the booted Pi onto your custom immutable image and provision the `student` user:
   ```bash
   ./scripts/bootstrap-fleet.sh \
     --hosts "robot-01.local" \
     --owner <your-github-owner>
   ```

## Hardware & Kernel Notes
- **Raspberry Pi 4B:** Full support for USB microcontrollers (`/dev/ttyUSB*`, `/dev/ttyACM*`), USB webcams, USB LiDARs, I2C, SPI, and GPIO.
- **Raspberry Pi 5:** Fedora 45 uses the upstream mainline kernel. USB peripherals and standard I2C/SPI work well, but official Raspberry Pi **CSI cameras** and vendor **audio HATs** may lack mainline driver support—validate on a pilot board before scaling.
- **No DDS Wi-Fi Storms:** Student containers default to `ROS_AUTOMATIC_DISCOVERY_RANGE=LOCALHOST` and CycloneDDS so classroom robots do not cross-talk.
