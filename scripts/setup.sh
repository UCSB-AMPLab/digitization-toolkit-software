#!/bin/bash
# One-time provisioning script for Digitization Toolkit
#
# Run this ONCE on the Pi while connected to the internet.
# After completion the SD card can be imaged for offline distribution.
#
# What it does:
#   1. Stops any running services for a clean slate
#   2. Creates required system directories
#   3. Builds Docker images (frontend multi-stage, pulls postgres:16-alpine)
#   4. Installs backend pixi environment (conda-forge packages)
#   5. Links system camera libraries (picamera2 / libcamera)
#   6. Names the unit (captua.local), starts the DB, applies Alembic
#      migrations, then stops it
#
# Usage: sudo ./scripts/setup.sh
#        sudo CAPTUA_HOSTNAME=captua-2 ./scripts/setup.sh   (a second unit at a site)
#
# Version: 0.4.0

set -e

# readlink -f, so a script reached through a symlink still finds the checkout
# it belongs to rather than the symlink's parent.
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
# shellcheck source=captua-env.sh
. "$SCRIPT_DIR/captua-env.sh"

# Resolve the real (non-root) user so pixi runs under the correct home dir
if [ -n "$SUDO_USER" ]; then
    CAPTUA_USER="$SUDO_USER"
else
    # No SUDO_USER means a service unit or a plain root shell, where whoami
    # is root, and what this script does for "the user" would then be done
    # for root. The checkout's owner is the user the backend runs as.
    # Reproduced on the bench unit 2026-10-20 through provision-rclone.sh.
    CAPTUA_USER="$(stat -c %U "$PROJECT_ROOT" 2>/dev/null || whoami)"
fi
CAPTUA_USER_HOME=$(eval echo "~$CAPTUA_USER")
PIXI_BIN="$CAPTUA_USER_HOME/.pixi/bin/pixi"

# Pinned pixi for provisioning (NEH-170). The committed pixi.lock is
# lock-file format v7, written by pixi 0.73 (see backend/DEVELOPMENT.md);
# older pixi cannot read it at all, and an unpinned
# `curl | bash` gives every unit whatever is latest that day. Bump this pin
# and the lock format together, deliberately. v0.73.0 is what the bench and
# Rionegro units run. Keep in lockstep with README.md / README-SETUP.md.
PIXI_VERSION="v0.73.0"

if [ ! -x "$PIXI_BIN" ]; then
    echo "→ pixi not found — installing pinned pixi $PIXI_VERSION as $CAPTUA_USER..."
    # PIXI_VERSION must sit on bash's side of the pipe: the installer reads
    # it (VERSION="${PIXI_VERSION:-latest}"); prefixing curl would set it in
    # curl's environment only and silently install latest.
    sudo -u "$CAPTUA_USER" env HOME="$CAPTUA_USER_HOME" bash -c \
        "curl -fsSL https://pixi.sh/install.sh | PIXI_VERSION=$PIXI_VERSION bash"
    if [ ! -x "$PIXI_BIN" ]; then
        echo "✗ pixi install failed (still not found at $PIXI_BIN)."
        echo "  Install it manually as $CAPTUA_USER and re-run setup:"
        echo "    curl -fsSL https://pixi.sh/install.sh | PIXI_VERSION=$PIXI_VERSION bash"
        exit 1
    fi
fi

INSTALLED_PIXI="$(sudo -u "$CAPTUA_USER" "$PIXI_BIN" --version 2>/dev/null | awk '{print $2}' || true)"
if [ -n "$INSTALLED_PIXI" ] && [ "v$INSTALLED_PIXI" != "$PIXI_VERSION" ]; then
    echo "⚠ pixi $INSTALLED_PIXI is installed, but this repo is validated with"
    echo "  $PIXI_VERSION. If 'pixi install --locked' later fails on the"
    echo "  lock-file format, align it with:"
    echo "    pixi self-update --version ${PIXI_VERSION#v}"
fi

# Run a command as CAPTUA_USER, preserving the pixi bin in PATH
run_as_user() {
    sudo -u "$CAPTUA_USER" env HOME="$CAPTUA_USER_HOME" PATH="$CAPTUA_USER_HOME/.pixi/bin:$PATH" "$@"
}

