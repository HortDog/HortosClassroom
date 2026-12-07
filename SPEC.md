# SPEC: Immutable Fedora 45 Robotics Fleet for Classroom Raspberry Pis

## 1. Objective
Build a reproducible, GitOps-managed repository that produces and deploys two `linux/arm64` OCI images to GitHub Container Registry (`ghcr.io`) for a fleet of classroom robotics Raspberry Pis, paired with an offline-capable HTML lab manual:
1. **`robotics-pi-host`** — Immutable Fedora 45 `bootc` host OS providing Cockpit web diagnostics, Avahi mDNS (`robot-XX.local`), hardware `udev` rules, Greenboot automatic rollback, a global rootless Podman Quadlet, and a local copy of the lab guide.
2. **`robotics-dev`** — Ubuntu-based ROS 2 + Foxglove Bridge + `code-server` container that runs rootlessly per student user, persists `~/workspace`, and can be reset in one command.
3. **`docs/index.html`** — Single-file, offline-capable HTML5 lab manual with an interactive `robot-XX` selector, Student Quick-Start, printable bench handout, and Instructor Fleet Guide.

## 2. Parameters to Resolve Before Execution
During `/plan` discovery, prompt the user for any missing values (or load from `.env.example` -> `.env`, gitignored):

| Parameter | Example / Default | Required |
| :--- | :--- | :--- |
| `GITHUB_OWNER` | `your-github-username-or-org` | Yes |
| `GITHUB_REPO` | `classroom-robotics-pi` | Yes |
| `ROS_DISTRO` | `lyrical` (fallback: `jazzy`) | Default: `lyrical` |
| `TIMEZONE` | `Australia/Brisbane` | Default: `Australia/Brisbane` |
| `STUDENT_USER` | `student` | Default: `student` |
| `CODE_SERVER_AUTH` | `none` (isolated LAN) or `password` (campus Wi-Fi) | Default: `none` |
| `PI_MODEL` | `rpi4` (Raspberry Pi 4B) or `rpi5` | Yes |
| `FLEET_PREFIX` | `robot-` (yields `robot-01` .. `robot-NN`) | Default: `robot-` |
| `FLEET_COUNT` | `20` | Yes |

## 3. Target Repository Layout
```text
.
├── AGENTS.md
├── SPEC.md
├── README.md
├── .gitignore
├── .env.example
├── .github/
│   └── workflows/
│       ├── build.yml
│       └── docs.yml
├── docs/
│   └── index.html
├── host/
│   ├── Containerfile
│   └── files/
│       ├── etc/
│       │   ├── greenboot/
│       │   │   └── check/
│       │   │       └── required.d/
│       │   │           └── 10_robotics_host_check.sh
│       │   └── udev/
│       │       └── rules.d/
│       │           └── 99-robotics.rules
│       └── usr/
│           ├── lib/
│           │   └── sysusers.d/
│           │       └── robotics-groups.conf
│           ├── local/
│           │   └── bin/
│           │       ├── provision-student
│           │       └── reset-env
│           └── share/
│               └── containers/
│                   └── systemd/
│                       └── users/
│                           └── robotics-dev.container
├── dev/
│   ├── Containerfile
│   └── entrypoint.sh
└── scripts/
    ├── flash-pi.sh
    └── bootstrap-fleet.sh
```

## 4. Component Specifications

### 4.1 Host Immutable OS (`host/Containerfile`)
- **Base image:** `quay.io/fedora/fedora-bootc:45`
- **Build context:** Repository root (`.`) with `file: ./host/Containerfile` so both `host/files/` and `docs/index.html` can be copied cleanly.
- **Build args:** `GITHUB_OWNER`, `ROS_DISTRO=lyrical`, `TIMEZONE=Australia/Brisbane`, `FLEET_PREFIX=robot-`, `FLEET_COUNT=20` (substituted into `robotics-dev.container` and `/usr/share/doc/robotics-lab/index.html` during build).
- **Packages to install via `dnf install -y` (clean cache in same layer):**
  - `cockpit-system`, `cockpit-podman`, `cockpit-networkmanager`
  - `avahi`, `nss-mdns`
  - `greenboot`, `greenboot-default-health-checks`
  - `podman`, `firewalld`, `usbutils`, `i2c-tools`, `tmux`
- **Systemd service state:**
  - Enable: `cockpit.socket`, `avahi-daemon.service`, `firewalld.service`, `greenboot-healthcheck.service`.
  - Mask: `bootc-fetch-apply-updates.timer` (prevents unexpected mid-class reboots).
- **Firewall rules (applied offline during image build):**
  - Run `firewall-offline-cmd --add-service=cockpit --add-service=mdns --add-port=8080/tcp --add-port=8765/tcp`.
