#!/bin/bash
# Install Wayland kiosk browser
#
# Version: 0.4.0

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "╔════════════════════════════════════════╗"
echo "║  Raspberry Pi 5 Wayland Kiosk Setup    ║"
echo "╚════════════════════════════════════════╝"
echo ""

# Whether a Chromium command start-kiosk.sh can run is installed.
have_browser() {
    command -v chromium-browser >/dev/null 2>&1 || command -v chromium >/dev/null 2>&1
}

echo "Installing Cage (Wayland compositor) and Chromium..."
sudo apt update
sudo apt install -y cage
# On Raspberry Pi OS Bookworm the Chromium package and command are both
# chromium-browser. On Trixie the package is chromium, its command is
# chromium, and chromium-browser is at most a transitional name. The
# chromium package is installed when chromium-browser has no installation
# candidate, or when no Chromium command is on PATH after installing it.
if ! sudo apt install -y chromium-browser || ! have_browser; then
    echo "No Chromium command after installing chromium-browser; installing chromium..."
    sudo apt install -y chromium || true
fi
if ! have_browser; then
    echo "✗ Neither chromium-browser nor chromium is installed, so the kiosk cannot start." >&2
    echo "  Check that apt can reach the Raspberry Pi OS repositories, and run this script again." >&2
    exit 1
fi

echo ""
echo "✓ Installation complete!"
echo ""
echo "════════════════════════════════════════"
echo "  To start the kiosk:"
echo "════════════════════════════════════════"
echo ""
echo "  ~/captua/scripts/start-kiosk.sh"
echo ""
echo "════════════════════════════════════════"
echo "  For auto-start on boot (optional):"
echo "════════════════════════════════════════"
echo ""
echo "  1. Test manually first to ensure it works"
echo "  2. Then run: sudo ~/captua/scripts/install-kiosk-service.sh"
echo ""