COMPOSE="docker compose -f $PROJECT_ROOT/docker-compose.yml -f $PROJECT_ROOT/docker-compose.pi.yml"

cd "$PROJECT_ROOT"

echo "=========================================="
echo " Digitization Toolkit — Initial Setup"
echo "=========================================="
echo ""

# ---------------------------------------------------------------------------
# 0. Environment file
# ---------------------------------------------------------------------------
# Everything below reads .env — compose interpolates the database credentials
# into the db container's initdb, and Alembic's fallback DATABASE_HOST ("db")
# only resolves inside the compose network. Running without .env therefore
# fails late, deep in a psycopg traceback, with a half-initialized data dir.
if [ ! -f "$PROJECT_ROOT/.env" ]; then
    echo "→ No .env found — creating it from .env.example..."
    # 0600 from the start: captua-secrets later writes the real SECRET_KEY and
    # DB password into this file. It asserts mode 600 on every boot, but leaves
    # the mode as it is when it cannot establish a non-root owner.
    install -m 600 -o "$CAPTUA_USER" -g "$CAPTUA_USER" \
        "$PROJECT_ROOT/.env.example" "$PROJECT_ROOT/.env"
    echo "  HOST_IP and CORS_ORIGINS are set for the unit's name in step 6f."
    echo "  SECRET_KEY and DATABASE_PASSWORD may stay as placeholders:"
    echo "  captua-secrets.service generates per-unit values on first boot."
    echo ""
fi

# ---------------------------------------------------------------------------
# 0b. Resolve GitHub submodule URLs over HTTPS on this appliance (NEH-217)
# ---------------------------------------------------------------------------
# .gitmodules registers the submodules over SSH (developers push over SSH),
# but appliances have no GitHub key — and the repos are public, so HTTPS
# fetches work fine. A config-level rewrite survives any branch/tag checkout
# that restores .gitmodules; hand-editing that file does not: the next
# checkout restores the SSH URLs and the update fails mid-way with
# "Permission denied (publickey)" (the Rionegro unit was found running such an
# edit). The rewrite lives in
# CAPTUA_USER's global git config because the documented update workflow runs
# git pull / submodule update as that user.
echo "→ Configuring HTTPS fallback for GitHub submodule URLs..."
run_as_user git config --global url."https://github.com/".insteadOf "git@github.com:"
echo "  URLs under git@github.com: now resolve via https://github.com/  ✓"
echo ""

# ---------------------------------------------------------------------------
# 1. Stop any running services
# ---------------------------------------------------------------------------
echo "→ Stopping any running services..."
$COMPOSE down --remove-orphans 2>/dev/null || true
echo ""

# ---------------------------------------------------------------------------
# 2. System directories
# ---------------------------------------------------------------------------
echo "→ Creating system directories..."
mkdir -p /var/lib/captua/db/postgres
mkdir -p /var/lib/captua/mounts
mkdir -p /var/log/captua
chown -R "$CAPTUA_USER:$CAPTUA_USER" /var/lib/captua /var/log/captua 2>/dev/null || true
echo "  /var/lib/captua  ✓"
echo "  /var/log/captua  ✓"
echo ""

# ---------------------------------------------------------------------------
# 2b. Scoped privileged helper + sudoers rule (no polkit/D-Bus needed)
# ---------------------------------------------------------------------------
echo "→ Configuring storage mount permissions..."
"$SCRIPT_DIR/install-system-helper.sh"
echo ""

# ---------------------------------------------------------------------------
# 2b-i. Wi-Fi permissions rule. The backend runs as pi and joins or forgets
#       Wi-Fi networks through nmcli; NetworkManager refuses those calls from
#       a process outside a local session unless polkit grants them.
# ---------------------------------------------------------------------------
echo "→ Configuring Wi-Fi permissions..."
"$SCRIPT_DIR/install-network-permissions.sh"
echo ""

# ---------------------------------------------------------------------------
# 2c. Docker group membership (no sudo needed for docker after re-login)
# ---------------------------------------------------------------------------
echo "→ Adding $CAPTUA_USER to docker group..."
usermod -aG docker "$CAPTUA_USER"
echo "  $CAPTUA_USER added to docker group  ✓"
echo "  (Log out and back in after setup for this to take effect)"
echo ""