- **Files copied into image:**
  - `/usr/lib/sysusers.d/robotics-groups.conf` (mode `0644`)
  - `/etc/udev/rules.d/99-robotics.rules` (mode `0644`)
  - `/etc/greenboot/check/required.d/10_robotics_host_check.sh` (mode `0755`)
  - `/usr/local/bin/provision-student` (mode `0755`)
  - `/usr/local/bin/reset-env` (mode `0755`)
  - `/usr/share/containers/systemd/users/robotics-dev.container` (mode `0644`)
  - `/usr/share/doc/robotics-lab/index.html` (mode `0644`)

### 4.2 Hardware Groups, udev Rules, and Greenboot Health Check
- **`robotics-groups.conf` (`/usr/lib/sysusers.d/`):**
  - Declare system groups `i2c`, `spi`, and `gpio` (`g i2c -`, `g spi -`, `g gpio -`) so Fedora bootc creates them deterministically before `udev` rules evaluate.
- **`99-robotics.rules` (`/etc/udev/rules.d/`):**
  - Grant group `dialout` `MODE="0660"` on `SUBSYSTEM=="tty", KERNEL=="ttyUSB[0-9]*|ttyACM[0-9]*"`.
  - Grant group `i2c` `MODE="0660"` on `SUBSYSTEM=="i2c-dev", KERNEL=="i2c-[0-9]*"`.
  - Grant group `spi` `MODE="0660"` on `SUBSYSTEM=="spidev", KERNEL=="spidev*"`.
  - Grant group `gpio` `MODE="0660"` on `SUBSYSTEM=="gpio", KERNEL=="gpiochip[0-9]*"`.
- **`10_robotics_host_check.sh` (`/etc/greenboot/check/required.d/`):**
  - Verify `systemctl is-active --quiet cockpit.socket` and `systemctl is-active --quiet avahi-daemon.service`.
  - Exit non-zero with diagnostic log output if either fails so Greenboot retries and rolls back to the previous working `bootc` deployment.

### 4.3 Rootless Quadlet and Student Helper Scripts
- **`robotics-dev.container` (`/usr/share/containers/systemd/users/`):**
  - `Image=ghcr.io/__GITHUB_OWNER__/robotics-dev:__ROS_DISTRO__-arm64`
  - `ContainerName=robotics-dev`
  - `UserNS=keep-id:uid=1000,gid=1000`
  - `GroupAdd=keep-groups`
  - `Network=host`
  - `SecurityLabelDisable=true`
  - Volumes:
    - `%h/workspace:/home/student/workspace:Z`
    - `%h/.local/share/code-server:/home/student/.local/share/code-server:Z`
  - Optional device passthrough (leading `-` prevents failure when hardware is unplugged):
    - `AddDevice=-/dev/ttyUSB0:/dev/ttyUSB0`
    - `AddDevice=-/dev/ttyACM0:/dev/ttyACM0`
    - `AddDevice=-/dev/i2c-1:/dev/i2c-1`
    - `AddDevice=-/dev/spidev0.0:/dev/spidev0.0`
    - `AddDevice=-/dev/gpiochip0:/dev/gpiochip0`
  - Environment:
    - `TZ=__TIMEZONE__`
    - `ROS_AUTOMATIC_DISCOVERY_RANGE=LOCALHOST`
    - `RMW_IMPLEMENTATION=rmw_cyclonedds_cpp`
  - `[Service]`: `Restart=always`, `TimeoutStartSec=300`
  - `[Install]`: `WantedBy=default.target`
- **`provision-student` (`/usr/local/bin/provision-student`):**
  - Idempotent root script accepting optional username argument (default `student`).
  - Creates the user if absent (UID 1000 preferred), adds to `dialout,i2c,spi,gpio`, creates `~/workspace` and `~/.local/share/code-server` with proper ownership, enables linger (`loginctl enable-linger "$USER"`), reloads the user systemd daemon, pre-pulls the Quadlet image as that user, and starts `robotics-dev.service`.
- **`reset-env` (`/usr/local/bin/reset-env`):**
  - Run directly by the student without `sudo`.
  - Stops `systemctl --user stop robotics-dev.service`, removes any stale `robotics-dev` container (`podman rm -f robotics-dev || true`), optionally accepts `--pull` to fetch the latest image from GHCR, and restarts `systemctl --user start robotics-dev.service`.
  - **Invariant:** Never modifies or deletes `~/workspace`.

