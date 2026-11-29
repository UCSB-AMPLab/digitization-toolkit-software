#!/bin/bash
# Install Wayland kiosk browser
#
# Version: 0.1.0-beta

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "╔════════════════════════════════════════╗"
echo "║  Raspberry Pi 5 Wayland Kiosk Setup    ║"
echo "╚════════════════════════════════════════╝"
echo ""

echo "Installing Cage (Wayland compositor) and Chromium..."
sudo apt update
sudo apt install -y cage chromium-browser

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