# ---------------------------------------------------------------------------
# 3. Docker images
# ---------------------------------------------------------------------------
echo "→ Pulling base images and building services..."
# nginx must be pulled here too: the production start path runs with
# --pull never (offline appliance), so anything not fetched during setup
# simply does not exist on a shipped card.
$COMPOSE pull db nginx
$COMPOSE build frontend
echo ""

# ---------------------------------------------------------------------------
# 4. Pixi backend environment
# ---------------------------------------------------------------------------
echo "→ Installing backend dependencies (pixi)..."
cd "$PROJECT_ROOT/backend"
run_as_user "$PIXI_BIN" install --locked
echo ""

# ---------------------------------------------------------------------------
# 5. Camera system library link (Raspberry Pi only)
# ---------------------------------------------------------------------------
echo "→ Installing system camera packages (picamera2 / libcamera)..."
# python3-picamera2 and python3-libcamera are Raspberry Pi OS system packages.
# On non-Pi hardware these will simply not be found in apt and the install
# will fail gracefully — that is expected and OK.
if apt-get install -y python3-picamera2 python3-libcamera 2>/dev/null; then
    echo "  python3-picamera2  ✓"
    echo "→ Linking system camera libraries into pixi environment..."
    run_as_user "$SCRIPT_DIR/provision-backend-env.sh" --camera-link
    echo ""
else
    echo "  Skipping camera link (picamera2 not available — OK on non-Pi hardware)"
    echo ""
fi

# ---------------------------------------------------------------------------
# 6. Installing packages and binaries for cameras
# ---------------------------------------------------------------------------

if sudo apt install -y gphoto2; then
    echo "gPhoto2 package installed"
    echo ""
else
    echo "gPhoto2 package not available in apt package manager."
    echo ""
fi

# python-gphoto2 must be built from source against the system libgphoto2
# (scripts/provision-backend-env.sh says why). Needs pip in the pixi env.
if run_as_user "$PIXI_BIN" run python -m pip --version >/dev/null 2>&1; then
    echo "→ Building python-gphoto2 against system libgphoto2..."
    sudo apt install -y libgphoto2-dev pkg-config gcc
    run_as_user "$SCRIPT_DIR/provision-backend-env.sh" --gphoto2-source
    echo ""
else
    echo "→ Skipping python-gphoto2 source build (no pip in the pixi env)"
    echo ""
fi

# ---------------------------------------------------------------------------
# 6a. CHDK camera USB access (libusb + udev rule)
# ---------------------------------------------------------------------------
# Shared with update.sh, not copied: scripts/provision-chdk-usb.sh is the one
# copy, called by both, so an appliance updating to a release with the CHDK
# backend gets this too, not only one freshly provisioned from scratch.
# Idempotent — safe on every provisioning run and every later update — and
# does not touch the captua service itself; see that script for the reasoning.
"$SCRIPT_DIR/provision-chdk-usb.sh"

# ---------------------------------------------------------------------------
# 6b. System clock hardening (survive power cuts without an RTC)
# ---------------------------------------------------------------------------
# Without a battery-backed clock the Pi resumes at the last saved tick after a
# power cut, which scrambles capture timestamps. fake-hwclock persists the time
# across reboots; chrony corrects it via NTP whenever the unit is online (such
# as now, during setup).
echo "→ Installing clock services (fake-hwclock, chrony)..."
if sudo apt install -y fake-hwclock chrony; then
    systemctl enable fake-hwclock 2>/dev/null || true
    systemctl enable chrony 2>/dev/null || true
    # Seed the saved clock now, while the time is correct
    fake-hwclock save 2>/dev/null || true
    echo "  fake-hwclock + chrony  ✓"
else
    echo "  clock services not available in apt — skipping"
fi
# On Trixie, fake-hwclock restores the clock with fake-hwclock-load.service, a
# oneshot unit without RemainAfterExit, so every later transaction that
# includes sysinit.target starts it again until systemd marks it failed with
# start-limit-hit. provision-clock.sh adds RemainAfterExit=yes where that unit
# exists, and writes nothing on Bookworm, whose unit is fake-hwclock.service.
# Shared with update.sh, the way provision-chdk-usb.sh is.
"$SCRIPT_DIR/provision-clock.sh"
echo ""
# Pi 5 hardware RTC (optional, done manually): fit a cell on the RTC header and
# enable trickle charge by adding 'dtparam=rtc_bbat_vchg=3000000' to
# /boot/firmware/config.txt, then 'sudo hwclock -w'.