### 4.4 Student Robotics Dev Container (`dev/Containerfile` & `dev/entrypoint.sh`)
- **Base image:** `ARG ROS_DISTRO=lyrical` -> `FROM docker.io/library/ros:${ROS_DISTRO}-ros-base`
- **Packages:** `curl`, `git`, `sudo`, `vim`, `nano`, `usbutils`, `i2c-tools`, `python3-pip`, `python3-serial`, `python3-colcon-common-extensions`, `ros-${ROS_DISTRO}-foxglove-bridge`, `ros-${ROS_DISTRO}-rmw-cyclonedds-cpp`.
- **IDE:** Install `code-server` via official installer (`curl -fsSL https://code-server.dev/install.sh | sh`).
- **User setup:** Rename/create UID 1000 user `student` with passwordless `sudo` inside the container, auto-source `/opt/ros/${ROS_DISTRO}/setup.bash` and `~/workspace/install/setup.bash` in `/home/student/.bashrc`, and pre-install VS Code extensions `ms-python.python` and `ms-vscode.cpptools`.
- **`dev/entrypoint.sh`:**
  - Sources ROS 2 and student workspace overlay if present.
  - Launches `ros2 launch foxglove_bridge foxglove_bridge_launch.xml port:=8765 address:=0.0.0.0` in background and traps `TERM`/`INT` to shut it down cleanly.
  - Supports `CODE_SERVER_AUTH` env var (`none` default; `password` if `PASSWORD` env var is set).
  - `exec code-server --bind-addr 0.0.0.0:8080 --auth "${CODE_SERVER_AUTH:-none}" "$HOME/workspace"`.
- **Exposed ports:** `8080` (`code-server`), `8765` (Foxglove Bridge).

### 4.5 CI/CD Pipelines (`.github/workflows/build.yml` & `.github/workflows/docs.yml`)
- **`build.yml`:**
  - Triggers: `push` to `main`, `pull_request` (lint + build without push), and `workflow_dispatch` (with optional `ros_distro` input).
  - Permissions: `contents: read`, `packages: write`.
  - Jobs:
    1. `lint`: Runs `shellcheck` on all shell scripts, validates workflow YAML, and checks `docs/index.html` offline invariants and inline JS syntax.
    2. `build-images` (`needs: lint`, `runs-on: ubuntu-24.04-arm`):
       - `robotics-pi-host` (`context: .`, `file: ./host/Containerfile`, `tag: "45"`, passes `GITHUB_OWNER`, `ROS_DISTRO`, `TIMEZONE`).
       - `robotics-dev` (`context: ./dev`, `file: ./dev/Containerfile`, `tag: "${ROS_DISTRO}-arm64"`, passes `ROS_DISTRO`).
       - Uses `docker/login-action@v3` and `docker/build-push-action@v6`.
       - Pushes only on non-PR events (`push: ${{ github.event_name != 'pull_request' }}`).
       - Sets `org.opencontainers.image.source` and `org.opencontainers.image.revision` labels.
- **`docs.yml`:**
  - Triggers on `push` to `main` touching `docs/**` and `workflow_dispatch`.
  - Deploys `docs/` to GitHub Pages via `actions/upload-pages-artifact@v3` and `actions/deploy-pages@v4`.

### 4.6 Fleet Flashing & Rollout Scripts (`scripts/`)
- **`scripts/flash-pi.sh`:**
  - Usage: `./scripts/flash-pi.sh --image <fedora-iot-45.raw.xz> --device </dev/sdX> --hostname <robot-01> --ssh-key <~/.ssh/id_ed25519.pub> [--target rpi4] [--wifi-nmconnection <file>] [--dry-run] [--yes]`
  - Validates block device is removable and not mounted before invoking `arm-image-installer` with `--resizefs` and `--addkey`, then writes hostname (and optional Wi-Fi NetworkManager profile).
  - Requires interactive confirmation unless `--yes` is explicitly passed; prints exact actions cleanly under `--dry-run`.
- **`scripts/bootstrap-fleet.sh`:**
  - Usage: `./scripts/bootstrap-fleet.sh --hosts "robot-01.local robot-02.local" --owner <github-owner> [--user root] [--student student] [--dry-run]`
  - Over SSH per host:
    1. Checks connectivity and current `bootc status`.
    2. Executes `sudo bootc switch ghcr.io/<owner>/robotics-pi-host:45`.
    3. Reboots and waits for host return + verifies Greenboot MOTD (`Boot Status is GREEN`).
    4. Runs `sudo /usr/local/bin/provision-student <student>`.
    5. Verifies HTTP `200`/`302` on `:8080`, Cockpit on `:9090`, and open WebSocket port `:8765`.

