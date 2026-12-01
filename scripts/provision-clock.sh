#!/bin/bash
# provision-clock.sh — keep fake-hwclock's clock-restore unit, where the
# system has one, from being started again after it has run. Idempotent:
# safe to re-run.
#
# Raspberry Pi OS Trixie's fake-hwclock (0.14) restores the saved clock with
# fake-hwclock-load.service, a Type=oneshot unit wanted by sysinit.target and
# without RemainAfterExit, so it returns to inactive after each run and every
# later transaction that includes sysinit.target starts it again. On a Pi 5 it
# was started five times within a second of boot and then marked failed with
# start-limit-hit. The drop-in written here,
#
#   /etc/systemd/system/fake-hwclock-load.service.d/captua.conf
#       [Service]
#       RemainAfterExit=yes
#
# keeps the unit active after its one run. Bookworm's fake-hwclock has
# fake-hwclock.service instead, which this script leaves alone: where no
# fake-hwclock-load.service unit exists, nothing is written.
#
# The unit exists when `systemctl cat` shows it, or when its unit file is
# under /usr/lib/systemd/system or /lib/systemd/system. A drop-in already in
# place with the same contents is left as it is, and systemd is not reloaded.
# Prints one line. Exits non-zero only when the drop-in cannot be written.
#
# --prefix DIR relocates every system path it reads or writes (tests).
#
# Called by setup.sh and update.sh; can also be run standalone:
#   sudo ./scripts/provision-clock.sh
#
# Version: 0.4.0

set -e

PREFIX=""
while [ $# -gt 0 ]; do
    case "$1" in
        --prefix)
            if [ $# -lt 2 ] || [ -z "$2" ]; then
                echo "✗ provision-clock.sh: --prefix needs a value."
                exit 1
            fi
            PREFIX="$2"
            shift
            ;;
        *)
            echo "✗ provision-clock.sh: unknown argument '$1'."
            echo "  Usage: provision-clock.sh [--prefix DIR]"
            exit 1
            ;;
    esac
    shift
done

UNIT="fake-hwclock-load.service"
DROPIN_DIR="$PREFIX/etc/systemd/system/$UNIT.d"
DROPIN="$DROPIN_DIR/captua.conf"
CONTENTS=$'[Service]\nRemainAfterExit=yes\n'

if ! systemctl cat "$UNIT" >/dev/null 2>&1 \
    && [ ! -f "$PREFIX/usr/lib/systemd/system/$UNIT" ] \
    && [ ! -f "$PREFIX/lib/systemd/system/$UNIT" ]; then
    echo "  No $UNIT on this system; no clock drop-in needed  ✓"
    exit 0
fi

if [ -f "$DROPIN" ] && [ "$(cat "$DROPIN"; printf x)" = "${CONTENTS}x" ]; then
    echo "  $DROPIN already in place  ✓"
    exit 0
fi

# Written beside its destination and renamed over it, so systemd reads either
# the old file or the new one. systemd reads only files ending in .conf here.
if ! mkdir -p "$DROPIN_DIR" \
    || ! printf '%s' "$CONTENTS" > "$DROPIN.new" \
    || ! chmod 0644 "$DROPIN.new" \
    || ! mv -f "$DROPIN.new" "$DROPIN"; then
    rm -f "$DROPIN.new" 2>/dev/null || true
    echo "✗ provision-clock.sh: $DROPIN could not be written."
    exit 1
fi
systemctl daemon-reload 2>/dev/null || true
echo "  $DROPIN (RemainAfterExit=yes)  ✓"