# ---------------------------------------------------------------------------
# 6c. Host firewall (venue-LAN hardening)
# ---------------------------------------------------------------------------
# Only nginx (port 80), SSH, mDNS, and Tailscale remain reachable from the
# LAN; the native backend on 8000 stays reachable from the Docker bridge only.
bash "$SCRIPT_DIR/setup-firewall.sh"
echo ""

# ---------------------------------------------------------------------------
# 6d. Journald size cap (NEH-101)
# ---------------------------------------------------------------------------
# This is an SD-card appliance: the journal lives on the root partition, and an
# unbounded journal (or a crash-looping unit spamming logs) could fill it and
# brick the device. Cap persistent journald usage at 100M via a drop-in.
echo "→ Capping journald size (SD-card appliance)..."
mkdir -p /etc/systemd/journald.conf.d
tee /etc/systemd/journald.conf.d/captua.conf >/dev/null <<'EOF'
# Digitization Toolkit — SD-card appliance.
# Logs must never fill the root partition, so cap journald's on-disk usage.
[Journal]
SystemMaxUse=100M
EOF
if systemctl restart systemd-journald 2>/dev/null; then
    echo "  journald SystemMaxUse=100M  ✓"
else
    echo "  ⚠ journald restart failed — the 100M cap takes effect on next reboot"
fi
echo ""

# ---------------------------------------------------------------------------
# 6e. Offsite catalogue backup (pinned rclone + per-unit B2 remote)
# ---------------------------------------------------------------------------
# Shared with update.sh, not copied, the way provision-chdk-usb.sh is: one
# copy called from both, so an appliance updating to a release whose backend
# uploads through rclone gets the binary too, not only one freshly
# provisioned. See step 4c in update.sh. Idempotent, touches neither the captua
# service nor the network when a new-enough rclone is already present and no
# new credential is being written, and writes no remote at all unless this
# unit's B2 key material was supplied — see that script.
#
# Called WITHOUT --advisory on purpose. At provisioning, a unit that cannot
# end up with a working rclone must not be handed to an archive as
# provisioned, so a failure here stops setup. update.sh's call takes
# --advisory instead, because aborting an update on a merely-offline field
# unit costs more than leaving offsite backup unprovisioned another week.
"$SCRIPT_DIR/provision-rclone.sh"

# ---------------------------------------------------------------------------
# 6f. Unit name (mDNS): captua.local
# ---------------------------------------------------------------------------
# Every unit is captua. Two units on one network cannot share a name, so the
# rare site with two sets the second one's name here: CAPTUA_HOSTNAME=captua-2 (DTK_HOSTNAME also works).
# Sets the hostname and /etc/hosts, and points HOST_IP and CORS_ORIGINS in
# .env at the name. A card already in service as digitool is renamed the way
# update.sh renames it, with digitool.local kept as an alias. Shared with
# update.sh: scripts/provision-hostname.sh.
UNIT_HOSTNAME="$(captua_env HOSTNAME captua)"
"$SCRIPT_DIR/provision-hostname.sh" --name "$UNIT_HOSTNAME"
echo ""

# ---------------------------------------------------------------------------
# 7. Database initialisation & migrations
# ---------------------------------------------------------------------------
cd "$PROJECT_ROOT"
echo "→ Starting database for migration..."
$COMPOSE up -d db

echo "  Waiting for PostgreSQL to be ready..."
for i in $(seq 1 30); do
    if $COMPOSE exec -T db pg_isready -U "${DATABASE_USER:-user}" -d "${DATABASE_NAME:-digitization_toolkit}" >/dev/null 2>&1; then
        echo "  Database ready."
        break
    fi
    if [ "$i" -eq 30 ]; then
        echo "✗ Database did not become ready after 60s."
        echo "  Check logs: docker compose logs db"
        $COMPOSE down --remove-orphans
        exit 1
    fi
    sleep 2
done

echo "→ Applying database migrations..."
# DATABASE_HOST=localhost is already in .env; alembic reaches the DB
# container via the exposed 5432 port on the host.
cd "$PROJECT_ROOT/backend"
run_as_user "$PIXI_BIN" run db-upgrade
echo ""