### 4.7 Human-Readable Usage Guide (`docs/index.html`)
- Single-file, zero-dependency HTML5 manual (no external CDN CSS/JS/fonts).
- Interactive sticky robot selector (`01`..`20`, persisted in `localStorage` and `?robot=XX` URL parameter) that dynamically rewrites all endpoints, links, SVG labels, and CLI commands.
- Audience tabs (**Student Quick-Start** and **Instructor Fleet Guide**) using `hidden="until-found"` so browser `Ctrl+F` searches both views.
- Includes light/dark theme toggle, one-click Copy buttons, inline SVG 3-layer architecture diagram, Student Quick-Start checklist, hardware check commands, `reset-env` recovery callout, troubleshooting accordion, and `@media print` stylesheet for 1–2 page bench handouts.
- Baked into `/usr/share/doc/robotics-lab/index.html` inside `host/Containerfile`.

## 5. Phased Execution Plan (For Antigravity Agent)
1. **Phase 1 — Repository Scaffolding & Local Validation:**
   - Generate all files in Section 3 and run all local checks (Sections 7.1 & 7.4).
   - **GATE 1:** Present Verification Artifact and request approval to initialize/push the GitHub repo.
2. **Phase 2 — Remote CI Build & GHCR Publication:**
   - Push to `main` and monitor the GitHub Actions `ubuntu-24.04-arm` workflow.
   - **GATE 2 (Human Action Required):** Switch both GHCR packages (`robotics-pi-host` and `robotics-dev`) from Private to **Public** under GitHub Packages settings.
3. **Phase 3 — Single-Pi Pilot Before Fleet Rollout:**
   - **GATE 3:** Run `flash-pi.sh` and `bootstrap-fleet.sh` against pilot board `robot-01`, verify Section 7.3 checks pass, then scale to `robot-02` .. `robot-NN`.

## 6. Out of Scope
- Building custom `.raw` SD card images via `bootc-image-builder` (use upstream Fedora IoT `.raw.xz` + `bootc switch`).
- Configuring Raspberry Pi 5 CSI cameras or vendor-specific audio HATs (documented as mainline kernel limitations in `README.md` and `docs/index.html`).

## 7. Verification & Acceptance Criteria

### 7.1 Local Automated Checks (Agent Must Run Before Gate 1)
- [ ] `shellcheck -S warning dev/entrypoint.sh host/files/etc/greenboot/check/required.d/10_robotics_host_check.sh host/files/usr/local/bin/provision-student host/files/usr/local/bin/reset-env scripts/flash-pi.sh scripts/bootstrap-fleet.sh` exits `0`.
- [ ] YAML parse of `.github/workflows/build.yml` and `.github/workflows/docs.yml` exits `0`.
- [ ] `./scripts/flash-pi.sh --dry-run` and `./scripts/bootstrap-fleet.sh --dry-run` execute cleanly without mutating devices or network hosts.
- [ ] Grep audit confirms zero plaintext passwords, SSH private keys, or unreplaced `__PLACEHOLDER__` tokens in committed scripts.

### 7.2 CI & Registry Checks (Phase 2)
- [ ] Both `robotics-pi-host:45` and `robotics-dev:lyrical-arm64` build cleanly on `ubuntu-24.04-arm` and push to `ghcr.io`.
- [ ] `podman manifest inspect ghcr.io/<owner>/robotics-pi-host:45` and `robotics-dev:lyrical-arm64` succeed anonymously after visibility is set to Public and report architecture `arm64`.

### 7.3 Pilot Raspberry Pi Acceptance Checks (Phase 3)
- [ ] `ssh student@robot-01.local` resolves via Avahi mDNS and displays `Boot Status is GREEN - Health Check SUCCESS`.
- [ ] `bootc status` shows `ghcr.io/<owner>/robotics-pi-host:45` as the booted deployment and `systemctl is-enabled bootc-fetch-apply-updates.timer` reports `masked`.
- [ ] Cockpit responds on `https://robot-01.local:9090` and displays the rootless `robotics-dev` container under the Podman tab.
- [ ] `code-server` responds on `http://robot-01.local:8080`, its integrated terminal runs `ros2 topic list` cleanly, and Foxglove connects to `ws://robot-01.local:8765`.
- [ ] Running `reset-env` recreates the container while preserving a test file created in `~/workspace/keep-me.txt`.
- [ ] Plugging in a USB microcontroller exposes `/dev/ttyUSB0` or `/dev/ttyACM0` inside the container with read/write access for `student`.

### 7.4 HTML Documentation Checks (Agent Must Run Before Gate 1)
- [ ] Zero external asset URLs in `docs/index.html` (`<script src=`, `<link href=`, `@import`).
- [ ] Inline `<script>` passes JavaScript syntax validation (`node --check`).
- [ ] Changing the robot selector updates `:8080`, `:9090`, `:8765`, and SSH commands dynamically.
- [ ] `@media print` stylesheet is present and formats the Student Quick-Start cleanly.
- [ ] `host/Containerfile` copies `docs/index.html` into `/usr/share/doc/robotics-lab/index.html`.
