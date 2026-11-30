#!/bin/bash
# Install Digitization Toolkit as a systemd service
# This enables auto-start on boot and proper service management
#
# Version: 0.3.0

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
SERVICE_FILE="$SCRIPT_DIR/captua.service"
SYSTEMD_DIR="/etc/systemd/system"

echo "=========================================="
echo "Installing Digitization Toolkit Service"
echo "=========================================="
echo ""

if [ "$EUID" -ne 0 ]; then
    echo "⚠ This script must be run with sudo"
    echo "Usage: sudo ./scripts/install-service.sh"
    exit 1
fi

# Guard: make sure setup.sh has been run first
if [ ! -d "$PROJECT_ROOT/backend/.pixi" ]; then
    echo "✗ Backend pixi environment not found."
    echo "  Run setup.sh first (requires internet):"
    echo "    sudo $PROJECT_ROOT/scripts/setup.sh"
    exit 1
fi

if ! docker image inspect captua-frontend >/dev/null 2>&1; then
    echo "✗ Frontend Docker image not found."
    echo "  Run setup.sh first (requires internet):"
    echo "    sudo $PROJECT_ROOT/scripts/setup.sh"
    exit 1
fi

if [ ! -f "$SERVICE_FILE" ]; then
    echo "✗ Service file not found: $SERVICE_FILE"
    exit 1
fi

echo "→ Copying service file to systemd..."
cp "$SERVICE_FILE" "$SYSTEMD_DIR/captua.service"

echo "→ Installing per-unit secret generation (first boot / cloned cards)..."
cp "$SCRIPT_DIR/captua-secrets.service" "$SYSTEMD_DIR/captua-secrets.service"
chmod +x "$SCRIPT_DIR/generate-secrets.sh"
systemctl daemon-reload
systemctl enable captua-secrets.service >/dev/null
# Run it NOW, not just at next boot: this stamps THIS machine's provenance
# marker (generating real secrets if .env still has placeholders), so an
# image taken at any point after install produces clones that detect the
# serial mismatch and regenerate. Without this, a master imaged before its
# next boot could spread identical secrets that every clone then adopts.
systemctl start captua-secrets.service

echo "→ Installing the unresolved-update start condition..."
# While /etc/captua/unresolved-deployment exists (update.sh writes it with its
# unresolved-deployment record), systemd does not start captua, on a boot or a
# restart. update.sh and rollback-update.sh write the same drop-in; installing
# it here means a unit is covered before its first update.
mkdir -p "$SYSTEMD_DIR/captua.service.d"
install -m 0644 "$SCRIPT_DIR/captua-unresolved.conf" "$SYSTEMD_DIR/captua.service.d/unresolved.conf"
mkdir -p /etc/captua
chown root:root /etc/captua
chmod 0700 /etc/captua
if [ -e /etc/captua/unresolved-deployment ]; then
    echo "  ⚠ /etc/captua/unresolved-deployment exists: an update was left unresolved, and"
    echo "    captua will not start until it is. See /var/lib/captua/backups/unresolved-deployment."
fi

echo "→ Configuring storage mount permissions..."
# install-system-helper.sh also creates /var/lib/captua/mounts (root:root 0755);
# it must NOT be chowned to pi — see the ownership invariant in that script.
"$SCRIPT_DIR/install-system-helper.sh"

echo "→ Configuring Wi-Fi permissions..."
# The backend runs as pi and joins or forgets Wi-Fi networks through nmcli;
# NetworkManager refuses those calls from a process outside a local session
# unless a polkit rule grants them.
"$SCRIPT_DIR/install-network-permissions.sh"

echo "→ Reloading systemd daemon..."
systemctl daemon-reload

echo "→ Enabling service to start on boot..."
systemctl enable captua.service

echo ""
echo "✓ Service installed successfully!"
echo ""
echo "Usage:"
echo "  sudo systemctl start captua     # Start the service"
echo "  sudo systemctl stop captua      # Stop the service"
echo "  sudo systemctl restart captua   # Restart the service"
echo "  sudo systemctl status captua    # Check service status"
echo "  journalctl -u captua -f         # View service logs"
echo ""
echo "The service will automatically start on boot."
echo ""
