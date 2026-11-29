#!/bin/bash
# Uninstall Digitization Toolkit systemd service
#
# Version: 0.1.0-beta

set -e

SYSTEMD_DIR="/etc/systemd/system"
SERVICE_FILE="$SYSTEMD_DIR/captua.service"

echo "=========================================="
echo "Uninstalling Digitization Toolkit Service"
echo "=========================================="
echo ""

if [ "$EUID" -ne 0 ]; then
    echo "⚠ This script must be run with sudo"
    echo "Usage: sudo ./scripts/uninstall-service.sh"
    exit 1
fi

# The update page (captua-system-helper's update-page-start), which may be up
# after a failed update with captua stopped. Stopped first, while the helper and
# the drop-in still exist: through the helper, then directly, in case the
# helper or its verb is missing. Its runtime copy, marker and lock in /run go
# with it. The helper is not removed here, so neither is the installed page
# in /usr/local/share/captua-update-page beside it.
echo "→ Stopping the update page..."
if [ -x /usr/local/bin/captua-system-helper ]; then
    /usr/local/bin/captua-system-helper update-page-stop >/dev/null 2>&1 || true
fi
systemctl stop captua-update-page.service >/dev/null 2>&1 || true
rm -rf /run/captua-update-page
rm -f /run/captua-update-page.wanted /run/captua-update-page.lock

if systemctl is-active --quiet captua.service; then
    echo "→ Stopping service..."
    systemctl stop captua.service
fi

if systemctl is-enabled --quiet captua.service 2>/dev/null; then
    echo "→ Disabling service..."
    systemctl disable captua.service
fi

if [ -f "$SERVICE_FILE" ]; then
    echo "→ Removing service file..."
    rm "$SERVICE_FILE"
fi

# Remove the paired secret-generation oneshot (installed by install-service.sh).
# Stop first: RemainAfterExit=yes keeps the oneshot 'active' after it runs.
if systemctl is-active --quiet captua-secrets.service 2>/dev/null; then
    echo "→ Stopping captua-secrets.service..."
    systemctl stop captua-secrets.service
fi
if systemctl is-enabled --quiet captua-secrets.service 2>/dev/null; then
    echo "→ Disabling captua-secrets.service..."
    systemctl disable captua-secrets.service
fi
if [ -f "/etc/systemd/system/captua-secrets.service" ]; then
    echo "→ Removing captua-secrets.service..."
    rm "/etc/systemd/system/captua-secrets.service"
fi

# The unresolved-update start condition and its flag (install-service.sh,
# update.sh). The record itself, under /var/lib/captua/backups, is left.
if [ -e "$SYSTEMD_DIR/captua.service.d/unresolved.conf" ]; then
    echo "→ Removing the unresolved-update start condition..."
    rm -f "$SYSTEMD_DIR/captua.service.d/unresolved.conf"
    rmdir "$SYSTEMD_DIR/captua.service.d" 2>/dev/null || true
fi
# The update page's stop before every start (install-system-helper.sh).
if [ -e "$SYSTEMD_DIR/captua.service.d/update-page.conf" ]; then
    echo "→ Removing the update page's start hook..."
    rm -f "$SYSTEMD_DIR/captua.service.d/update-page.conf"
    rmdir "$SYSTEMD_DIR/captua.service.d" 2>/dev/null || true
fi
if [ -d /etc/captua ]; then
    if [ -e /etc/captua/unresolved-deployment ]; then
        echo "  ⚠ Removing /etc/captua/unresolved-deployment: an update had been left"
        echo "    unresolved; its record stays in /var/lib/captua/backups/unresolved-deployment."
    fi
    rm -rf /etc/captua
fi

echo "→ Reloading systemd daemon..."
systemctl daemon-reload

echo ""
echo "✓ Service uninstalled successfully!"
echo ""
