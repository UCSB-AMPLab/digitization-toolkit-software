#!/bin/bash
# Production startup script for Digitization Toolkit
# Starts database + frontend in Docker, then native backend with camera support
#
# Version: 0.1.0-beta

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

cd "$PROJECT_ROOT"

echo "=========================================="
echo "Starting Digitization Toolkit (Production)"
echo "=========================================="
echo ""

# Uses docker-compose.pi.yml overlay for proper appliance volume paths (/var/lib/captua, /var/log/captua)
echo "→ Starting database and frontend containers..."
# --pull never: skip registry checks (device is offline after initial build)
# --wait: block until services report healthy (db) or running (others) before
# we launch the native backend below, so it doesn't race Postgres startup
# --remove-orphans: clear containers from services dropped between releases;
# a stale one blocks network reconciliation and detaches the db (NEH-214).
# If clearing fails, the unit fails VISIBLY (systemd marks it failed) rather
# than serving with a silently degraded stack.
# The update page must give port 80 back to nginx. update.sh and
# rollback-update.sh, the only scripts that start it, stop it before they
# start captua, so this is a precaution and normally does nothing. A helper
# older than the verb refuses it, which is ignored.
sudo -n /usr/local/bin/captua-system-helper update-page-stop || true
docker compose -f docker-compose.yml -f docker-compose.pi.yml up -d --pull never --wait --remove-orphans

echo ""
echo "→ Starting native backend with pixi..."
PIXI="${HOME}/.pixi/bin/pixi"
if [ ! -x "$PIXI" ]; then
    PIXI="$(command -v pixi 2>/dev/null || echo pixi)"
fi
# Python's faulthandler prints a stack trace to stderr (the journal) when the
# backend dies on a fatal signal (NEH-429). captua.service sets the same variable,
# but start.sh comes with every update while the installed unit file does not,
# so a unit that updates has the trace at once.
export PYTHONFAULTHANDLER=1
cd "$PROJECT_ROOT/backend" && "$PIXI" run start
