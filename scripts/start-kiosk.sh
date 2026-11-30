#!/bin/bash
# Wayland Kiosk Launcher - starts Chromium in fullscreen using Cage
#
# Version: 0.4.0

echo "╔════════════════════════════════════════╗"
echo "║   Starting Wayland Kiosk Mode          ║"
echo "╚════════════════════════════════════════╝"
echo ""
echo "To exit: Press Ctrl+Alt+F2, then run 'pkill cage'"
echo ""

# The Chromium command is chromium-browser on Raspberry Pi OS Bookworm and
# chromium on Trixie (scripts/installkb.sh installs whichever package the
# system has). chromium-browser is used when both are there.
if command -v chromium-browser >/dev/null 2>&1; then
  BROWSER=chromium-browser
elif command -v chromium >/dev/null 2>&1; then
  BROWSER=chromium
else
  echo "✗ The kiosk cannot start: neither chromium-browser nor chromium is installed." >&2
  echo "  Install one with ~/captua/scripts/installkb.sh." >&2
  exit 1
fi

# Through nginx on port 80, like every other browser: the page and its /api
# calls then share one origin. The frontend container on :3000 has no /api.
KIOSK_URL="http://localhost"

# curl -f also waits out the 502 nginx answers while the frontend container
# is still starting.
echo -n "Waiting for the app at $KIOSK_URL..."
until curl -sSf "$KIOSK_URL" >/dev/null 2>&1; do
  echo -n "."
  sleep 0.2
done
echo " ✓ Ready!"

echo ""
echo "Launching Chromium kiosk..."
echo ""

# Chromium's profile lock (SingletonLock, a symlink to <hostname>-<pid>, with
# SingletonCookie and SingletonSocket) names the host it was taken on, and
# Chromium refuses a profile locked by "another computer". The rename in
# scripts/provision-hostname.sh points a running kiosk's lock at the new
# name; this covers a lock it could not reach, or a hostname changed any
# other way. This script starts the session's only Chromium, so a lock here
# is stale, unless a Chromium of this user is still running (one that has
# not finished exiting): its lock is then left alone. The profile is passed
# as --user-data-dir below, so the files removed are those of the profile
# Chromium opens.
PROFILE_DIR="$HOME/.config/chromium"
if pgrep -u "$(id -u)" -x 'chromium|chromium-browse' >/dev/null 2>&1; then
  echo "A Chromium of this user is still running; its profile lock is left in place."
else
  rm -f "$PROFILE_DIR/SingletonLock" "$PROFILE_DIR/SingletonCookie" "$PROFILE_DIR/SingletonSocket"
fi

# Cage automatically makes the app fullscreen
exec cage -- "$BROWSER" \
  --user-data-dir="$PROFILE_DIR" \
  --kiosk \
  --noerrdialogs \
  --disable-infobars \
  --disable-session-crashed-bubble \
  --password-store=basic \
  --overscroll-history-navigation=0 \
  --check-for-update-interval=31536000 \
  --no-first-run \
  --disable-sync \
  --disable-background-networking \
  --disable-default-apps \
  --disable-extensions \
  "$KIOSK_URL"