echo "→ Stopping database..."
cd "$PROJECT_ROOT"
$COMPOSE down --remove-orphans
echo ""

# ---------------------------------------------------------------------------
# 8. Record the provisioned version for update.sh / rollback-update.sh
# ---------------------------------------------------------------------------
# update.sh keys its offline-safety check and its rollback target off the
# last successfully deployed commit (last-deployed-SHA). Without a record
# from provisioning, a unit's FIRST update — the largest jump it will ever
# make — has no code-rollback target and only a conservative "cannot confirm
# offline-safe" warning (NEH-216). Path kept in sync with update.sh's
# BACKUP_DIR / LAST_DEPLOYED_SHA_FILE.
#
# The frontend record, last-deployed-frontend, holds the id of the image that
# serves the version recorded, so that rollback-update.sh can put that image
# back when it restores the version. Without the record, rollback-update.sh
# says "no record of which image was serving" on the first rollback of a new
# unit. update.sh writes the same record after each
# successful deploy ("sha: <commit>", "image: <id>"; see the "Success:" block
# after step 8, and previous_frontend_image, which reads it), from the
# running container. No container runs here, so the image is read from the
# tag that step 3 built and that the first start runs.
record_provisioned_frontend() {
    local name project img
    name="$($COMPOSE config --images frontend 2>/dev/null | head -n 1)"
    case "$name" in sha256:*) name="" ;; esac
    if [ -z "$name" ]; then
        project="$($COMPOSE config 2>/dev/null | sed -n 's/^name: *//p' | head -n 1)"
        [ -n "$project" ] && name="$project-frontend"
    fi
    [ -n "$name" ] || return 1
    img="$(docker image inspect --format '{{.Id}}' "$name" 2>/dev/null)" || return 1
    [[ "$img" =~ ^sha256:[0-9a-f]{64}$ ]] || return 1
    printf 'sha: %s\nimage: %s\n' "$1" "$img" > "$2"
}
echo "→ Recording the provisioned version..."
# root:root 0700: update.sh writes its pre-update database dumps here, and
# they hold every account's password hash. Nothing that runs as $CAPTUA_USER
# reads this directory (see update.sh, secure_backup_dir). On a re-run of
# this script the blanket chown -R in step 2 has just given the directory and
# every dump in it to $CAPTUA_USER, so ownership is returned to root recursively
# and the directory's mode set explicitly, whatever install -d does with a
# directory that already exists.
install -d -o root -g root -m 0700 /var/lib/captua/backups
chown -R root:root /var/lib/captua/backups
chmod 0700 /var/lib/captua/backups
# git must run as the repo owner: root-run git hits dubious-ownership on a
# user-cloned repo and would silently poison the record.
PROVISIONED_SHA="$(run_as_user git -C "$PROJECT_ROOT" rev-parse HEAD 2>/dev/null || echo "")"
if [ -n "$PROVISIONED_SHA" ]; then
    echo "$PROVISIONED_SHA" > /var/lib/captua/backups/last-deployed-SHA
    echo "  last-deployed-SHA = $PROVISIONED_SHA  ✓"
    if record_provisioned_frontend "$PROVISIONED_SHA" /var/lib/captua/backups/last-deployed-frontend; then
        echo "  last-deployed-frontend = $(sed -n 's/^image: //p' /var/lib/captua/backups/last-deployed-frontend)  ✓"
    else
        rm -f /var/lib/captua/backups/last-deployed-frontend
        echo "  ⚠ Could not read the frontend image built in step 3; no frontend record"
        echo "    kept. A rollback to $PROVISIONED_SHA will leave the frontend image as it is."
    fi
else
    echo "  ⚠ Could not read the repository HEAD — last-deployed-SHA not"
    echo "    recorded; the first update will warn that it cannot confirm a"
    echo "    rollback target."
fi
echo ""

# ---------------------------------------------------------------------------
# Done
# ---------------------------------------------------------------------------
echo "=========================================="
echo " Setup complete!"
echo "=========================================="
echo ""
echo "The Pi is now ready for offline operation."
echo ""
echo "Next steps:"
echo "  sudo ./scripts/install-service.sh   # Enable auto-start on boot"
echo ""
echo "Or start manually:"
echo "  ./scripts/start.sh"
echo ""
echo "To distribute this setup, power off and image the SD card:"
echo "  sudo poweroff"
