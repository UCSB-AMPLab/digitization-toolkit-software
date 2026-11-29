#!/bin/bash
# Update Digitization Toolkit to the latest committed code.
#
# This script guards IRREPLACEABLE archival data. It is designed to be safe to
# run on a live Pi at a remote venue, possibly by non-technical staff:
#
#   • All network / compile work (frontend build, pixi install) happens BEFORE
#     the running service is stopped, so a failure there leaves the old, working
#     stack untouched and still serving.
#   • Before any migration a timestamped pg_dump is taken with the backend
#     stopped, so nothing written before the stop is missing from it, and
#     verified non-empty (a trial dump while still serving checks pg_dump and
#     free space before any downtime, and is deleted once that one verifies);
#     the pre-update commit is recorded so a botched update can be
#     rolled back with scripts/rollback-update.sh.
#   • Before anything changes, it records what is running: the deployed commit,
#     the frontend image (kept under a pre-update-<timestamp> tag) and the
#     backend lock. If anything fails after the code has moved, an EXIT trap
#     restores the previous version: the checkout, the frontend
#     image, the pixi environment, and the database from that stopped-backend
#     dump if a migration had begun. It starts the service only once those are
#     back, and says the unit is online only when the backend answers /health.
#     Once the new version has been started (step 8), nothing is restored
#     automatically: it may have saved data. The script stops it, leaves the
#     unit stopped on the new code and migrated database, and prints the
#     rollback command with its data-loss warning instead.
#   • Before starting, it checks whether the update changed dependency manifests
#     (which need the npm / conda registries) and, if so, warns the operator that
#     internet is required and lets them abort.
#
# For a network-connected Pi (fetch the latest tested code on its branch):
#   sudo ./scripts/update.sh
# The script pulls itself, and sets aside any local
# modifications first (NEH-270); the operator does not run git.
#
# For an offline update from a USB drive, copy the new repo content into place
# first, then run with --no-pull so the script does not try to reach the
# remote.
#
# Usage: sudo ./scripts/update.sh [--yes] [--no-pull [--offline]]
#        sudo ./scripts/update.sh --resolve-forward
#   --yes       Skip the "this update needs internet" confirmation prompt
#               (for scripted / unattended use).
#   --no-pull   Do not fetch; update to whatever is already checked out.
#               For offline updates, for the 0.1.0 install (code fetched by
#               hand first), and for testing a specific commit. The checkout
#               must be clean and must
#               descend from the deployed commit (see 0a); otherwise it is
#               refused before anything changes. It skips git only: apt is
#               still tried for avahi-utils (4d).
#   --offline   With --no-pull, for a unit with no network at all: 4d does
#               not try apt, and a unit without avahi-utils keeps its name.
#   --resolve-forward [--no-start]
#               After an update that failed once its new version had started
#               (see UNRESOLVED_FILE below), accept that version as deployed
#               instead of rolling back: checked only, then recorded, then
#               started. It changes no code and no data. With --no-start it
#               records the version and leaves the unit stopped, so that a
#               fixed commit can then be deployed with an ordinary update.
#
# Test only: CAPTUA_UPDATE_FAIL_AT=<point> (DTK_UPDATE_FAIL_AT too) makes the script fail on purpose at
# one point, so the restore path can be exercised on a bench unit without a
# broken migration or a broken build. The points, in order:
#   fetched   after the fast-forward (pull path only)
#   build     after the frontend image is rebuilt
#   pixi      after the pixi environment is reinstalled
#   stopped   after the service is stopped
#   dumped    after the backup taken with the backend stopped
#   migrate   after the migrations have run
#   started   after the new version is started, before its health check
#   served    after the new version has answered /health
# Never set it on an appliance in service.
#
# Test only: CAPTUA_UPDATE_KILL_AT=term:checkpointed (DTK_UPDATE_KILL_AT
# too) makes a crossed install send itself SIGTERM right after the durable
# write of its checkpointed phase, before the next statement (see
# crossing_set_phase). Never set it on an appliance in service.
#
# Also tunable: CAPTUA_UPDATE_HEALTH_TIMEOUT (seconds to wait for /health after a
# start, default 300) and CAPTUA_UPDATE_HEALTH_POLL (seconds between tries,
# default 5). Both also answer to their DTK_ names.
#
# The hand-over (NEH-337, see hand_over). Once the pull has fast-forwarded
# the checkout, this script hands the rest of the run to the new checkout's
# scripts/update.sh, by exec in the same process, so that a step a release
# adds runs in the update that installs it. It hands over only when the new
# file carries the line below for the marker version this script writes
# (HANDOVER_VERSION); without it (a release from before the hand-over) this
# script carries on to the end, as before. A release that understands more
# than one marker version carries one line for each.
# captua-update-handover: 1
#
# Version: 0.3.2

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# A shell started in the checkout before the rename phase moved it keeps the
# old path as its logical directory; the physical one is where the file is.
[ -e "$SCRIPT_DIR/update.sh" ] || SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
# shellcheck source=captua-env.sh
. "$SCRIPT_DIR/captua-env.sh"
# The old and new name of everything a unit carries (the rename phase, the
# old update lock).
# shellcheck source=captua-names.sh
. "$SCRIPT_DIR/captua-names.sh"

ASSUME_YES=0
DO_PULL=1
OFFLINE=0
RESOLVE_FORWARD=0
RESOLVE_NO_START=0
for arg in "$@"; do
    case "$arg" in
        --yes|-y) ASSUME_YES=1 ;;
        --no-pull) DO_PULL=0 ;;
        --offline) OFFLINE=1 ;;
        --resolve-forward) RESOLVE_FORWARD=1 ;;
        --no-start) RESOLVE_NO_START=1 ;;
        *) echo "Unknown argument: $arg"; echo "Usage: sudo ./scripts/update.sh [--yes] [--no-pull [--offline]] | --resolve-forward"; exit 2 ;;
    esac
done
# The operator's arguments, passed on unchanged at the hand-over.
ORIG_ARGS=("$@")
# A run handed over by the previous version's update.sh carries the marker
# CAPTUA_UPDATE_HANDOVER and its fields in the environment (hand_over). Such
# a run starts after the pull: everything this script does before the pull
# was done by the previous one, and is skipped here.
HANDOVER_VERSION=1
HANDOVER_IN=0
[ -z "${CAPTUA_UPDATE_HANDOVER+x}" ] || HANDOVER_IN=1

if [ "$RESOLVE_NO_START" -eq 1 ] && [ "$RESOLVE_FORWARD" -ne 1 ]; then
    echo "✗ --no-start goes with --resolve-forward only."
    exit 2
fi
# Without --no-pull the update fetches, which an offline unit cannot do.
if [ "$OFFLINE" -eq 1 ] && { [ "$DO_PULL" -eq 1 ] || [ "$RESOLVE_FORWARD" -eq 1 ]; }; then
    echo "✗ --offline goes with --no-pull only."
    exit 2
fi

FAIL_AT="$(captua_env UPDATE_FAIL_AT)"
case "$FAIL_AT" in
    ""|fetched|build|pixi|stopped|dumped|migrate|started|served) ;;
    *) echo "✗ CAPTUA_UPDATE_FAIL_AT='$FAIL_AT' is not a failure point this script knows."
       echo "  Known: fetched build pixi stopped dumped migrate started served (test only)."
       exit 2 ;;
esac
KILL_AT="$(captua_env UPDATE_KILL_AT)"
case "$KILL_AT" in
    ""|term:checkpointed) ;;
    *) echo "✗ CAPTUA_UPDATE_KILL_AT='$KILL_AT' is not a point this script knows."
       echo "  Known: term:checkpointed (test only)."
       exit 2 ;;
esac
# Test only: CAPTUA_RENAME_KILL_AT=<point> makes the rename phase send this
# script SIGKILL, a power cut, at one point: rename:<row> right after the
# row's work and before the record says it is done; role:created and
# role:renamed inside the database row, after the temporary superuser is
# created and after the role is renamed. Never set it on an appliance in
# service. state:first comes after the state row's first rename,
# finish:between between the finish row's two boot guards, and
# environment:removed between the removal of the pixi environment and its
# install, environment:installed between the install and what the backend
# needs beyond the lockfile, and safe:between between the two halves of a
# safe.directory replacement, paths:before between the paths row's record of
# its counts and its transaction. CAPTUA_TEST_DF_AVAIL_KB stands in for the free
# space df reports.
RENAME_KILL_AT="${CAPTUA_RENAME_KILL_AT:-}"
case "$RENAME_KILL_AT" in
    ""|rename:service|rename:docker|rename:state|rename:volatile|rename:settings|rename:database|rename:systemd|rename:files|rename:kiosk|rename:boot|rename:origin|rename:finish|rename:checkout|rename:environment|rename:paths|paths:before|environment:removed|environment:installed|safe:between|role:created|role:renamed|state:first|finish:between) ;;
    *) echo "✗ CAPTUA_RENAME_KILL_AT='$RENAME_KILL_AT' is not a point this script knows (test only)."
       exit 2 ;;
esac
HEALTH_TIMEOUT="$(captua_env UPDATE_HEALTH_TIMEOUT 300)"
HEALTH_POLL="$(captua_env UPDATE_HEALTH_POLL 5)"

# One update or rollback at a time. update.sh and rollback-update.sh (and
# its kept copy under /var/lib/captua) take the same lock, held until they exit,
# so two runs cannot interleave a stop, a backup, a migration and a restore.
# The file is opened without truncating it, so a refused run can read the
# holder's pid; the holder writes its own once it has the lock.
# Two locks are taken, in this order: the old one (its name in
# scripts/captua-names.sh), on descriptor 9, which 0.3.2's scripts take and
# hold across their hand-over, then CAPTUA_LOCK_FILE, on descriptor 8. A
# 0.3.2 script cannot then start beside this one, nor this one beside it.
CAPTUA_OLD_LOCK_FILE="$(captua_name_old /run/captua-update.lock)"
CAPTUA_LOCK_FILE="/run/captua-update.lock"
# held, or none when flock is not installed; passed on at the hand-over.
UPDATE_LOCK=none
# lock_busy <file>: the refusal when another run holds <file>.
lock_busy() {
    local holder
    holder="$(head -n 1 "$1" 2>/dev/null | tr -dc '0-9')"
    echo "✗ Another update or rollback is running (pid ${holder:-unknown}). This one"
    echo "  will not run alongside it; wait for it to finish, then run this again."
    exit 1
}
# take_new_lock: CAPTUA_LOCK_FILE on descriptor 8. A descriptor 8 already
# open on it is this process's (an earlier script of this run, before a
# hand-over) and is locked again, never opened anew: opening the file onto 8
# would close the old descriptor and release the lock.
take_new_lock() {
    # The two names on one file: descriptor 9 holds it already.
    if fd_is 9 "$CAPTUA_LOCK_FILE"; then
        return 0
    fi
    if ! fd_is 8 "$CAPTUA_LOCK_FILE"; then
        if ! exec 8<>"$CAPTUA_LOCK_FILE"; then
            echo "✗ Could not open $CAPTUA_LOCK_FILE."
            exit 1
        fi
    fi
    flock -n 8 || lock_busy "$CAPTUA_LOCK_FILE"
    printf '%s\n' "$$" > "$CAPTUA_LOCK_FILE" 2>/dev/null || true
}
# fd_is <descriptor> <file>: the descriptor is open on that file.
fd_is() {
    python3 -c 'import os, sys
try:
    a = os.fstat(int(sys.argv[1]))
    b = os.stat(sys.argv[2])
except OSError:
    sys.exit(1)
sys.exit(0 if (a.st_dev, a.st_ino) == (b.st_dev, b.st_ino) else 1)' "$1" "$2" 2>/dev/null
}
take_update_lock() {
    if ! command -v flock >/dev/null 2>&1; then
        echo "⚠ flock is not installed: another update or rollback is not ruled out."
        return 0
    fi
    if ! exec 9<>"$CAPTUA_OLD_LOCK_FILE"; then
        echo "✗ Could not open $CAPTUA_OLD_LOCK_FILE."
        exit 1
    fi
    flock -n 9 || lock_busy "$CAPTUA_OLD_LOCK_FILE"
    printf '%s\n' "$$" > "$CAPTUA_OLD_LOCK_FILE" 2>/dev/null || true
    take_new_lock
    UPDATE_LOCK=held
}
# handover_lock_check: in a handed-over run the old lock is still the one the
# previous update.sh took, in this same process. exec keeps the pid, so the
# pid in the lock file stays right, and keeps descriptor 9 open, so the lock
# stays held with no moment between the two scripts when it is free. The
# descriptor is never opened again here: opening the file anew onto 9 would
# close the old descriptor and release the lock. Checked: the marker's pid is
# this process, descriptor 9 is open on the old lock file, and flock on it
# succeeds (it does on the descriptor that holds the lock, and fails while
# another descriptor holds it). Then CAPTUA_LOCK_FILE is taken, or taken
# again on descriptor 8 when the previous script held it there. A run that
# does not pass is refused before anything else and restores nothing:
# another update or rollback may hold a lock.
handover_lock_check() {
    local why=""
    if [ "${CAPTUA_UPDATE_HANDOVER_PID:-}" != "$$" ]; then
        why="the marker names process ${CAPTUA_UPDATE_HANDOVER_PID:-(none)}, and this is $$"
    elif [ "${CAPTUA_UPDATE_HANDOVER_LOCK:-}" = held ]; then
        if ! fd_is 9 "$CAPTUA_OLD_LOCK_FILE"; then
            why="descriptor 9 is not open on $CAPTUA_OLD_LOCK_FILE"
        elif ! flock -n 9; then
            why="the lock on $CAPTUA_OLD_LOCK_FILE is held, and not through descriptor 9"
        fi
    elif [ "${CAPTUA_UPDATE_HANDOVER_LOCK:-}" = none ]; then
        if command -v flock >/dev/null 2>&1; then
            why="the marker says no lock was taken, and flock is installed"
        fi
    else
        why="the marker does not say whether the update lock is held"
    fi
    if [ -n "$why" ]; then
        echo "✗ This run is marked as a hand-over (CAPTUA_UPDATE_HANDOVER), but it is not a"
        echo "  hand-over from update.sh in this process: $why."
        echo "  Nothing has been changed or put back: another update or rollback may"
        echo "  hold the lock. Run update.sh without the marker."
        exit 1
    fi
    [ "$CAPTUA_UPDATE_HANDOVER_LOCK" != held ] || take_new_lock
    UPDATE_LOCK="$CAPTUA_UPDATE_HANDOVER_LOCK"
}
# The rename phase's re-exec (rename_reexec): after the checkout moves, the
# run goes on in the update.sh at the new path, in this same process, with
# the hand-over's marker and fields and CAPTUA_RENAME_REEXEC=<new checkout>,
# CAPTUA_RENAME_REEXEC_PID=<this process>. Refused here, before anything,
# unless the marker names this process and this checkout and goes with a
# hand-over marker; rename_reexec_accept checks the rest once the record is
# read.
RENAME_REEXEC_IN=0
if [ -n "${CAPTUA_RENAME_REEXEC+x}" ]; then
    reexec_why=""
    if [ "${CAPTUA_RENAME_REEXEC_PID:-}" != "$$" ]; then
        reexec_why="the marker names process ${CAPTUA_RENAME_REEXEC_PID:-(none)}, and this is $$"
    elif [ "$CAPTUA_RENAME_REEXEC" != "$PROJECT_ROOT" ]; then
        reexec_why="the marker names the checkout $CAPTUA_RENAME_REEXEC, and this one is $PROJECT_ROOT"
    elif [ "$HANDOVER_IN" -ne 1 ]; then
        reexec_why="it carries no hand-over marker"
    fi
    if [ -n "$reexec_why" ]; then
        echo "✗ This run carries the rename phase's re-exec marker (CAPTUA_RENAME_REEXEC), but"
        echo "  it is not a re-exec of this update: $reexec_why."
        echo "  Nothing has been changed. Run update.sh without the marker."
        exit 1
    fi
    RENAME_REEXEC_IN=1
fi
if [ "$HANDOVER_IN" -eq 1 ]; then
    handover_lock_check
else
    take_update_lock
fi

# Load DB credentials the same way docker compose does: from the project .env.
# The bare ${VAR:-default} fallbacks below only apply if .env is absent, so the
# pg_dump and pg_isready calls talk to the DB with the SAME user the container
# was created with.
if [ -f "$PROJECT_ROOT/.env" ]; then
    set -a
    # shellcheck disable=SC1091
    . "$PROJECT_ROOT/.env"
    set +a
fi
DATABASE_USER="${DATABASE_USER:-user}"
DATABASE_NAME="${DATABASE_NAME:-digitization_toolkit}"

# Resolve real user. The fallback is the CHECKOUT'S OWNER, not whoami: with no
# SUDO_USER -- a systemd unit, NEH-186's admin-triggered path -- whoami is root,
# and then PIXI_BIN below would be /root/.pixi/bin/pixi, which does not exist on
# a unit where pixi was installed for the appliance user: the deploy would stop
# at `pixi install` with "env: '/root/.pixi/bin/pixi': No such file or
# directory". The pixi and migration calls run as CAPTUA_USER; git runs as the
# checkout's owner (REPO_USER below).
if [ -n "$SUDO_USER" ]; then
    CAPTUA_USER="$SUDO_USER"
else
    CAPTUA_USER="$(stat -c %U "$PROJECT_ROOT" 2>/dev/null || whoami)"
fi
CAPTUA_USER_HOME=$(eval echo "~$CAPTUA_USER")
PIXI_BIN="$CAPTUA_USER_HOME/.pixi/bin/pixi"

run_as_user() {
    sudo -u "$CAPTUA_USER" env HOME="$CAPTUA_USER_HOME" PATH="$CAPTUA_USER_HOME/.pixi/bin:$PATH" "$@"
}

# Who git must run as: the repository's actual owner, asked of the filesystem
# rather than inferred. In a service context with no SUDO_USER, git run as
# root hits the dubious-ownership failure (NEH-271), because root's global
# config carries no safe.directory. CAPTUA_USER can still be root when `stat`
# fails and the fallback is whoami, so git does not use it. The owner's HOME
# also matters: an insteadOf rewrite for the remote's URL (NEH-217) lives in
# that user's global config, not root's.
REPO_USER="$(stat -c %U "$PROJECT_ROOT" 2>/dev/null || true)"
[ -n "$REPO_USER" ] || REPO_USER="$CAPTUA_USER"
REPO_USER_HOME=$(eval echo "~$REPO_USER")
run_as_repo_owner() {
    sudo -u "$REPO_USER" env HOME="$REPO_USER_HOME" "$@"
}

COMPOSE="docker compose -f $PROJECT_ROOT/docker-compose.yml -f $PROJECT_ROOT/docker-compose.pi.yml"

# Backup location (also used by rollback-update.sh — keep these in sync).
BACKUP_DIR="/var/lib/captua/backups"
SHA_FILE="$BACKUP_DIR/pre-update-SHA"
REF_FILE="$BACKUP_DIR/pre-update-ref"
# Written when an update fails after the new version was started: the code is
# the new version's and the database is migrated for it, while
# last-deployed-SHA still names the previous version. Until it is resolved
# (rollback-update.sh removes it after a successful rollback), this script
# refuses to run: a retry would take the previous version as its restore
# target and restore or start it over a database migrated for the new one.
# rollback-update.sh reads the same path; keep the two in sync.
UNRESOLVED_FILE="$BACKUP_DIR/unresolved-deployment"
# While a record exists the unit must not start, on a reboot or a restart, so
# the record is mirrored by a flag that a systemd drop-in turns into a start
# condition for captua.service. Kept outside /var/lib/captua, in a root-only
# directory. rollback-update.sh and --resolve-forward remove it on success;
# keep these paths in sync with rollback-update.sh.
UNRESOLVED_FLAG_DIR="/etc/captua"
UNRESOLVED_FLAG="$UNRESOLVED_FLAG_DIR/unresolved-deployment"
UNRESOLVED_DROPIN="/etc/systemd/system/captua.service.d/unresolved.conf"
SYSTEM_HELPER="/usr/local/bin/captua-system-helper"
UPDATE_PAGE_MARKER="/run/captua-update-page.wanted"
# Frontend image that was serving when LAST_DEPLOYED_SHA_FILE's commit was
# successfully deployed ("sha:" and "image:" lines; written only on success).
LAST_DEPLOYED_FRONTEND_FILE="$BACKUP_DIR/last-deployed-frontend"
LAST_DEPLOYED_SHA_FILE="$BACKUP_DIR/last-deployed-SHA"
KEEP_DUMPS=5
# State kept outside the checkout. rollback-update.sh keeps its copy of itself
# here; update.sh puts one there before a restore moves scripts/ (below).
STATE_DIR="/var/lib/captua"
ROLLBACK_SCRIPT_COPY="$STATE_DIR/rollback-update.sh"

# The dumps hold every account's password hash (users.hashed_password), so
# the directory and the dumps in it are root's alone. Under root's default
# umask a dump would be 0644 in a 0755 directory, readable by any local
# user. Nothing that runs as
# another user reads this directory: update.sh and rollback-update.sh both run
# as root, setup.sh writes last-deployed-SHA as root, and the backend writes
# its own catalogue dumps to /var/lib/captua/tmp (backend
# app/core/catalogue_backup.py, _dump_dir), not here. So the state files
# beside the dumps (pre-update-SHA, pre-update-ref, pre-update-state-*,
# last-deployed-*) keep their 0644 and are private through the directory.
#
# secure_backup_dir: create the directory, or find it, and make it root:root
# 0700. A symlink or a non-directory at the path is refused: chown and chmod
# follow a symlink and would act on whatever it names.
secure_backup_dir() {
    if [ -L "$BACKUP_DIR" ]; then
        echo "✗ $BACKUP_DIR is a symbolic link. The pre-update backups hold"
        echo "  password hashes and must be in a directory of their own. Move the"
        echo "  link aside and run this again."
        return 1
    fi
    if [ -e "$BACKUP_DIR" ] && [ ! -d "$BACKUP_DIR" ]; then
        echo "✗ $BACKUP_DIR exists and is not a directory. Move it aside and run"
        echo "  this again."
        return 1
    fi
    local was_open=0
    if [ -d "$BACKUP_DIR" ] && [ -z "$(find "$BACKUP_DIR" -maxdepth 0 -perm 0700 2>/dev/null)" ]; then
        was_open=1
    fi
    if ! { mkdir -p "$BACKUP_DIR" && chown root:root "$BACKUP_DIR" && chmod 0700 "$BACKUP_DIR"; }; then
        echo "✗ Could not make $BACKUP_DIR private (root:root, mode 0700)."
        echo "  Aborting before a new backup is written into it."
        return 1
    fi
    if [ "$was_open" -eq 1 ]; then
        echo "  Backup directory $BACKUP_DIR set to owner root, mode 0700:"
        echo "  it was readable by other local users."
    fi
}

# tighten_existing_dumps: set every dump already in the directory to 0600.
# Dumps written before the directory was made private can be 0644. Symlinks
# are skipped (find does not follow them), so nothing outside the directory
# is changed.
tighten_existing_dumps() {
    local open count=0 f
    open="$(find "$BACKUP_DIR" -maxdepth 1 -type f -name 'pre-update-*.sql.gz' ! -perm 0600 2>/dev/null)"
    [ -n "$open" ] || return 0
    while IFS= read -r f; do
        if chmod 0600 "$f"; then
            count=$((count + 1))
        else
            echo "  ⚠ Could not set $f to mode 0600."
        fi
    done <<< "$open"
    if [ "$count" -gt 0 ]; then
        echo "  Tightened $count earlier pre-update backups to mode 0600: they hold"
        echo "  every account's password hash and were readable by other local users."
    fi
}

# write_dump <file> <command...>: run the command and write its output,
# gzipped, to <file>, created 0600 from the start. The umask is set in a
# subshell for this pipeline only, so the file is never readable by others,
# not even while it is being written; chmod after the write would leave that
# window. pipefail so a failing command fails the call although gzip exits 0.
write_dump() {
    local file="$1"
    shift
    ( umask 077; set -o pipefail; "$@" | gzip > "$file" )
}

# Durable state, for the files this script writes where the brief of each
# use says so: the dumps (take_dump), the stale partial dumps
# (prune_partial_dumps) and the crossed install's records (below). Each one
# leaves, after a power cut, either the old file or the new one, on disk,
# before the step it guards begins:
#   state_write <mode> <path> <content>
#               a fresh temporary file, <path>.tmp, created exclusively
#               with <mode>, written, fsynced, renamed over <path>; then
#               the directory, and the directory above it, fsynced.
#   state_remove <path>
#               <path> unlinked (absent is fine), then the directories
#               fsynced.
#   state_sync <path>
#               a file written some other way fsynced, with its directories.
#   state_publish <from> <to>
#               <from> fsynced and renamed to <to> in the same directory,
#               then the directories fsynced: how a verified dump becomes
#               selectable (take_dump).
# Non-zero on any failure; every caller stops there.
# The same code is in rollback-update.sh, which runs from a copy of itself
# and sources nothing from the checkout.
# (Test only: with CAPTUA_TEST_DURABLE_LOG or DTK_TEST_DURABLE_LOG set, each
# call appends "durable <write|remove|sync|publish> <path>" to that file once
# its fsyncs are done, so the suites can check the order against the steps;
# CAPTUA_TEST_FSYNC_FAIL, in the code, fails one at its directory fsync.)
STATE_PY='
import os, sys
op, mode, path = sys.argv[1], int(sys.argv[2], 8), sys.argv[3]
d = os.path.dirname(path) or "."
def fsync_dir(p):
    fd = os.open(p, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)
if op == "write":
    data = sys.argv[4].encode()
    # <path>.tmp: one update or rollback runs at a time (the lock), so a
    # file left there is a stale one, removed; anything else there (a
    # directory) fails the write.
    tmp = path + ".tmp"
    if os.path.lexists(tmp) and not os.path.isdir(tmp):
        os.unlink(tmp)
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, mode)
    try:
        os.fchmod(fd, mode)
        while data:
            data = data[os.write(fd, data):]
        os.fsync(fd)
    except BaseException:
        os.close(fd)
        os.unlink(tmp)
        raise
    os.close(fd)
    os.rename(tmp, path)
elif op == "remove":
    try:
        os.unlink(path)
    except FileNotFoundError:
        pass
elif op == "sync":
    fd = os.open(path, os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)
elif op == "publish":
    # <path> renamed to argv[4], in the same directory; logged as the name
    # it now has.
    fd = os.open(path, os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)
    os.rename(path, sys.argv[4])
    path = sys.argv[4]
else:
    sys.exit("unknown operation " + op)
# Test only: CAPTUA_TEST_FSYNC_FAIL=<text> (DTK_ too) fails a write or a
# sync, after its rename, at the directory fsync, when the file holds
# <text>; with CAPTUA_TEST_FSYNC_FAIL_MARK=<file>, only once, while <file>
# does not exist (it is then created).
fail_text = os.environ.get("CAPTUA_TEST_FSYNC_FAIL") or os.environ.get("DTK_TEST_FSYNC_FAIL")
if fail_text and op in ("write", "sync"):
    try:
        with open(path, errors="replace") as f:
            held = f.read()
    except OSError:
        held = ""
    mark = os.environ.get("CAPTUA_TEST_FSYNC_FAIL_MARK") or os.environ.get("DTK_TEST_FSYNC_FAIL_MARK")
    if fail_text in held and not (mark and os.path.exists(mark)):
        if mark:
            open(mark, "w").close()
        sys.exit("test: the directory fsync failed")
fsync_dir(d)
fsync_dir(os.path.dirname(os.path.abspath(d)))
log = os.environ.get("CAPTUA_TEST_DURABLE_LOG") or os.environ.get("DTK_TEST_DURABLE_LOG")
if log:
    with open(log, "a") as f:
        f.write("durable %s %s\n" % (op, path))
'
state_write() {
    python3 -c "$STATE_PY" write "$1" "$2" "$3"
}
state_remove() {
    python3 -c "$STATE_PY" remove 0 "$1"
}
state_sync() {
    python3 -c "$STATE_PY" sync 0 "$1"
}
state_publish() {
    python3 -c "$STATE_PY" publish 0 "$1" "$2"
}

# ---------------------------------------------------------------------------
# The rename phase. A unit that still carries the dtk names (0.3.2 and
# earlier) moves to the captua names once, on its first update to this
# release, before anything else in that update reads or writes state. The
# names are in scripts/captua-names.sh. The checkout itself moves too, and
# the run goes on from its new path.
#
# The record. One file, RENAME_RECORD, beside the directories the phase
# renames and never inside one of them, so that it is at the same path
# before, during and after the phase, whichever row a run stopped at. It is
# root's, 0600, written durably (state_write: a temporary file, fsync,
# rename, then the directory and the one above it fsynced). Its lines:
#   captua-rename 1
#   from <commit>        the version that ran before the phase
#   role <name>          the database's bootstrap role before the phase
#   origin <url>         the checkout's origin before the phase
#   enabled <units>      the old units that were enabled, comma-separated
#   active <units>       the old units that were active
#   file <path>          one line per old file or unit present before the phase
#   row <row> <state>    one line per row, in order: pending, started or done
#   install <step>       after the phase: installing, migrating, starting, done
#   dump <path>          at migrating: the dump taken with the backend stopped
#   envkb <KB>           the pixi environment's size before it was removed
#   envpth yes|no        whether it held system-packages.pth
#   envgphoto2 source|wheel|none
#                        its python-gphoto2: built from source (its WHEEL's
#                        Tag is a plain linux_ tag), the lock's wheel, or none
#   safedir root=0|1,owner=0|1
#                        which git configurations trusted the old checkout
#   paths <table>.<column>=<count>|skipped,...
#                        the stored paths the paths row rewrites, counted
#                        before its transaction (skipped: no such table)
#   memo removed         the paths row removed the backend's missing-records
#                        memo, which named manifests under the old directory
# The first write happens before the phase changes anything; every row is
# marked started before its work and done after it, so a power cut or a
# failure resumes at the first row not done, and a rollback reads which rows
# were done and what each found. A row that is not marked started, and finds
# both its old and its new names (or neither, where one is required),
# refuses, naming the row, and nothing further is changed; a row marked
# started finishes what it began.
#
# The rows, in this order:
#   service   dtk is stopped and disabled, with dtk-secrets, so that nothing
#             starts on a reboot while the phase runs; captua is enabled
#             only by finish.
#   docker    the containers of the dtk compose project are removed (their
#             bind mounts name /var/lib/dtk: one restarted by Docker after
#             the state row would create an empty /var/lib/dtk and an empty
#             database in it), and the frontend image is tagged
#             captua-frontend; the dtk-frontend tags stay.
#   checkout  the checkout renamed to /home/pi/captua, in one rename on one
#             filesystem, with git's safe.directory entries; the run then
#             goes on from the new path (rename_reexec). After docker, so that
#             no container keeps the old path in its labels; before every row
#             that installs or records a path in the checkout (database's
#             `up -d db`, systemd's units, kiosk's login block).
#   environment
#             the pixi environment, which names the checkout's path inside,
#             removed and installed again from the lockfile. Before anything
#             can start the backend: the units stay disabled until finish.
#   state     /var/lib/dtk, /var/log/dtk and /etc/dtk renamed, each in one
#             rename on its own filesystem. Everything after reads them by
#             their new names.
#   volatile  the update page's files in /run removed (they last one boot);
#             the old update lock stays: descriptor 9 holds it.
#   settings  the DTK_ keys in .env and offsite.env rewritten to CAPTUA_,
#             and the old data and log paths in their values.
#   database  the bootstrap role renamed by ALTER ROLE through a temporary
#             superuser, with the database under the captua project on its
#             bind mount, then DATABASE_USER in .env.
#   paths     the stored paths: in one transaction, as the new role, the
#             prefix /var/lib/dtk/ replaced by /var/lib/captua/ in
#             record_images.file_path and .thumbnail_path and
#             colour_card_shots.file_path and .preview_path (a table the
#             unit's schema lacks is skipped), then storage-override.json's
#             projects_root. After database: the role is renamed and the
#             database runs under the captua project on its new bind mount.
#   systemd   the units and dtk.service.d installed under their captua
#             names from this checkout, the old ones disabled and removed.
#   files     the installed files: the helper, its sudoers file and the
#             update page from install-system-helper.sh, the others copied
#             under their new names with the names in them rewritten; the old
#             ones removed. After systemd, which creates captua.service.d.
#   kiosk     the kiosk's login block and triggerhappy's drop-in rewritten.
#   boot      the boot toggle renamed.
#   origin    the checkout's origin set to RENAME_ORIGIN.
#   finish    captua enabled where dtk was, the start flag set (the rename
#             record owns it until the install reaches starting).
# The environment row needs the network: while it or the checkout row is not
# done, the phase refuses before any change when the run is --offline or
# cannot reach the remote, and when the disk lacks the room for the install.
#
# After the phase the update runs as any update, on the new names, with
# one difference: the version before it cannot run under them, so a failure
# never puts its code back (see renamed_on_exit). The record's install line
# carries the install's step, as the crossing record's does.
# ---------------------------------------------------------------------------
RENAME_RECORD="/var/lib/captua-rename"
# The checkout's path as the unit templates in scripts/ spell it.
RENAME_TEMPLATE_CHECKOUT="/home/pi/captua"
RENAME_ROWS="service docker checkout environment state volatile settings database paths systemd files kiosk boot origin finish"
RENAME_ORIGIN="https://github.com/UCSB-AMPLab/captua.git"
RENAME_TMP_ROLE="captua_rename_tmp"
RENAME_PROFILE="$CAPTUA_USER_HOME/.bash_profile"
RENAME_THD_DROPIN="/etc/systemd/system/triggerhappy.service.d/run-as-root.conf"
# Set from the record (rename_load): whether the phase must run, whether the
# install after it is under way, and whether this run changed anything.
RENAME_NEEDED=0
RENAMED=0
RENAME_CHANGED=0
RENAME_BEGUN=0
# This run reached the remote: a handed-over run (the previous script pulled,
# or this run's own first process did), or 0b's fetch.
RENAME_FETCHED=0
[ "$HANDOVER_IN" -ne 1 ] || RENAME_FETCHED=1
RENAME_REFUSED=0
# The unit that serves: captua, or the old unit before the phase.
SERVING_UNIT=captua
RENAME_AT=""
RENAME_FROM=""
RENAME_ROLE=""
RENAME_ORIGIN_OLD=""
RENAME_ENABLED=""
RENAME_ACTIVE=""
RENAME_FILES=""
RENAME_INSTALL=""
RENAME_DUMP=""
# What the pixi environment held before the environment row removes it, and
# which git configurations trusted the checkout's old path, recorded before
# the rows change them (see the record's lines above).
RENAME_ENV_KB=""
RENAME_ENV_PTH=""
RENAME_ENV_GPHOTO2=""
RENAME_SAFEDIR=""
RENAME_PATHS=""
RENAME_MEMO=""

# names_of <kind>: "<old>|<new>" for each name of that kind; absolute paths
# only with --abs.
names_of() {
    local entry rest
    for entry in "${CAPTUA_NAMES[@]}"; do
        [ "${entry%%|*}" = "$1" ] || continue
        rest="${entry#*|}"
        if [ "${2:-}" = --abs ]; then
            case "$rest" in /*) ;; *) continue ;; esac
        fi
        printf '%s\n' "$rest"
    done
}
# rename_path_map: the path names.
rename_path_map() {
    names_of path
}
# rename_new_path <path>: <path> with an old directory prefix (a path name)
# replaced by its new one; unchanged when it has none.
rename_new_path() {
    local pair o n
    while IFS= read -r pair; do
        o="${pair%%|*}"; n="${pair#*|}"
        case "$1" in
            "$o") printf '%s' "$n"; return 0 ;;
            "$o"/*) printf '%s' "$n${1#"$o"}"; return 0 ;;
        esac
    done < <(rename_path_map)
    printf '%s' "$1"
}
rename_absent() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
# rename_old_path <path>: <path> with a new directory prefix replaced by its
# old one; unchanged when it has none.
rename_old_path() {
    local pair o n
    while IFS= read -r pair; do
        o="${pair%%|*}"; n="${pair#*|}"
        case "$1" in
            "$n") printf '%s' "$o"; return 0 ;;
            "$n"/*) printf '%s' "$o${1#"$n"}"; return 0 ;;
        esac
    done < <(rename_path_map)
    printf '%s' "$1"
}
rename_present() { [ -e "$1" ] || [ -L "$1" ]; }

# The map RENAME_PY applies to a file's text: every path, unit and installed
# file name, longest first. The checkout's path is replaced only as a whole
# path ("old|new|whole"): /home/pi/dtk.pre-merge, the crossing's previous
# checkout, keeps its name.
rename_text_map() {
    local pair checkout
    checkout="$(captua_name_old /home/pi/captua)"
    { names_of path; names_of unit; names_of installed-file; } | while IFS= read -r pair; do
        if [ "${pair%%|*}" = "$checkout" ]; then
            printf '%s|whole\n' "$pair"
        else
            printf '%s\n' "$pair"
        fi
    done
}
# RENAME_PY: the phase's file work, each durable.
#   rename <old> <new>        os.rename on one filesystem, then both
#                             directories fsynced; refused across two.
#   samefs <old> <new>        0 when <old> and <new>'s directory share one.
#   copymap <old> <new>       <new> written with <old>'s text through the
#                             map on stdin ("old|new" lines), <old>'s mode
#                             and owner; a directory copied file by file.
#   install <src> <new> <mode> <checkout> <template>
#                             <new> written from <src>, with the checkout's
#                             path in the templates (<template>) replaced by
#                             <checkout>, root's.
#   sub <file> <from> <to>    <from> replaced by <to> in <file>, in place,
#                             through a temporary file: its mode and owner kept.
#   env check|apply <file>... the DTK_ settings (see rename_settings).
#   envset <file> <key> <value>  <key>'s value set.
RENAME_PY='
import os, re, shutil, stat, sys
def fsync_dir(p):
    fd = os.open(p, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)
def write(path, data, mode, uid, gid):
    tmp = path + ".rename-tmp"
    if os.path.lexists(tmp):
        os.unlink(tmp)
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, mode)
    try:
        os.fchmod(fd, mode)
        try:
            os.fchown(fd, uid, gid)
        except PermissionError:
            pass
        while data:
            data = data[os.write(fd, data):]
        os.fsync(fd)
    finally:
        os.close(fd)
    os.rename(tmp, path)
    fsync_dir(os.path.dirname(path) or ".")
def mapped(text, pairs):
    for old, new, whole in pairs:
        if whole:
            text = re.sub(re.escape(old) + r"(?![A-Za-z0-9_.-])", lambda m: new, text)
        else:
            text = text.replace(old, new)
    return text
def read_pairs():
    pairs = []
    for line in sys.stdin.read().splitlines():
        old, sep, rest = line.partition("|")
        new, _, flag = rest.partition("|")
        if sep and old:
            pairs.append((old, new, flag == "whole"))
    pairs.sort(key=lambda p: -len(p[0]))
    return pairs
op = sys.argv[1]
if op == "samefs":
    # Test only: CAPTUA_TEST_OTHER_FS=<path> reads <path> as on another filesystem.
    if os.environ.get("CAPTUA_TEST_OTHER_FS") and os.environ["CAPTUA_TEST_OTHER_FS"] == sys.argv[2]:
        sys.exit(1)
    a = os.lstat(sys.argv[2]).st_dev
    b = os.stat(os.path.dirname(sys.argv[3])).st_dev
    sys.exit(0 if a == b else 1)
elif op == "rename":
    old, new = sys.argv[2], sys.argv[3]
    if os.lstat(old).st_dev != os.stat(os.path.dirname(new)).st_dev:
        sys.exit("%s and %s are on different filesystems" % (old, os.path.dirname(new)))
    os.rename(old, new)
    fsync_dir(os.path.dirname(new))
    if os.path.dirname(old) != os.path.dirname(new):
        fsync_dir(os.path.dirname(old))
elif op == "copymap":
    old, new = sys.argv[2], sys.argv[3]
    pairs = read_pairs()
    def one(src, dst):
        st = os.lstat(src)
        if stat.S_ISLNK(st.st_mode):
            target = mapped(os.readlink(src), pairs)
            if os.path.lexists(dst):
                os.unlink(dst)
            os.symlink(target, dst)
            return
        with open(src, "rb") as f:
            data = f.read()
        try:
            data = mapped(data.decode("utf-8"), pairs).encode("utf-8")
        except UnicodeDecodeError:
            pass
        write(dst, data, stat.S_IMODE(st.st_mode), st.st_uid, st.st_gid)
    if os.path.isdir(old) and not os.path.islink(old):
        st = os.stat(old)
        os.makedirs(new, exist_ok=True)
        os.chmod(new, stat.S_IMODE(st.st_mode))
        for name in sorted(os.listdir(old)):
            one(os.path.join(old, name), os.path.join(new, mapped(name, pairs)))
        fsync_dir(new)
    else:
        one(old, new)
elif op == "install":
    src, new, mode, checkout, template = sys.argv[2], sys.argv[3], int(sys.argv[4], 8), sys.argv[5], sys.argv[6]
    with open(src, encoding="utf-8") as f:
        text = f.read().replace(template, checkout)
    os.makedirs(os.path.dirname(new), exist_ok=True)
    write(new, text.encode("utf-8"), mode, 0, 0)
elif op == "sub":
    path, frm, to = sys.argv[2], sys.argv[3], sys.argv[4]
    st = os.stat(path)
    with open(path, encoding="utf-8") as f:
        text = f.read()
    if frm in text:
        write(path, text.replace(frm, to).encode("utf-8"), stat.S_IMODE(st.st_mode), st.st_uid, st.st_gid)
elif op == "datadir":
    # Every line that is not a comment and holds the text DATA_DIR must be
    # one of the accepted forms, character for character; any other is
    # printed as "<file>, line <n>". A file that cannot be read exits 2.
    forms = set()
    for d in (sys.argv[2], sys.argv[3]):
        for v in (d, d + "/"):
            for q in ("", chr(39), chr(34)):
                for key in ("CAPTUA_DATA_DIR", "DTK_DATA_DIR"):
                    for ex in ("", "export "):
                        forms.add(ex + key + "=" + q + v + q)
    for path in sys.argv[4:]:
        # Skipped only when it is verifiably absent (no such file, or a
        # parent that is not a directory); any other error from lstat is a
        # failure. Test only: CAPTUA_TEST_LSTAT_EIO=<path> makes lstat of
        # <path> raise EIO.
        try:
            if os.environ.get("CAPTUA_TEST_LSTAT_EIO") == path:
                raise OSError(5, "Input/output error", path)
            os.lstat(path)
        except (FileNotFoundError, NotADirectoryError):
            continue
        except OSError as e:
            sys.stderr.write("%s could not be read (%s)\n" % (path, e.strerror or e.__class__.__name__))
            sys.exit(2)
        try:
            with open(path, encoding="utf-8") as f:
                text = f.read()
        except (OSError, UnicodeError) as e:
            sys.stderr.write("%s could not be read (%s)\n" % (path, e.__class__.__name__))
            sys.exit(2)
        for n, line in enumerate(text.split("\n"), 1):
            if line.lstrip().startswith("#") or "DATA_DIR" not in line:
                continue
            if line not in forms:
                print("%s, line %d" % (path, n))
elif op == "jsonprefix":
    # The <key> of <file>, a path, with the directory prefix <old> replaced by <new>
    # (exactly <old>, or <old>/...); written as the backend writes it, mode
    # and owner kept.
    import json
    path, key, old, new = sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]
    st = os.stat(path)
    with open(path, encoding="utf-8") as f:
        data = json.load(f)
    v = data.get(key)
    if isinstance(v, str) and (v == old or v.startswith(old + "/")):
        data[key] = new + v[len(old):]
        write(path, json.dumps(data, indent=2).encode("utf-8"), stat.S_IMODE(st.st_mode), st.st_uid, st.st_gid)
elif op in ("env", "envset"):
    LINE = re.compile(r"^(\s*(?:export\s+)?)([A-Za-z_][A-Za-z0-9_]*)=(.*)$")
    if op == "envset":
        path, key, value = sys.argv[2], sys.argv[3], sys.argv[4]
        st = os.stat(path)
        out, seen = [], False
        for line in open(path, encoding="utf-8").read().split("\n"):
            m = LINE.match(line)
            if m and m.group(2) == key:
                line = "%s%s=%s" % (m.group(1), key, value)
                seen = True
            out.append(line)
        if not seen:
            if out and out[-1] == "":
                out[-1:] = ["%s=%s" % (key, value), ""]
            else:
                out.append("%s=%s" % (key, value))
        write(path, "\n".join(out).encode("utf-8"), stat.S_IMODE(st.st_mode), st.st_uid, st.st_gid)
        sys.exit(0)
    mode, files = sys.argv[2], sys.argv[3:]
    prefixes = read_pairs()
    def value_of(v):
        for old, new, _ in prefixes:
            v = re.sub(re.escape(old) + r"(?=$|[/\"\x27\s:])", new, v)
        return v
    # The value a shell gives the line: the text inside one pair of matching
    # quotes, or a bare word. Anything else is not read here (None).
    BARE = re.compile(r"[^\s\x27\"#$\\`;&|<>()]*\Z")
    def effective(v):
        if len(v) >= 2 and v[0] == v[-1] and v[0] in "\x27\"" and v[0] not in v[1:-1] \
                and (v[0] == "\x27" or not re.search(r"[$`\\]", v[1:-1])):
            return v[1:-1]
        if BARE.match(v):
            return v
        return None
    conflicts, todo, plans = [], False, []
    for path in files:
        if not os.path.exists(path):
            continue
        lines = open(path, encoding="utf-8").read().split("\n")
        keys = {}
        for line in lines:
            m = LINE.match(line)
            if m:
                keys.setdefault(m.group(2), effective(value_of(m.group(3))))
        out = []
        for line in lines:
            m = LINE.match(line)
            if not m:
                out.append(line)
                continue
            lead, key, value = m.groups()
            new_value = value_of(value)
            if key.startswith("DTK_"):
                todo = True
                new_key = "CAPTUA_" + key[4:]
                if new_key in keys:
                    mine = effective(new_value)
                    if mine is None or keys[new_key] is None or keys[new_key] != mine:
                        conflicts.append("%s (in %s: %s and %s differ)" % (new_key, path, key, new_key))
                    continue
                out.append("%s%s=%s" % (lead, new_key, new_value))
                continue
            if new_value != value:
                todo = True
            out.append("%s%s=%s" % (lead, key, new_value))
        plans.append((path, "\n".join(out)))
    if conflicts:
        print("; ".join(conflicts))
        sys.exit(3)
    if mode == "check":
        print("todo" if todo else "done")
        sys.exit(0)
    for path, text in plans:
        st = os.stat(path)
        write(path, text.encode("utf-8"), stat.S_IMODE(st.st_mode), st.st_uid, st.st_gid)
else:
    sys.exit("unknown operation " + op)
'
rename_py() { python3 -c "$RENAME_PY" "$@"; }

# rename_record_ok: the record is a regular file of this user, mode 0600.
rename_record_ok() {
    python3 -c "$CROSS_PY_CHECK"'
file_ok(sys.argv[1])' "$RENAME_RECORD" 2>/dev/null
}
rename_row_state() {
    local v="RENAME_ROW_$1"
    printf '%s' "${!v:-pending}"
}
# rename_load: the record read into the RENAME_ variables. Without a record,
# the phase is needed when the unit has any of its old state, data or units.
rename_load() {
    local key rest row
    RENAME_NEEDED=0; RENAMED=0
    for row in $RENAME_ROWS; do printf -v "RENAME_ROW_$row" '%s' pending; done
    if rename_absent "$RENAME_RECORD"; then
        if rename_present "$(captua_name_old /var/lib/captua)" \
                || rename_present "$(captua_name_old /etc/systemd/system/captua.service)"; then
            RENAME_NEEDED=1
            # Nothing renamed yet: the version serving runs as the old unit.
            SERVING_UNIT="$(captua_name_old captua.service)"
            SERVING_UNIT="${SERVING_UNIT%.service}"
        fi
        return 0
    fi
    if ! rename_record_ok || [ "$(head -n 1 "$RENAME_RECORD" 2>/dev/null)" != "captua-rename 1" ]; then
        echo "✗ $RENAME_RECORD, the record of the move to the captua names, is not one"
        echo "  this script reads (a regular file of this user, mode 0600, whose first"
        echo "  line is 'captua-rename 1'). Nothing has been changed. See:"
        echo "      sudo cat $RENAME_RECORD"
        exit 1
    fi
    RENAME_FILES=""
    while IFS=' ' read -r key rest; do
        case "$key" in
            from) RENAME_FROM="$rest" ;;
            role) RENAME_ROLE="$rest" ;;
            origin) RENAME_ORIGIN_OLD="$rest" ;;
            enabled) RENAME_ENABLED="$rest" ;;
            active) RENAME_ACTIVE="$rest" ;;
            file) RENAME_FILES="$RENAME_FILES$rest"$'\n' ;;
            row)
                case " $RENAME_ROWS " in *" ${rest%% *} "*) ;; *) continue ;; esac
                printf -v "RENAME_ROW_${rest%% *}" '%s' "${rest#* }" ;;
            install) RENAME_INSTALL="$rest" ;;
            dump) RENAME_DUMP="$rest" ;;
            envkb) RENAME_ENV_KB="$rest" ;;
            envpth) RENAME_ENV_PTH="$rest" ;;
            envgphoto2) RENAME_ENV_GPHOTO2="$rest" ;;
            safedir) RENAME_SAFEDIR="$rest" ;;
            paths) RENAME_PATHS="$rest" ;;
            memo) RENAME_MEMO="$rest" ;;
        esac
    done < <(tail -n +2 "$RENAME_RECORD")
    for row in $RENAME_ROWS; do
        if [ "$(rename_row_state "$row")" != done ]; then
            RENAME_NEEDED=1
        fi
    done
    # Every row done, and no install line yet: the phase ends by writing it.
    [ -n "$RENAME_INSTALL" ] || RENAME_NEEDED=1
    # A record past its service row: a failure from here is the rename
    # recovery's, before this run writes anything. A record no further than
    # its service row leaves the previous version the one to run.
    if rename_past_service; then
        SERVING_UNIT=captua
        if [ "$RENAME_NEEDED" -eq 1 ] || [ "$RENAME_INSTALL" != done ]; then
            RENAME_BEGUN=1
        fi
    else
        SERVING_UNIT="$(captua_name_old captua.service)"
        SERVING_UNIT="${SERVING_UNIT%.service}"
    fi
    if [ "$RENAME_NEEDED" -ne 1 ] && [ "$RENAME_INSTALL" != done ]; then
        RENAMED=1
    fi
}
rename_render() {
    local row f
    echo "captua-rename 1"
    echo "from ${RENAME_FROM:--}"
    echo "role ${RENAME_ROLE:--}"
    echo "origin ${RENAME_ORIGIN_OLD:--}"
    echo "enabled ${RENAME_ENABLED:--}"
    echo "active ${RENAME_ACTIVE:--}"
    printf '%s' "$RENAME_FILES" | while IFS= read -r f; do
        [ -z "$f" ] || echo "file $f"
    done
    for row in $RENAME_ROWS; do
        echo "row $row $(rename_row_state "$row")"
    done
    [ -z "$RENAME_INSTALL" ] || echo "install $RENAME_INSTALL"
    [ -z "$RENAME_DUMP" ] || echo "dump $RENAME_DUMP"
    [ -z "$RENAME_ENV_KB" ] || echo "envkb $RENAME_ENV_KB"
    [ -z "$RENAME_ENV_PTH" ] || echo "envpth $RENAME_ENV_PTH"
    [ -z "$RENAME_ENV_GPHOTO2" ] || echo "envgphoto2 $RENAME_ENV_GPHOTO2"
    [ -z "$RENAME_SAFEDIR" ] || echo "safedir $RENAME_SAFEDIR"
    [ -z "$RENAME_PATHS" ] || echo "paths $RENAME_PATHS"
    [ -z "$RENAME_MEMO" ] || echo "memo $RENAME_MEMO"
}
# rename_write: the record as the variables say, durably. Non-zero on
# failure; every caller stops there.
rename_write() {
    if ! state_write 600 "$RENAME_RECORD" "$(rename_render)"$'\n'; then
        echo "✗ Could not write $RENAME_RECORD, the record of the move to the captua names."
        return 1
    fi
    if rename_past_service; then RENAME_CHANGED=1; fi
}
# rename_past_service: a row after the service row has begun. Until then
# (the service row stops and disables the old units, and starting them again
# undoes it) a failure goes the way an update that changed nothing goes; from
# the docker row on, the version before cannot run again without the rows
# reversed, and a failure is the rename recovery's (renamed_on_exit).
rename_past_service() {
    local row
    for row in $RENAME_ROWS; do
        [ "$row" != service ] || continue
        [ "$(rename_row_state "$row")" = pending ] || return 0
    done
    [ -n "$RENAME_INSTALL" ]
}
rename_set_row() {
    local was
    was="$(rename_row_state "$1")"
    printf -v "RENAME_ROW_$1" '%s' "$2"
    if ! rename_write; then
        # Not on record: the run's recovery is decided by what it had written.
        printf -v "RENAME_ROW_$1" '%s' "$was"
        return 1
    fi
}
# rename_set_install <step> [dump]: the install's step after the phase.
rename_set_install() {
    RENAME_INSTALL="$1"
    [ -z "${2:-}" ] || RENAME_DUMP="$2"
    rename_write
}
rename_kill_point() {
    if [ "$RENAME_KILL_AT" = "$1" ]; then
        kill -KILL $$
    fi
}
# rename_refuse <line>...: print the lines and end the run, changing nothing.
rename_refuse() {
    local line
    for line in "$@"; do echo "$line"; done
    if rename_present "$RENAME_RECORD"; then
        echo "  Nothing has been changed by this run; the record ($RENAME_RECORD) is kept."
    else
        echo "  Nothing has been changed."
    fi
    RENAME_REFUSED=1
    exit 1
}

# rename_unclean <line>...: a refusal of the checks before the next row.
# Without a record nothing has changed (rename_refuse); with one, the phase
# has begun, and the run ends through the rename recovery, the unit left as
# the earlier run left it.
rename_unclean() {
    local line
    if rename_absent "$RENAME_RECORD"; then
        rename_refuse "$@"
    fi
    for line in "$@"; do echo "$line"; done
    exit 1
}

# ── Detection: each prints done, todo, or "mixed: <why>". ──────────────────
# rename_pair_state <old> <new> <required> <started>: one name.
rename_pair_state() {
    if rename_present "$1" && rename_present "$2"; then
        if [ "$4" = started ]; then echo todo; else echo "mixed: both $1 and $2 exist"; fi
    elif rename_present "$1"; then
        echo todo
    elif rename_present "$2"; then
        echo done
    elif [ "$3" = required ]; then
        echo "mixed: neither $1 nor $2 exists"
    else
        echo done
    fi
}
# rename_pairs_state <started> <required-old>...: the state of every pair on
# stdin ("old|new"), the worst one.
rename_pairs_state() {
    local started="$1" pair st req out=done
    shift
    while IFS= read -r pair; do
        [ -n "$pair" ] || continue
        req=optional
        case " $* " in *" ${pair%%|*} "*) req=required ;; esac
        st="$(rename_pair_state "${pair%%|*}" "${pair#*|}" "$req" "$started")"
        case "$st" in
            mixed:*) echo "$st"; return 0 ;;
            todo) out=todo ;;
        esac
    done
    echo "$out"
}
rename_state_pairs() {
    names_of path | while IFS= read -r pair; do
        case "${pair%%|*}" in
            "$(captua_name_old /var/lib/captua)"|"$(captua_name_old /var/log/captua)"|"$(captua_name_old /etc/captua)") printf '%s\n' "$pair" ;;
        esac
    done
}
rename_boot_pair() {
    printf '%s|%s\n' "$(captua_name_old /boot/firmware/captua-no-kiosk)" /boot/firmware/captua-no-kiosk
}
rename_volatile_paths() {
    local o
    for o in /run/captua-update-page /run/captua-update-page.lock /run/captua-update-page.wanted; do
        captua_name_old "$o"; echo
    done
}
rename_unit_pairs() { names_of unit --abs; }
rename_unit_names() { names_of unit | grep -v '^/'; }
# The installed files, one line per new name: the helper's files first.
rename_file_pairs() {
    names_of installed-file --abs | sort -t '|' -k2,2 -u
}
rename_helper_new() {
    case "$1" in
        /usr/local/bin/captua-system-helper|/etc/sudoers.d/captua-system-helper|/usr/local/share/captua-update-page) return 0 ;;
    esac
    return 1
}
rename_docker() {
    # "old-project new-project old-image new-image"
    local p i
    p="$(names_of docker | sed -n 's/^name: \([^|]*\)|name: \(.*\)$/\1 \2/p' | head -n 1)"
    i="$(names_of docker | grep -v '^name: ' | head -n 1)"
    printf '%s %s %s\n' "$p" "${i%%|*}" "${i#*|}"
}
rename_detect() {
    local row="$1" started st old_p new_p old_i new_i oc nc oi ni f o n rc pat
    started="$(rename_row_state "$row")"
    case "$row" in
        service|finish|database|environment|paths) echo todo ;;
        checkout)
            read -r o n < <(rename_checkout_pair)
            if [ -L "$o" ]; then
                echo "mixed: $o is a symbolic link"
            elif rename_present "$o" && rename_present "$n"; then
                echo "mixed: both $o and $n exist"
            elif [ "$PROJECT_ROOT" = "$n" ] && rename_absent "$o"; then
                echo done
            elif [ "$PROJECT_ROOT" = "$o" ] && rename_absent "$n"; then
                echo todo
            else
                echo "mixed: this update runs from $PROJECT_ROOT, which is neither $o nor $n"
            fi ;;
        docker)
            read -r old_p new_p old_i new_i < <(rename_docker)
            if ! oc="$(docker ps -aq --filter "label=com.docker.compose.project=$old_p" 2>/dev/null)" \
                    || ! nc="$(docker ps -aq --filter "label=com.docker.compose.project=$new_p" 2>/dev/null)"; then
                echo "mixed: Docker does not answer (docker ps failed), so its containers cannot be counted"
                return 0
            fi
            oi="$(docker image inspect --format '{{.Id}}' "$old_i:latest" 2>/dev/null || true)"
            ni="$(docker image inspect --format '{{.Id}}' "$new_i:latest" 2>/dev/null || true)"
            if [ -n "$oc" ] && [ -n "$nc" ]; then
                echo "mixed: containers of both the $old_p and the $new_p compose projects exist"
            elif [ -n "$oi" ] && [ -n "$ni" ] && [ "$oi" != "$ni" ] && [ "$started" != started ]; then
                echo "mixed: $old_i:latest and $new_i:latest are different images"
            elif [ -n "$oc" ] || { [ -n "$oi" ] && [ -z "$ni" ]; }; then
                echo todo
            else
                echo done
            fi ;;
        state) rename_state_pairs | rename_pairs_state "$started" "$(captua_name_old /var/lib/captua)" ;;
        volatile)
            st=done
            while IFS= read -r f; do
                if rename_present "$f"; then st=todo; fi
            done < <(rename_volatile_paths)
            echo "$st" ;;
        settings)
            rc=0; st="$(rename_path_map | rename_py env check "$PROJECT_ROOT/.env" \
                    "$(captua_name_old /var/lib/captua)/offsite.env" /var/lib/captua/offsite.env 2>&1)" || rc=$?
            if [ "$rc" -eq 3 ]; then
                echo "mixed: a setting is under both its DTK_ and its CAPTUA_ name, with different values: $st"
            elif [ "$rc" -ne 0 ]; then
                echo "mixed: the settings files could not be read ($(printf '%s' "$st" | tail -n 1))"
            else
                echo "$st"
            fi ;;
        systemd) rename_unit_pairs | rename_pairs_state "$started" ;;
        files) rename_file_pairs | rename_pairs_state "$started" ;;
        kiosk)
            st=done
            for f in "$RENAME_PROFILE|$(captua_name_old /boot/firmware/captua-no-kiosk)" \
                    "$RENAME_PROFILE|$(captua_name_old /home/pi/captua)/" \
                    "$RENAME_THD_DROPIN|$(captua_name_old /usr/local/sbin/captua-thd-sync)"; do
                rename_present "${f%%|*}" || continue
                rc=0; grep -qF -- "${f#*|}" "${f%%|*}" 2>/dev/null || rc=$?
                case "$rc" in
                    0) st=todo ;;
                    1) ;;
                    *) echo "mixed: ${f%%|*} could not be read"; return 0 ;;
                esac
            done
            echo "$st" ;;
        boot) rename_boot_pair | rename_pairs_state "$started" ;;
        origin) echo todo ;;
    esac
}

# ── Before the phase: what refuses it, with nothing changed. ───────────────
rename_preflight() {
    local old_etc old_lib f row st pair flagged rc changed o n
    old_etc="$(captua_name_old /etc/captua)"
    old_lib="$(captua_name_old /var/lib/captua)"
    # The checkout is the commit this run installs, as committed: no index
    # entry hides a change (assume-unchanged, skip-worktree), and the tracked
    # files and the index equal HEAD, by the --no-pull check's definitions
    # (flagged_index_entries, tracked_files_modified). Every way into the
    # phase passes here, before its next row.
    rc=0; flagged="$(flagged_index_entries)" || rc=$?
    if [ "$rc" -ne 0 ] || [ -n "$flagged" ]; then
        rename_unclean "✗ The move to the captua names does not start: tracked files are marked" \
            "  assume-unchanged or skip-worktree (or the index could not be read), so git" \
            "  does not report changes to them. The files (a lowercase tag is" \
            "  assume-unchanged, S is skip-worktree):" \
            "$(printf '%s\n' "$flagged" | sed 's/^/      /')" \
            "  Clear the flag on each file, look at what git then reports, and run this" \
            "  again:" \
            "      sudo -u $REPO_USER git -C $PROJECT_ROOT update-index --no-assume-unchanged --no-skip-worktree <file>"
    fi
    rc=0; tracked_files_modified || rc=$?
    if [ "$rc" -ne 0 ]; then
        changed="$( { run_as_repo_owner git -C "$PROJECT_ROOT" diff HEAD --name-only; run_as_repo_owner git -C "$PROJECT_ROOT" diff --cached HEAD --name-only; } 2>/dev/null | sort -u)"
        rename_unclean "✗ The move to the captua names does not start: the checkout has modified" \
            "  tracked files (changed or staged), or this could not be read:" \
            "$(printf '%s\n' "${changed:-(could not be listed)}" | sed 's/^/      /')" \
            "  See: sudo -u $REPO_USER git -C $PROJECT_ROOT status --short"
    fi
    # The backups directory, under whichever name it has now: what step 1's
    # secure_backup_dir refuses, refused here instead.
    f="$BACKUP_DIR"
    if rename_absent "$f" && rename_present "$(rename_old_path "$f")"; then f="$(rename_old_path "$f")"; fi
    if [ -L "$f" ]; then
        rename_unclean "✗ $f is a symbolic link. The pre-update backups hold password hashes" \
            "  and must be in a directory of their own. Move the link aside and run this again."
    elif [ -e "$f" ] && [ ! -d "$f" ]; then
        rename_unclean "✗ $f exists and is not a directory. Move it aside and run this again."
    fi
    for f in "$old_etc/crossing" /etc/captua/crossing; do
        if rename_present "$f"; then
            rename_refuse "✗ $f, a crossing record, exists: this unit has not finished crossing" \
                "  to the merged layout. This unit takes 0.3.1 first, then this update."
        fi
    done
    for f in "$old_etc/rollback-across-merge" /etc/captua/rollback-across-merge; do
        if rename_present "$f" && [ "$(sed -n 's/^step //p' "$f" 2>/dev/null | head -n 1)" != done ]; then
            rename_refuse "✗ $f, a rollback across the merge that has not finished, exists." \
                "  This unit takes 0.3.1 first, then this update."
        fi
    done
    for f in "$old_lib/backups/unresolved-deployment" "$old_etc/unresolved-deployment"; do
        if rename_present "$f"; then
            rename_refuse "✗ $f exists: an earlier update was left unresolved, so this update" \
                "  will not run. It recorded:" \
                "$(sed 's/^/      /' "$old_lib/backups/unresolved-deployment" 2>/dev/null || echo '      (no record)')" \
                "  Resolve it with the rollback that record names, then run this again."
        fi
    done
    # The phase moves the standard data directory only. A DATA_DIR set to
    # another, under either key, in .env or in offsite.env (which the backend
    # reads too, and above .env), refuses; the message names the file and
    # the key.
    rc=0; f="$(rename_data_dir_refusals 2>&1)" || rc=$?
    if [ "$rc" -ne 0 ]; then
        rename_refuse "✗ The data directory's setting cannot be checked: ${f:-the check failed}." \
            "  The move to the captua names does not go on without it."
    fi
    if [ -n "$f" ]; then
        rename_refuse "✗ A line that names DATA_DIR is not one the move to the captua names accepts:" \
            "$(printf '%s\n' "$f" | sed 's/^/      /')" \
            "  It moves only the standard data directory. The accepted lines are, exactly:" \
            "      [export ]CAPTUA_DATA_DIR=$(captua_name_old /var/lib/captua)  (or DTK_DATA_DIR, or /var/lib/captua," \
            "      with or without one trailing slash, and in one pair of quotes or none)" \
            "  Change or remove the line, then run this again."
    fi
    # A journal of an operation the backend has not finished holds absolute
    # paths under the data directory's old name. Refused here, while the
    # backend may still run, and again once it is stopped (rename_phase,
    # after the service row): the stop can interrupt an operation.
    if f="$(rename_journal_found)"; then
        RENAME_JOURNAL="$f"
        rename_refuse "$(rename_journal_lines "$f")"
    fi
    # The role the database row renames, as this run read DATABASE_USER from
    # .env: the old role or the new one, a plain role name.
    if [ "$(rename_row_state database)" != done ]; then
        pair="$(names_of db-role | head -n 1)"
        if ! printf '%s\n' "$DATABASE_USER" | grep -Eqx '[A-Za-z_][A-Za-z0-9_]*' \
                || { [ "$DATABASE_USER" != "${pair%%|*}" ] && [ "$DATABASE_USER" != "${pair#*|}" ]; }; then
            rename_refuse "✗ DATABASE_USER in $PROJECT_ROOT/.env is '$DATABASE_USER'; the move to the" \
                "  captua names renames the role ${pair%%|*} to ${pair#*|} and knows no other." \
                "  Find out which role this unit's database uses before going on."
        fi
    fi
    # Stored paths under the checkout's old path are not rewritten; none is
    # expected, and any refuses. Counted here when the database answers (the
    # old stack running), otherwise by the paths row before its transaction.
    # So are values that would not fit their column once rewritten (the new
    # prefix is three characters longer). Deferred to the paths row only
    # when no container of the old database runs; a listing or a query that
    # fails refuses.
    if [ "$(rename_row_state paths)" != done ]; then
        rc=0; changed="$(rename_checkout_paths_count before 2>&1)" || rc=$?
        [ "$rc" -ne 3 ] || changed=""
        case "$rc" in
            0) ;;
            3) changed=0 ;;
            4) rename_refuse "✗ Could not list the containers (docker ps failed), so the stored paths" \
                   "  cannot be counted before the move to the captua names." ;;
            *) rename_refuse "✗ Could not count the stored paths in the database before the move to the" \
                   "  captua names: ${changed:-the query failed}." ;;
        esac
        if [ -n "$changed" ] && [ "$changed" != 0 ]; then
            rename_refuse "✗ $changed stored image path(s) in the database begin with the checkout's path," \
                "  $(captua_name_old /home/pi/captua)/, which the move to the captua names does not rewrite." \
                "  Find out where those files are before going on."
        fi
        rc=0; changed="$(rename_paths_overflow before 2>&1)" || rc=$?
        case "$rc" in
            0|3) ;;
            4) rename_refuse "✗ Could not list the containers (docker ps failed), so the stored paths" \
                   "  cannot be checked before the move to the captua names." ;;
            *) rename_refuse "✗ Could not count the stored paths in the database before the move to the" \
                   "  captua names: ${changed:-the query failed}." ;;
        esac
        if [ "$rc" -eq 0 ] && [ -n "$changed" ]; then
            rename_refuse "✗ Stored image paths would pass their column's length once their prefix" \
                "  becomes /var/lib/captua/, which is three characters longer:" \
                "$(printf '%s\n' "$changed" | sed 's/^/      /')" \
                "  Shorten those paths (rename the project or volume) before going on."
        fi
    fi
    # Every row's state, before anything changes.
    for row in $RENAME_ROWS; do
        [ "$(rename_row_state "$row")" != done ] || continue
        st="$(rename_detect "$row")"
        case "$st" in
            mixed:*)
                if [ "$row" = settings ]; then
                    rename_refuse "✗ The move to the captua names cannot go on at its $row row: ${st#mixed: }." \
                        "  Decide which value this unit should keep, delete one of the two lines by hand," \
                        "  then run the update again."
                fi
                rename_refuse "✗ The move to the captua names cannot go on at its $row row: ${st#mixed: }." \
                    "  Find out which of the two holds this unit's data and remove the other," \
                    "  then run this again." ;;
        esac
    done
    if [ "$(rename_row_state checkout)" != done ]; then
        read -r o n < <(rename_checkout_pair)
        if rename_present "$o" && ! rename_py samefs "$o" "$n"; then
            rename_refuse "✗ $o is not on the filesystem of $(dirname "$n"), so it cannot be" \
                "  renamed to $n in one step."
        fi
    fi
    # The pixi environment is installed again at the new path (the move
    # leaves it naming the old one), which needs the internet and room.
    if [ "$(rename_row_state checkout)" != done ] || [ "$(rename_row_state environment)" != done ]; then
        if [ "$OFFLINE" -eq 1 ]; then
            rename_refuse "✗ This update moves the checkout to $(rename_checkout_pair | cut -d' ' -f2) and installs" \
                "  the backend's environment there again, which needs the internet, and this" \
                "  run is --offline. Run it again on a network."
        fi
        if [ "$RENAME_FETCHED" -ne 1 ]; then
            if ! run_as_repo_owner git -C "$PROJECT_ROOT" fetch origin >/dev/null 2>&1; then
                rename_refuse "✗ Could not reach the remote to fetch. This update moves the checkout and" \
                    "  installs the backend's environment again, which needs the internet." \
                    "  Run it again on a network."
            fi
            RENAME_FETCHED=1
        fi
        rename_disk_check
    fi
    if [ "$(rename_row_state state)" != done ]; then
        while IFS= read -r pair; do
            rename_present "${pair%%|*}" || continue
            if [ -L "${pair%%|*}" ]; then
                rename_refuse "✗ ${pair%%|*} is a symbolic link; the move to the captua names renames" \
                    "  a directory, not a link."
            fi
            if ! rename_py samefs "${pair%%|*}" "${pair#*|}"; then
                rename_refuse "✗ ${pair%%|*} is not on the filesystem of $(dirname "${pair#*|}"), so it" \
                    "  cannot be renamed to ${pair#*|} in one step."
            fi
        done < <(rename_state_pairs)
    fi
}

# ── The rows' work. Each is idempotent: it finishes what a run cut off
# began. ────────────────────────────────────────────────────────────────────
# rename_unit_enabled <unit>: enabled, disabled, or unknown when the query
# itself fails (systemctl is-enabled printing no state).
rename_unit_enabled() {
    local out rc=0
    out="$(systemctl is-enabled "$1" 2>/dev/null)" || rc=$?
    if [ "$rc" -eq 0 ]; then echo enabled; return 0; fi
    case "$out" in
        disabled|masked|masked-runtime|not-found|static|indirect|generated|transient|linked|linked-runtime|bad|alias) echo disabled ;;
        *) echo unknown ;;
    esac
}
# rename_unit_state <unit>: stopped (the unit inactive or failed, with no
# main PID, and no backend process), running, or unknown when a check itself
# fails. The wait and the exit report both use it.
rename_unit_state() {
    local u="$1" state pid rc
    state="$(systemctl show "$u" -p ActiveState --value 2>/dev/null)" || { echo unknown; return 0; }
    pid="$(systemctl show "$u" -p MainPID --value 2>/dev/null)" || { echo unknown; return 0; }
    case "$state" in inactive|failed|"") ;; *) echo running; return 0 ;; esac
    { [ -z "$pid" ] || [ "$pid" = 0 ]; } || { echo running; return 0; }
    rc=0; pgrep -f '[u]vicorn app[.]main:app' >/dev/null 2>&1 || rc=$?
    case "$rc" in
        0) echo backend ;;
        1) echo stopped ;;
        *) echo unknown ;;
    esac
}
rename_old_unit_wait() {
    local i
    for i in $(seq 1 30); do
        [ "$(rename_unit_state "$1")" != stopped ] || return 0
        sleep 2
    done
    return 1
}
rename_do_service() {
    local main secrets page u
    main="$(captua_name_old captua.service)"
    secrets="$(captua_name_old captua-secrets.service)"
    page="$(captua_name_old captua-update-page.service)"
    systemctl stop "$page" 2>/dev/null || true
    systemctl stop "$main" 2>/dev/null || true
    systemctl stop captua.service 2>/dev/null || true
    for u in "$main" "$secrets"; do
        case "$(rename_unit_enabled "$u")" in
            disabled) continue ;;
            unknown) echo "✗ Could not read whether $u is enabled (systemctl is-enabled failed)."; return 1 ;;
        esac
        if ! systemctl disable "$u" >/dev/null 2>&1 || [ "$(rename_unit_enabled "$u")" != disabled ]; then
            echo "✗ Could not disable $u; the move to the captua names does not go on"
            echo "  while it would start on a reboot."
            return 1
        fi
    done
    if ! rename_old_unit_wait "$main" || ! rename_old_unit_wait captua.service; then
        echo "✗ The backend did not stop ($main is still active, or a uvicorn process"
        echo "  survives); the move to the captua names does not go on beside it."
        return 1
    fi
}
rename_do_docker() {
    local old_p new_p old_i new_i oi ni left
    read -r old_p new_p old_i new_i < <(rename_docker)
    # A Docker that does not answer is not one with no containers: every
    # listing below must succeed for the row to pass.
    if ! docker ps -q >/dev/null 2>&1; then
        echo "✗ Docker does not answer (docker ps failed), so the containers of the"
        echo "  $old_p compose project cannot be removed or counted."
        return 1
    fi
    docker compose -p "$old_p" down --remove-orphans >/dev/null 2>&1 || true
    if ! left="$(docker ps -aq --filter "label=com.docker.compose.project=$old_p" 2>/dev/null)"; then
        echo "✗ Docker does not answer (docker ps failed) after removing the $old_p containers."
        return 1
    fi
    if [ -n "$left" ]; then
        echo "✗ The containers of the $old_p compose project could not all be removed:"
        docker ps -a --filter "label=com.docker.compose.project=$old_p" --format '    {{.Names}}  ({{.Status}})' 2>/dev/null || true
        return 1
    fi
    oi="$(docker image inspect --format '{{.Id}}' "$old_i:latest" 2>/dev/null || true)"
    ni="$(docker image inspect --format '{{.Id}}' "$new_i:latest" 2>/dev/null || true)"
    if [ -n "$oi" ] && [ -z "$ni" ]; then
        docker tag "$oi" "$new_i:latest" || { echo "✗ Could not tag $oi as $new_i:latest."; return 1; }
    fi
}
rename_do_state() {
    local pair o n
    while IFS= read -r pair; do
        o="${pair%%|*}"; n="${pair#*|}"
        rename_present "$o" || continue
        rename_absent "$n" || { echo "✗ Both $o and $n exist."; return 1; }
        rename_py rename "$o" "$n" || { echo "✗ Could not rename $o to $n."; return 1; }
        echo "    $o → $n"
        rename_kill_point state:first
    done < <(rename_state_pairs)
}
rename_do_volatile() {
    local f
    while IFS= read -r f; do
        rename_present "$f" || continue
        rm -rf "$f" || { echo "✗ Could not remove $f."; return 1; }
    done < <(rename_volatile_paths)
}
rename_do_settings() {
    rename_path_map | rename_py env apply "$PROJECT_ROOT/.env" /var/lib/captua/offsite.env
}
rename_psql() {   # rename_psql <user> <sql>
    $COMPOSE exec -T db psql -v ON_ERROR_STOP=1 -U "$1" -d "$DATABASE_NAME" -Atc "$2"
}
rename_oid10() {   # prints "<user it answered as> <bootstrap role>"
    local u r
    for u in "$@"; do
        [ -n "$u" ] && [ "$u" != - ] || continue
        if r="$(rename_psql "$u" 'SELECT rolname FROM pg_authid WHERE oid = 10' 2>/dev/null)" && [ -n "$r" ]; then
            printf '%s %s\n' "$u" "$r"
            return 0
        fi
    done
    return 1
}
rename_do_database() {
    local old new pair i as role env_user tmp_exists
    pair="$(names_of db-role | head -n 1)"
    new="${pair#*|}"
    old="${RENAME_ROLE:-}"
    [ -n "$old" ] && [ "$old" != - ] || old="${pair%%|*}"
    # As this run read it from .env (sourced, above), not as the file spells it.
    env_user="$DATABASE_USER"
    echo "    Starting the database under the new compose project..."
    $COMPOSE up -d db
    for i in $(seq 1 30); do
        $COMPOSE exec -T db pg_isready -d "$DATABASE_NAME" >/dev/null 2>&1 && break
        if [ "$i" -eq 30 ]; then echo "✗ The database did not become ready after 60s."; return 1; fi
        sleep 2
    done
    if ! read -r as role < <(rename_oid10 "$env_user" "$old" "$new" "$RENAME_TMP_ROLE"); then
        echo "✗ Could not connect to the database as $env_user, $old, $new or $RENAME_TMP_ROLE."
        return 1
    fi
    if [ "$role" = "$old" ] && [ "$old" != "$new" ]; then
        if [ "$env_user" != "$old" ]; then
            echo "✗ The database's bootstrap role is $old, and .env names $env_user."
            return 1
        fi
        tmp_exists="$(rename_psql "$as" "SELECT 1 FROM pg_roles WHERE rolname = '$RENAME_TMP_ROLE'")" || return 1
        if [ "$tmp_exists" != 1 ]; then
            rename_psql "$as" "CREATE ROLE $RENAME_TMP_ROLE WITH SUPERUSER LOGIN" >/dev/null || return 1
        fi
        rename_kill_point role:created
        rename_psql "$RENAME_TMP_ROLE" "ALTER ROLE \"$old\" RENAME TO \"$new\"" >/dev/null || return 1
        rename_kill_point role:renamed
        read -r as role < <(rename_oid10 "$new" "$RENAME_TMP_ROLE") || return 1
    fi
    if [ "$role" != "$new" ]; then
        echo "✗ The database's bootstrap role is $role, neither $old nor $new."
        return 1
    fi
    tmp_exists="$(rename_psql "$new" "SELECT 1 FROM pg_roles WHERE rolname = '$RENAME_TMP_ROLE'")" || return 1
    if [ "$tmp_exists" = 1 ]; then
        rename_psql "$new" "DROP ROLE $RENAME_TMP_ROLE" >/dev/null || return 1
    fi
    if [ "$env_user" != "$new" ]; then
        rename_py envset "$PROJECT_ROOT/.env" DATABASE_USER "$new" || return 1
    fi
    DATABASE_USER="$new"
    echo "    role $old → $new"
}
# rename_unit_source <new path>: the file in this checkout a unit is
# installed from; empty for one copied from its old file.
rename_unit_source() {
    case "$1" in
        /etc/systemd/system/captua.service) echo "$SCRIPT_DIR/captua.service" ;;
        /etc/systemd/system/captua-secrets.service) echo "$SCRIPT_DIR/captua-secrets.service" ;;
        /etc/systemd/system/captua-mdns-alias.service) echo "$SCRIPT_DIR/captua-mdns-alias.service" ;;
        /etc/systemd/system/captua.service.d/unresolved.conf) echo "$SCRIPT_DIR/captua-unresolved.conf" ;;
        /etc/systemd/system/captua.service.d/update-page.conf) echo "$SCRIPT_DIR/captua-update-page.conf" ;;
    esac
}
rename_install_one() {   # rename_install_one <old> <new>
    local src f
    if [ -d "$1" ] && [ ! -L "$1" ]; then
        mkdir -p "$2" && chmod 0755 "$2" || return 1
        for f in "$1"/* "$1"/.[!.]*; do
            rename_present "$f" || continue
            rename_install_one "$f" "$2/$(basename "$f")" || return 1
        done
        return 0
    fi
    src="$(rename_unit_source "$2")"
    if [ -n "$src" ]; then
        rename_py install "$src" "$2" 0644 "$PROJECT_ROOT" "$RENAME_TEMPLATE_CHECKOUT"
    else
        rename_text_map | rename_py copymap "$1" "$2"
    fi
}
rename_do_systemd() {
    local pair o n u
    while IFS= read -r pair; do
        o="${pair%%|*}"; n="${pair#*|}"
        rename_present "$o" || continue
        rename_install_one "$o" "$n" || { echo "✗ Could not install $n."; return 1; }
    done < <(rename_unit_pairs)
    # Enabled as the old ones were, but captua itself only by finish.
    while IFS= read -r pair; do
        o="${pair%%|*}"; n="${pair#*|}"
        case ",$RENAME_ENABLED," in *",$o,"*) ;; *) continue ;; esac
        systemctl disable "$o" >/dev/null 2>&1 || true
        [ "$n" = captua.service ] || systemctl enable "$n" >/dev/null 2>&1 \
            || { echo "✗ Could not enable $n."; return 1; }
    done < <(rename_unit_names)
    while IFS= read -r pair; do
        o="${pair%%|*}"
        rename_present "$o" || continue
        rm -rf "$o" || { echo "✗ Could not remove $o."; return 1; }
        echo "    $o → ${pair#*|}"
    done < <(rename_unit_pairs)
    systemctl daemon-reload
}
rename_do_files() {
    local pair o n helper=0
    while IFS= read -r pair; do
        if rename_helper_new "${pair#*|}" && rename_present "${pair%%|*}"; then helper=1; fi
    done < <(names_of installed-file --abs)
    if [ "$helper" -eq 1 ]; then
        "$SCRIPT_DIR/install-system-helper.sh" || { echo "✗ install-system-helper.sh failed."; return 1; }
    fi
    while IFS= read -r pair; do
        o="${pair%%|*}"; n="${pair#*|}"
        rename_present "$o" || continue
        if ! rename_helper_new "$n" && rename_absent "$n"; then
            rename_install_one "$o" "$n" || { echo "✗ Could not install $n."; return 1; }
        fi
        rm -rf "$o" || { echo "✗ Could not remove $o."; return 1; }
        echo "    $o → $n"
    done < <(names_of installed-file --abs)
}
rename_do_kiosk() {
    local o n
    o="$(captua_name_old /boot/firmware/captua-no-kiosk)"
    if [ -f "$RENAME_PROFILE" ]; then
        rename_py sub "$RENAME_PROFILE" "$o" /boot/firmware/captua-no-kiosk || return 1
        # The kiosk's start line: the checkout where it is now.
        rename_py sub "$RENAME_PROFILE" "$(captua_name_old /home/pi/captua)/" /home/pi/captua/ || return 1
    fi
    o="$(captua_name_old /usr/local/sbin/captua-thd-sync)"
    if [ -f "$RENAME_THD_DROPIN" ]; then
        rename_py sub "$RENAME_THD_DROPIN" "$o" /usr/local/sbin/captua-thd-sync || return 1
    fi
}
rename_do_boot() {
    local o
    o="$(captua_name_old /boot/firmware/captua-no-kiosk)"
    rename_present "$o" || return 0
    rename_py rename "$o" /boot/firmware/captua-no-kiosk
}
rename_origin_is_old() {
    printf '%s\n' "$1" | grep -Eqx '(https://github\.com/|git@github\.com:|ssh://git@github\.com/)UCSB-AMPLab/digitization-toolkit-software(\.git)?/?'
}
rename_do_origin() {
    local url
    # As configured: get-url would apply an insteadOf rewrite (NEH-217).
    url="$(run_as_repo_owner git -C "$PROJECT_ROOT" config --get remote.origin.url 2>/dev/null || true)"
    if rename_origin_is_old "$url"; then
        run_as_repo_owner git -C "$PROJECT_ROOT" remote set-url origin "$RENAME_ORIGIN" \
            || { echo "✗ Could not set the checkout's origin to $RENAME_ORIGIN."; return 1; }
        echo "    origin → $RENAME_ORIGIN"
    elif [ "$url" != "$RENAME_ORIGIN" ]; then
        echo "    origin left as it is: $url"
    fi
}
rename_do_finish() {
    local alias
    # The start flag first, durably, with its drop-in: captua is enabled only
    # once it cannot start on a reboot. The flag stays until the install after
    # the phase reaches starting.
    if ! { mkdir -p "$UNRESOLVED_FLAG_DIR" && chmod 0700 "$UNRESOLVED_FLAG_DIR" \
            && state_write 600 "$UNRESOLVED_FLAG" "" && ensure_unresolved_dropin; }; then
        echo "✗ Could not set the start flag $UNRESOLVED_FLAG."
        return 1
    fi
    # The drop-in is written by ensure_unresolved_dropin with plain writes:
    # on disk, with the flag, before anything can start captua.
    sync
    rename_kill_point finish:between
    case ",$RENAME_ENABLED," in
        *",$(captua_name_old captua.service),"*)
            systemctl enable captua.service >/dev/null 2>&1 || { echo "✗ Could not enable captua."; return 1; } ;;
    esac
    alias="$(captua_name_old captua-mdns-alias.service)"
    case ",$RENAME_ACTIVE," in
        *",$alias,"*) systemctl restart captua-mdns-alias.service >/dev/null 2>&1 || true ;;
    esac
}

# rename_checkout_pair: "<old> <new>", the checkout's two paths.
rename_checkout_pair() {
    printf '%s %s\n' "$(captua_name_old /home/pi/captua)" /home/pi/captua
}
# rename_run_dir: the scripts directory of the checkout as it is now, for the
# command a stop message gives.
rename_run_dir() {
    local o n
    read -r o n < <(rename_checkout_pair)
    if rename_absent "$o" && [ -e "$n/scripts/update.sh" ]; then
        printf '%s' "$n/scripts"
    else
        printf '%s' "$SCRIPT_DIR"
    fi
}
# rename_disk_check: the environment's install at its peak holds a new
# environment beside the package cache, which may have to be filled again:
# twice the environment as it is, and the 2 GB a unit keeps free.
rename_disk_check() {
    local env_kb need_kb avail_kb
    # The environment's size as recorded before the row removed it; before
    # that, as it is now; with neither, 1 GB. A partial environment that a
    # cut install left is no measure of the next.
    env_kb="$RENAME_ENV_KB"
    if [ -z "$env_kb" ] && [ "$(rename_row_state environment)" = pending ]; then
        env_kb="$(du -sk "$PROJECT_ROOT/backend/.pixi/envs" 2>/dev/null | cut -f1)"
    fi
    [ -n "$env_kb" ] || env_kb=1048576
    need_kb=$(( env_kb * 2 + 2097152 ))
    avail_kb="${CAPTUA_TEST_DF_AVAIL_KB:-$(df -Pk "$PROJECT_ROOT" 2>/dev/null | awk 'NR == 2 { print $4 }')}"
    if [ -z "$avail_kb" ]; then
        rename_refuse "✗ Could not read the free space on $PROJECT_ROOT's filesystem (df)."
    fi
    if [ "$avail_kb" -lt "$need_kb" ]; then
        rename_refuse "✗ Installing the backend's environment again needs about $((need_kb / 1024)) MB free on" \
            "  $PROJECT_ROOT's filesystem (twice the environment, and the 2 GB reserve);" \
            "  $((avail_kb / 1024)) MB are free. Free some space, then run this again."
    fi
}
# The checkout row: one rename on one filesystem, then git's safe.directory
# entries naming /home/pi/dtk (root's and the checkout owner's global
# configuration). The run then goes on from the new path (rename_reexec).
RENAME_MOVED=0
# rename_safe_has <path> <run-as...>: the global configuration of that user
# trusts <path>.
rename_safe_has() {
    local path="$1" v
    shift
    while IFS= read -r v; do
        [ "$v" != "$path" ] || return 0
    done < <("$@" git config --global --get-all safe.directory 2>/dev/null)
    return 1
}
# rename_safe_directory <held> <old> <new> <run-as...>: in that user's
# global configuration, the new path trusted where the record says the old
# one was (<held> 1), then the old entry removed. Added before removed, and
# the record taken before either, so a cut at any point is finished by the
# next run.
rename_safe_directory() {
    local held="$1" old="$2" new="$3"
    shift 3
    if [ "$held" = 1 ] && ! rename_safe_has "$new" "$@"; then
        "$@" git config --global --add safe.directory "$new" || return 1
    fi
    rename_kill_point safe:between
    if rename_safe_has "$old" "$@"; then
        "$@" git config --global --unset-all safe.directory "^$(printf '%s' "$old" | sed 's/[][\.*^$/]/\\&/g')\$" || return 1
    fi
}
rename_do_checkout() {
    local o n
    read -r o n < <(rename_checkout_pair)
    if rename_present "$o"; then
        rename_absent "$n" || { echo "✗ Both $o and $n exist."; return 1; }
        rename_py rename "$o" "$n" || { echo "✗ Could not rename $o to $n."; return 1; }
        RENAME_MOVED=1
        echo "    $o → $n"
    fi
    local root=0 owner=0
    if [ -z "$RENAME_SAFEDIR" ]; then
        if rename_safe_has "$o"; then root=1; fi
        if rename_safe_has "$o" run_as_repo_owner; then owner=1; fi
        RENAME_SAFEDIR="root=$root,owner=$owner"
        rename_write || return 1
    fi
    case ",$RENAME_SAFEDIR," in *",root=1,"*) root=1 ;; *) root=0 ;; esac
    case ",$RENAME_SAFEDIR," in *",owner=1,"*) owner=1 ;; *) owner=0 ;; esac
    rename_safe_directory "$root" "$o" "$n" || { echo "✗ Could not update git's safe.directory for root."; return 1; }
    rename_safe_directory "$owner" "$o" "$n" run_as_repo_owner || { echo "✗ Could not update git's safe.directory for $REPO_USER."; return 1; }
}
# The environment row: the environment the move left, which names /home/pi/dtk
# in its scripts and libraries (and which `pixi install` reports as
# installed and does not relink), removed and installed again from the
# lockfile, unchanged (--locked). What the old environment held beyond the
# lockfile (the camera link, a python-gphoto2 built from source) is recorded
# first and given back by scripts/provision-backend-env.sh, the steps
# setup.sh runs, before the row is done.
rename_do_environment() {
    local envs="$PROJECT_ROOT/backend/.pixi/envs" wheel tag
    # What the environment holds beyond its lockfile, read before it goes and
    # recorded, so that a run cut after the removal still knows.
    if [ -z "$RENAME_ENV_PTH" ] && rename_present "$envs"; then
        RENAME_ENV_KB="$(du -sk "$envs" 2>/dev/null | cut -f1)"
        RENAME_ENV_PTH=no
        if ls "$envs"/default/lib/python3*/site-packages/system-packages.pth >/dev/null 2>&1; then
            RENAME_ENV_PTH=yes
        fi
        RENAME_ENV_GPHOTO2=none
        wheel="$(ls "$envs"/default/lib/python3*/site-packages/gphoto2-*.dist-info/WHEEL 2>/dev/null | head -n 1)"
        if [ -n "$wheel" ]; then
            tag="$(sed -n 's/^Tag: *//p' "$wheel" | head -n 1)"
            case "$tag" in
                *manylinux*|*musllinux*) RENAME_ENV_GPHOTO2=wheel ;;
                *linux_*) RENAME_ENV_GPHOTO2=source ;;
                *) RENAME_ENV_GPHOTO2=wheel ;;
            esac
        fi
        rename_write || return 1
    fi
    if rename_present "$envs"; then
        rm -rf "$envs" || { echo "✗ Could not remove $envs."; return 1; }
    fi
    rename_kill_point environment:removed
    echo "    installing the backend's environment at $PROJECT_ROOT/backend..."
    ( cd "$PROJECT_ROOT/backend" && run_as_user "$PIXI_BIN" install --locked ) \
        || { echo "✗ pixi install failed at $PROJECT_ROOT/backend."; return 1; }
    rename_kill_point environment:installed
    # What the old environment had beyond the lockfile, given back before the
    # row is done; a step that cannot be redone fails the row.
    if [ "$RENAME_ENV_PTH" = yes ]; then
        run_as_user "$SCRIPT_DIR/provision-backend-env.sh" --camera-link \
            || { echo "✗ Could not link the system camera libraries into the environment."; return 1; }
    fi
    if [ "$RENAME_ENV_GPHOTO2" = source ]; then
        run_as_user "$SCRIPT_DIR/provision-backend-env.sh" --gphoto2-source \
            || { echo "✗ Could not build python-gphoto2 from source in the environment."; return 1; }
    fi
}
# rename_reexec: the run goes on in the update.sh of the moved checkout, by
# exec in this process, as at the hand-over (hand_over): the locks stay on
# descriptors 9 and 8, the trap is the new script's, and the marker carries
# what this run knows. Nothing after this uses /home/pi/dtk.
rename_reexec() {
    local n to
    read -r _ n < <(rename_checkout_pair)
    to="$(run_as_repo_owner git -C "$n" rev-parse HEAD 2>/dev/null || true)"
    export CAPTUA_UPDATE_HANDOVER="$HANDOVER_VERSION" \
        CAPTUA_UPDATE_HANDOVER_PID="$$" \
        CAPTUA_UPDATE_HANDOVER_ROOT="$n" \
        CAPTUA_UPDATE_HANDOVER_FROM="${PRE_HEAD:-$to}" \
        CAPTUA_UPDATE_HANDOVER_TO="$to" \
        CAPTUA_UPDATE_HANDOVER_RESTORE_SHA="$RESTORE_SHA" \
        CAPTUA_UPDATE_HANDOVER_RESTORE_SOURCE="$RESTORE_SHA_SOURCE" \
        CAPTUA_UPDATE_HANDOVER_PREV_STATE="$PREV_RECORD_STATE" \
        CAPTUA_UPDATE_HANDOVER_PREV_SHA="$PREV_DEPLOYED_SHA" \
        CAPTUA_UPDATE_HANDOVER_LOCK="$UPDATE_LOCK" \
        CAPTUA_UPDATE_HANDOVER_FRONTEND_IMAGE="$FRONTEND_IMAGE" \
        CAPTUA_UPDATE_HANDOVER_FRONTEND_SAVED="$SAVED_FRONTEND_IMAGE" \
        CAPTUA_UPDATE_HANDOVER_FRONTEND_TAG="$SAVED_FRONTEND_TAG" \
        CAPTUA_UPDATE_HANDOVER_TREE_TOUCHED="$TREE_TOUCHED" \
        CAPTUA_UPDATE_HANDOVER_MODS_DIR="$MODS_DIR" \
        CAPTUA_RENAME_REEXEC="$n" \
        CAPTUA_RENAME_REEXEC_PID="$$"
    echo "→ The checkout is at $n; this update goes on from there."
    shopt -s execfail
    exec "$BASH" "$n/scripts/update.sh" "${ORIG_ARGS[@]}"
    echo "✗ Could not start $n/scripts/update.sh."
    exit 1
}
# rename_reexec_accept: the rest of the re-exec marker's checks, once the
# record is read: the old checkout is gone and the record says the checkout
# row is done.
rename_reexec_accept() {
    local o n why=""
    [ "$RENAME_REEXEC_IN" -eq 1 ] || return 0
    read -r o n < <(rename_checkout_pair)
    if rename_present "$o"; then
        why="$o still exists"
    elif [ "$(rename_row_state checkout)" != done ]; then
        why="the record does not say the checkout was moved"
    fi
    if [ -n "$why" ]; then
        echo "✗ This run carries the rename phase's re-exec marker, but it is not a re-exec"
        echo "  of this update: $why."
        exit 1
    fi
    unset CAPTUA_RENAME_REEXEC CAPTUA_RENAME_REEXEC_PID
}

# rename_sql_quote <text>: <text> as an SQL string literal.
rename_sql_quote() {
    printf "'%s'" "$(printf '%s' "$1" | sed "s/'/''/g")"
}
# rename_paths_sql update|count <old prefix> <new prefix> <table>...: the
# paths row's SQL, for the tables the unit's schema has (record_images,
# colour_card_shots). A value matches only when it begins with exactly <old
# prefix>, compared as text with left(), never LIKE, whose % and _ are
# wildcards; NULL never matches. update replaces that prefix, one statement
# per column, in one transaction, printing "<table>.<column>=<rows>" for
# each; run twice, the second run changes nothing. count prints the number
# of values that begin with <old prefix>, in every column together. overflow
# prints "<table>.<column>=<rows>" for the values that begin with <old
# prefix> and would pass their column's length limit once rewritten.
rename_paths_sql() {
    local mode="$1" from="$2" to="$3" old new t c cols
    old="$(rename_sql_quote "$from")"; new="$(rename_sql_quote "$to")"
    shift 3
    echo "-- captua-rename paths $mode"
    [ "$mode" != update ] || echo "BEGIN;"
    [ "$mode" != count ] || printf 'SELECT 0'
    for t in "$@"; do
        case "$t" in
            record_images) cols="file_path thumbnail_path" ;;
            colour_card_shots) cols="file_path preview_path" ;;
            *) continue ;;
        esac
        for c in $cols; do
            if [ "$mode" = update ]; then
                echo "-- column $t $c $from $to"
                echo "WITH c AS (UPDATE $t SET $c = $new || substr($c, length($old) + 1) WHERE left($c, length($old)) = $old RETURNING 1) SELECT '$t.$c=' || count(*) FROM c;"
            elif [ "$mode" = overflow ]; then
                echo "-- column $t $c $from $to"
                echo "SELECT '$t.$c=' || count(*) FROM $t WHERE left($c, length($old)) = $old AND length($c) - length($old) + length($new) > coalesce((SELECT character_maximum_length FROM information_schema.columns WHERE table_schema = 'public' AND table_name = '$t' AND column_name = '$c'), 2147483647);"
            else
                printf ' + (SELECT count(*) FROM %s WHERE left(%s, length(%s)) = %s)' "$t" "$c" "$old" "$old"
            fi
        done
    done
    case "$mode" in
        update) echo "COMMIT;" ;;
        count) echo ";" ;;
    esac
}
# rename_db_psql old|new: psql in the database container, SQL on stdin. old:
# the container of the old compose project, as the role this run read from
# .env; new: the captua project's, as DATABASE_USER.
# rename_old_db: the running container of the old project's db, from the
# listing alone, before any query: printed when there is one; status 3 when
# the listing answered and lists none, 4 when the listing failed.
rename_old_db() {
    local cid old_p
    read -r old_p _ < <(rename_docker)
    cid="$(docker ps -q --filter "label=com.docker.compose.project=$old_p" --filter "label=com.docker.compose.service=db" 2>/dev/null)" || return 4
    cid="${cid%%$'\n'*}"
    [ -n "$cid" ] || return 3
    printf '%s' "$cid"
}
# rename_db_psql old|new: SQL on stdin, through psql, as rename_old_db or the
# captua project's db; old uses RENAME_OLD_DB, which the caller has listed.
# Any non-zero status is psql's (or docker exec's) and is a failure.
RENAME_OLD_DB=""
rename_db_psql() {
    if [ "$1" = old ]; then
        [ -n "$RENAME_OLD_DB" ] || return 2
        docker exec -i "$RENAME_OLD_DB" psql -v ON_ERROR_STOP=1 -qAt -U "$DATABASE_USER" -d "$DATABASE_NAME"
    else
        $COMPOSE exec -T db psql -v ON_ERROR_STOP=1 -qAt -U "$DATABASE_USER" -d "$DATABASE_NAME"
    fi
}
# rename_paths_tables old|new: the tables of the paths row that the schema has.
rename_paths_tables() {
    local out
    out="$(echo "SELECT to_regclass('public.record_images') IS NOT NULL, to_regclass('public.colour_card_shots') IS NOT NULL;" \
        | rename_db_psql "$1")" || return $?
    case "$out" in t\|*) printf 'record_images ' ;; esac
    case "$out" in *\|t) printf 'colour_card_shots' ;; esac
    echo
}
# rename_checkout_paths_count before|row: the stored values under the old
# checkout path. before: from the old stack's database, when it runs (exit 3
# when it does not); row: from the captua project's.
rename_checkout_paths_count() {
    local side=old tables rc
    [ "$1" = before ] || side=new
    if [ "$side" = old ]; then
        [ "$(rename_row_state database)" != done ] || return 3
        rc=0; RENAME_OLD_DB="$(rename_old_db)" || rc=$?
        [ "$rc" -eq 0 ] || return "$rc"
    fi
    tables="$(rename_paths_tables "$side")" || return 5
    # shellcheck disable=SC2086
    rename_paths_sql count "$(captua_name_old /home/pi/captua)/" /home/pi/captua/ $tables | rename_db_psql "$side" || return 5
}
# rename_paths_overflow before|row: "<table>.<column>: <rows>" for each
# column holding values that would not fit once rewritten; exit statuses as
# rename_checkout_paths_count: 3 the database row done or no old database
# running (from the listing), 4 the listing failed, 5 a query failed.
rename_paths_overflow() {
    local side=old tables out rc
    [ "$1" = before ] || side=new
    if [ "$side" = old ]; then
        [ "$(rename_row_state database)" != done ] || return 3
        rc=0; RENAME_OLD_DB="$(rename_old_db)" || rc=$?
        [ "$rc" -eq 0 ] || return "$rc"
    fi
    tables="$(rename_paths_tables "$side")" || return 5
    # shellcheck disable=SC2086
    out="$(rename_paths_sql overflow "$(captua_name_old /var/lib/captua)/" /var/lib/captua/ $tables | rename_db_psql "$side")" || return 5
    printf '%s\n' "$out" | awk -F= '$2 != "" && $2 != 0 { print $1 ": " $2 }'
}
# rename_data_dirs: the data directory, under both names. The phase moves
# only the standard one: rename_preflight refuses a DATA_DIR set to any
# other (rename_data_dir_refusals).
rename_data_dirs() {
    printf '%s\n' "$(captua_name_old /var/lib/captua)" /var/lib/captua
}
RENAME_JOURNALS="project-rename.journal adopt-captures.journal volume-layout.journal volume-layout.sidecars"
# rename_data_dir_refusals: "<file>, line <n>" for each line of .env or
# offsite.env (at either name of the data directory) that holds the text
# DATA_DIR, is not a comment, and is not one of the accepted forms
# (RENAME_PY datadir); exit 2 when a file cannot be read.
rename_data_dir_refusals() {
    local old_lib
    old_lib="$(captua_name_old /var/lib/captua)"
    rename_py datadir "$old_lib" /var/lib/captua \
        "$PROJECT_ROOT/.env" "$old_lib/offsite.env" /var/lib/captua/offsite.env
}
# rename_journal_found: prints the first journal found in the data
# directory, under either name; non-zero when there is none.
rename_journal_found() {
    local d f
    while IFS= read -r d; do
        for f in $RENAME_JOURNALS; do
            if rename_present "$d/$f"; then printf '%s' "$d/$f"; return 0; fi
        done
    done < <(rename_data_dirs)
    return 1
}
rename_journal_lines() {
    echo "✗ $1 exists: the backend has not finished an operation that it records"
    echo "  there with absolute paths, which the move to the captua names would leave"
    echo "  pointing at the old data directory, so this update does not go on."
}
# rename_journal_advice: what clears the journal, said at the end of the run,
# once the code is where the run leaves it: the previous version's (its
# backend can finish the operation), or this release's (it cannot run under
# the old names, and the previous version cannot be started from it).
RENAME_JOURNAL=""
rename_journal_advice() {
    local head name
    [ -n "$RENAME_JOURNAL" ] || return 0
    name="$(basename "$RENAME_JOURNAL")"
    head="$(run_as_repo_owner git -C "$PROJECT_ROOT" rev-parse HEAD 2>/dev/null || true)"
    echo ""
    if [ -n "$RESTORE_SHA" ] && [ "$head" = "$RESTORE_SHA" ]; then
        echo "  The journal is $RENAME_JOURNAL. The backend of the previous version"
        echo "  clears the journal when it starts: it finishes or undoes the operation. $(rename_journal_help "$name")"
        echo "  To have it do so now, and then to go on:"
        echo "      sudo systemctl restart $SERVING_UNIT"
        echo "  then, once $RENAME_JOURNAL is gone, run the update again:"
        echo "      sudo $SCRIPT_DIR/update.sh"
    else
        echo "  The journal is $RENAME_JOURNAL. This checkout holds ${head:-(unreadable)}, which runs"
        echo "  only under the captua names: the previous version cannot be started from this checkout,"
        echo "  and only that version's backend can finish or undo what the journal records."
        echo "  To have it do so, put its code back and restart its backend, whose start runs"
        echo "  the recovery:"
        echo "      sudo -u $REPO_USER git -C $PROJECT_ROOT checkout ${RESTORE_SHA:-<the deployed commit>}"
        if [ "$(rename_unit_enabled "$SERVING_UNIT")" != enabled ]; then
            echo "      sudo systemctl enable $SERVING_UNIT"
        fi
        echo "      sudo systemctl restart $SERVING_UNIT"
        echo "  Once $RENAME_JOURNAL is gone, check this release out again and run its update:"
        echo "      sudo -u $REPO_USER git -C $PROJECT_ROOT checkout ${head:-<this commit>}"
        echo "      sudo $PROJECT_ROOT/scripts/update.sh --no-pull"
        echo "  $(rename_journal_help "$name")"
    fi
}
# rename_journal_help <name>: when the backend keeps that journal.
rename_journal_help() {
    case "$1" in
        project-rename.journal)
            echo "It keeps a project rename's journal when the rename would land on another project's"
            echo "  directory (logged as project_rename_not_completed), for repair by hand." ;;
        adopt-captures.journal)
            echo "It keeps an adoption's journal when it can neither finish nor undo it (the records are"
            echo "  split, a row contradicts the files, a file is at both paths or at neither); the system"
            echo "  log then says what needs repair." ;;
        volume-layout.journal)
            echo "It completes a volume layout batch only with the storage the journal names active;"
            echo "  otherwise it keeps the journal and does not serve." ;;
        volume-layout.sidecars)
            echo "It keeps the sidecar list while a sidecar still cannot follow its master; its log names it." ;;
    esac
}
rename_do_paths() {
    local tables pairs out c old new f
    old="$(captua_name_old /var/lib/captua)/"; new=/var/lib/captua/
    tables="$(rename_paths_tables new)" || { echo "✗ Could not read the database's tables."; return 1; }
    c="$(rename_checkout_paths_count row)" || { echo "✗ Could not count the stored paths under the old checkout."; return 1; }
    if [ "$c" != 0 ]; then
        echo "✗ $c stored image path(s) begin with $(captua_name_old /home/pi/captua)/, which this update does"
        echo "  not rewrite. Find out where those files are before going on."
        return 1
    fi
    c="$(rename_paths_overflow row)" || { echo "✗ Could not check the stored paths' lengths."; return 1; }
    if [ -n "$c" ]; then
        echo "✗ Stored image paths would pass their column's length once rewritten:"
        printf '%s\n' "$c" | sed 's/^/      /'
        echo "  Shorten those paths (rename the project or volume) before going on."
        return 1
    fi
    # The counts, before the transaction, once: a run cut after the commit
    # finds nothing to change and keeps them.
    if [ -z "$RENAME_PATHS" ]; then
        pairs=""
        for c in record_images.file_path record_images.thumbnail_path colour_card_shots.file_path colour_card_shots.preview_path; do
            case " $tables " in
                *" ${c%%.*} "*)
                    out="$(printf 'SELECT count(*) FROM %s WHERE left(%s, length(%s)) = %s;\n' "${c%%.*}" "${c#*.}" "$(rename_sql_quote "$old")" "$(rename_sql_quote "$old")" \
                        | rename_db_psql new)" || { echo "✗ Could not count the stored paths in $c."; return 1; }
                    pairs="$pairs${pairs:+,}$c=$out" ;;
                *) pairs="$pairs${pairs:+,}$c=skipped" ;;
            esac
        done
        RENAME_PATHS="$pairs"
        rename_write || return 1
    fi
    rename_kill_point paths:before
    # shellcheck disable=SC2086
    out="$(rename_paths_sql update "$old" "$new" $tables | rename_db_psql new)" \
        || { echo "✗ The transaction that rewrites the stored paths failed; nothing in it was changed."; return 1; }
    printf '%s\n' "$out" | sed 's/^/    /'
    f=/var/lib/captua/storage-override.json
    if rename_present "$f"; then
        rename_py jsonprefix "$f" projects_root "${old%/}" "${new%/}" \
            || { echo "✗ Could not rewrite $f."; return 1; }
    fi
    # The backend's memo of captures found in no manifest holds each
    # manifest's absolute path in its fingerprint (app/core/volume_layout.py,
    # _manifest_fingerprint), which no longer matches once the paths move; the
    # backend searches every manifest again when the memo is absent. One that
    # names the old directory is removed, and the record says so.
    f=/var/lib/captua/volume-layout.missing-records
    if rename_present "$f" && grep -qF "$old" "$f" 2>/dev/null; then
        state_remove "$f" || { echo "✗ Could not remove $f."; return 1; }
        RENAME_MEMO=removed
        rename_write || return 1
        echo "    $f removed (it named manifests under $old)"
    fi
}

# rename_phase: the phase, from the first row not done.
rename_phase() {
    local row pair u enabled="" active="" st f
    rename_preflight
    if rename_absent "$RENAME_RECORD"; then
        RENAME_FROM="${RESTORE_SHA:-}"
        [ -n "$RENAME_FROM" ] || RENAME_FROM="$(tr -d '[:space:]' < "$(captua_name_old /var/lib/captua)/backups/last-deployed-SHA" 2>/dev/null || true)"
        [ -n "$RENAME_FROM" ] || RENAME_FROM="$(tr -d '[:space:]' < "$LAST_DEPLOYED_SHA_FILE" 2>/dev/null || true)"
        RENAME_ROLE="$DATABASE_USER"
        RENAME_ORIGIN_OLD="$(run_as_repo_owner git -C "$PROJECT_ROOT" config --get remote.origin.url 2>/dev/null || true)"
        while IFS= read -r pair; do
            u="${pair%%|*}"
            # A unit with no file installed (the update page's, which is
            # transient) is not enabled; one whose state cannot be read
            # refuses, before the record is written.
            if rename_present "/etc/systemd/system/$u"; then
                case "$(rename_unit_enabled "$u")" in
                    enabled) enabled="$enabled${enabled:+,}$u" ;;
                    unknown) rename_refuse "✗ Could not read whether $u is enabled (systemctl is-enabled failed)." ;;
                esac
            fi
            if systemctl is-active --quiet "$u" 2>/dev/null; then active="$active${active:+,}$u"; fi
        done < <(rename_unit_names)
        RENAME_ENABLED="$enabled"; RENAME_ACTIVE="$active"
        RENAME_FILES="$( { rename_checkout_pair | tr ' ' '|'; rename_state_pairs; rename_unit_pairs; names_of installed-file --abs; rename_boot_pair; } \
            | while IFS= read -r pair; do
                if rename_present "${pair%%|*}"; then printf '%s\n' "${pair%%|*}"; fi
            done | sort -u)"$'\n'
        echo "→ Moving this unit to the captua names (record: $RENAME_RECORD)..."
        rename_write || exit 1
    else
        echo "→ Moving this unit to the captua names, from the record $RENAME_RECORD..."
    fi
    for row in $RENAME_ROWS; do
        [ "$(rename_row_state "$row")" != done ] || continue
        st="$(rename_detect "$row")"
        case "$st" in
            mixed:*) echo "✗ The move to the captua names stopped at its $row row: ${st#mixed: }."; exit 1 ;;
        esac
        # The old unit serves until the service row has stopped it: a refusal
        # or failure before then reports on it (backend_healthy, the hints).
        [ "$row" = service ] || SERVING_UNIT=captua
        rename_set_row "$row" started || exit 1
        echo "  • $row"
        if ! "rename_do_$row"; then
            echo "✗ The move to the captua names stopped at its $row row."
            exit 1
        fi
        rename_kill_point "rename:$row"
        # The row's own writes (renames, installs, removals, under /etc, /usr,
        # /var and /boot) on disk before the record says done: sync flushes
        # every filesystem.
        sync
        rename_set_row "$row" done || exit 1
        # The backend is stopped (the service row checks it): a journal now is
        # one no request can still write, and the last row that starting the
        # previous version undoes is behind.
        if [ "$row" = service ] && f="$(rename_journal_found)"; then
            RENAME_JOURNAL="$f"
            rename_journal_lines "$f"
            exit 1
        fi
        if [ "$row" = checkout ] && [ "$RENAME_MOVED" -eq 1 ]; then
            rename_reexec
        fi
    done
    RENAME_NEEDED=0
    RENAMED=1
    rename_set_install installing || exit 1
    echo "  ✓ The unit carries the captua names."
    echo ""
}

# renamed_on_exit <status>: the end of a run that did not succeed once the
# phase had begun. The version before the phase cannot run under the new
# names, so the code is never moved back and the database never restored
# here; the unit is stopped, the start flag set, and the record says where
# the next run starts.
renamed_on_exit() {
    local rc="$1" row="" r svc_line flag_line
    set +e
    if [ -d "$BACKUP_DIR" ]; then start_trap_log; fi
    [ -z "$DUMP_FILE" ] || rm -f "$(partial_name "$DUMP_FILE")" 2>/dev/null
    [ -z "$RESTORE_DUMP" ] || rm -f "$(partial_name "$RESTORE_DUMP")" 2>/dev/null
    for r in $RENAME_ROWS; do
        if [ "$(rename_row_state "$r")" != done ]; then row="$r"; break; fi
    done
    if [ "$RENAME_INSTALL" = done ]; then
        echo ""
        echo "✗ The update ended after the new version answered /health and was recorded"
        echo "  as deployed. It is left running."
        echo ""
        end_trap "$rc"
    fi
    echo ""
    echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
    if [ -n "$row" ]; then
        echo "  THE MOVE TO THE CAPTUA NAMES STOPPED (row: $row)"
    else
        echo "  THE UPDATE AFTER THE MOVE TO THE CAPTUA NAMES FAILED (step: ${RENAME_INSTALL:-installing})"
    fi
    echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
    echo ""
    if [ -z "$row" ]; then
        systemctl stop captua 2>/dev/null
        if wait_backend_stopped; then
            $COMPOSE down --remove-orphans >/dev/null 2>&1
            svc_line="stopped"
        else
            svc_line="asked to stop, but the backend was still running after 60s (systemctl status captua)"
        fi
        if rename_absent "$UNRESOLVED_FLAG"; then
            if ( mkdir -p "$UNRESOLVED_FLAG_DIR" && chmod 0700 "$UNRESOLVED_FLAG_DIR" \
                    && state_write 600 "$UNRESOLVED_FLAG" "" ) 2>/dev/null && ensure_unresolved_dropin 2>/dev/null; then
                flag_line="kept from starting by $UNRESOLVED_FLAG, set again"
            else
                flag_line="⚠ the start flag $UNRESOLVED_FLAG could not be set again: captua is NOT kept from starting on a reboot"
            fi
        else
            flag_line="kept from starting by $UNRESOLVED_FLAG"
        fi
    else
        # Read back, not assumed: what runs now, and what a reboot starts.
        # Each unit as it was read, and the backend process on its own.
        local u st units="" prc starts="" unknown_boot=""
        for u in "$(captua_name_old captua.service)" captua.service; do
            st="$(rename_unit_state "$u")"
            case "$st" in
                running) st="$u is still active (systemctl status $u)" ;;
                unknown) st="$u: state unknown (it could not be read)" ;;
                *) st="$u inactive" ;;
            esac
            units="$units${units:+; }$st"
            case "$(rename_unit_enabled "$u")" in
                enabled)
                    if [ "$u" = captua.service ] && rename_present "$UNRESOLVED_FLAG" \
                            && grep -qF "ConditionPathExists=!$UNRESOLVED_FLAG" "$UNRESOLVED_DROPIN" 2>/dev/null; then
                        continue
                    fi
                    starts="$starts${starts:+, }$u" ;;
                unknown) unknown_boot="$unknown_boot${unknown_boot:+, }$u" ;;
            esac
        done
        prc=0; pgrep -f '[u]vicorn app[.]main:app' >/dev/null 2>&1 || prc=$?
        case "$prc" in
            0) svc_line="$units; a backend process survives (pgrep -af uvicorn)" ;;
            1) svc_line="$units; no backend process" ;;
            *) svc_line="$units; whether a backend process survives could not be read" ;;
        esac
        if [ -n "$starts" ]; then
            flag_line="⚠ $starts is enabled: it starts on a reboot"
        elif [ -n "$unknown_boot" ]; then
            flag_line="it is unknown whether $unknown_boot starts on a reboot (systemctl is-enabled failed)"
        else
            flag_line="nothing starts it on a reboot"
        fi
    fi
    echo "  State of the unit:"
    echo "    • code: ${CURRENT_SHA:-$(run_as_repo_owner git -C "$PROJECT_ROOT" rev-parse HEAD 2>/dev/null)}, not moved back: the"
    echo "      version before (${RENAME_FROM:-unknown}) does not run under the captua names"
    echo "    • service: $svc_line"
    echo "    • on a reboot: $flag_line"
    echo "    • record: $RENAME_RECORD"
    if [ -n "$row" ] || [ "${RENAME_INSTALL:-installing}" = installing ]; then
        echo "    • database: not migrated by this run"
        echo ""
        if [ -n "$row" ]; then
            echo "  The next run goes on from the $row row, then installs this version:"
        else
            echo "  The next run installs this version again, from the start, with new backups:"
        fi
        echo "      sudo $(rename_run_dir)/update.sh"
    else
        echo "    • database: NOT restored. The migration had begun, and the new version"
        echo "      may have been started and saved data."
        echo "    • backup taken with the backend stopped, before the migration:"
        echo "      ${RENAME_DUMP:-(not recorded)}"
        echo ""
        echo "  The next run refuses until this is resolved: restore that backup by hand"
        echo "  (the database only), then install again."
    fi
    echo ""
    show_update_page_if_unresolved
    end_trap "$rc"
}

# rename_abandon_on_exit <status>: the end of a run that stopped after the
# service row and before the docker row. The record's rows go back to
# pending (its enabled and active lines are kept), so the next run starts
# the phase from the beginning. A handed-over run puts the previous
# version's code back, as a failure before the stop does; then, with that
# code checked out, the old units are enabled and started as the record says
# they were. With this release's code checked out (a --no-pull run), the
# previous version cannot be started from it: the unit is left stopped.
rename_abandon_on_exit() {
    local rc="$1" row u head started=0
    set +e
    SERVING_UNIT="$(captua_name_old captua.service)"
    SERVING_UNIT="${SERVING_UNIT%.service}"
    for row in $RENAME_ROWS; do printf -v "RENAME_ROW_$row" '%s' pending; done
    rename_write || echo "  ⚠ Could not reset $RENAME_RECORD: the next run goes on from where this one stopped."
    if [ "$RESTORE_ARMED" -eq 1 ]; then
        restore_code
        restore_frontend_image || true
    fi
    head="$(run_as_repo_owner git -C "$PROJECT_ROOT" rev-parse HEAD 2>/dev/null || true)"
    echo ""
    if [ -n "$RESTORE_SHA" ] && [ "$head" = "$RESTORE_SHA" ]; then
        for u in $(printf '%s' "$RENAME_ENABLED" | tr ',' ' '); do
            [ "$u" = - ] || systemctl enable "$u" >/dev/null 2>&1 || echo "  ⚠ Could not enable $u."
        done
        for u in $(printf '%s' "$RENAME_ACTIVE" | tr ',' ' '); do
            [ "$u" = - ] || systemctl start "$u" >/dev/null 2>&1 || echo "  ⚠ Could not start $u."
        done
        if wait_for_health "$HEALTH_TIMEOUT"; then started=1; fi
        if [ "$started" -eq 1 ]; then
            echo "✗ The update stopped before it changed anything the previous version needs."
            echo "  The unit runs the previous version again ($RESTORE_SHA): $SERVING_UNIT is active and"
            echo "  its backend answers /health."
        else
            echo "✗ The update stopped before it changed anything the previous version needs. Its code"
            echo "  ($RESTORE_SHA) is back and its units are enabled and started as they were, but the"
            echo "  backend does not answer /health: systemctl status $SERVING_UNIT"
        fi
    else
        echo "✗ The update stopped before it changed anything but the service. The previous version"
        echo "  cannot be started from this checkout, so its units are left as they are now:"
        rename_old_units_report
    fi
    rename_journal_advice
    end_trap "$rc"
}

# rename_old_units_report: the old units' state as read now: each one's
# (rename_unit_state), whether a backend process survives, and what a reboot
# starts.
rename_old_units_report() {
    local u st units="" prc starts="" unknown_boot=""
    for u in "$(captua_name_old captua.service)" "$(captua_name_old captua-secrets.service)"; do
        st="$(rename_unit_state "$u")"
        case "$st" in
            running) units="$units${units:+; }$u is still active" ;;
            unknown) units="$units${units:+; }$u: state unknown (it could not be read)" ;;
            *) units="$units${units:+; }$u inactive" ;;
        esac
        case "$(rename_unit_enabled "$u")" in
            enabled) starts="$starts${starts:+, }$u" ;;
            unknown) unknown_boot="$unknown_boot${unknown_boot:+ }$u" ;;
        esac
    done
    prc=0; pgrep -f '[u]vicorn app[.]main:app' >/dev/null 2>&1 || prc=$?
    case "$prc" in
        0) units="$units; a backend process survives (pgrep -af uvicorn)" ;;
        1) ;;
        *) units="$units; whether a backend process survives could not be read" ;;
    esac
    echo "    • $units"
    for u in $(printf '%s' "$starts" | tr -d ' ' | tr ',' ' '); do
        echo "    • on a reboot: ⚠ $u is enabled: it starts on a reboot, from this checkout"
    done
    for u in $unknown_boot; do
        echo "    • on a reboot: it is unknown whether $u starts on a reboot (systemctl is-enabled failed)"
    done
    if [ -z "$starts" ] && [ -z "$unknown_boot" ]; then
        echo "    • on a reboot: nothing starts it on a reboot"
    fi
}

# rename_refused_on_exit <status>: the end of a refused run with the record
# on disk; nothing to report beyond the refusal.
rename_refused_on_exit() {
    end_trap "$1"
}

# rename_check: a run that finds the install after the phase stopped at
# migrating or starting refuses, as crossing_unresolved does.
rename_check() {
    case "$RENAME_INSTALL" in
        migrating|starting) ;;
        *) return 0 ;;
    esac
    if [ "$RESOLVE_FORWARD" -eq 1 ]; then
        rename_refuse "✗ --resolve-forward does not apply after the move to the captua names" \
            "  ($RENAME_RECORD, install step: $RENAME_INSTALL)."
    fi
    echo "✗ The install after the move to the captua names stopped before it was"
    echo "  recorded as deployed (step: $RENAME_INSTALL), so this update will not run."
    if [ "$RENAME_INSTALL" = migrating ]; then
        echo "  The migration had begun: the database may be migrated or partly migrated."
    else
        echo "  The new version was started, or was about to be, and may have saved data."
    fi
    echo "  The backup taken with the backend stopped, before the migration, is:"
    echo "      ${RENAME_DUMP:-(not recorded)}"
    echo "  The way out: restore that backup by hand (the database only), then set"
    echo "  the record's install line back to installing and run this again."
    rename_refuse
}

# rename_handover_values: what a handed-over run took over from the previous
# update.sh names the old paths and image; from here they are the new ones.
# The saved pre-update tag stays under its old name, which is kept.
rename_handover_values() {
    local old_i new_i
    [ -z "$MODS_DIR" ] || MODS_DIR="$(rename_new_path "$MODS_DIR")"
    read -r _ _ old_i new_i < <(rename_docker)
    case "$FRONTEND_IMAGE" in
        "$old_i") FRONTEND_IMAGE="$new_i" ;;
        "$old_i":*|"$old_i"@*) FRONTEND_IMAGE="$new_i${FRONTEND_IMAGE#"$old_i"}" ;;
    esac
}

# The dumps, and their binding to a commit. A dump this script publishes is
# named
#   pre-update-<YYYYmmdd-HHMMSS>[-stopped].for-<commit>.sql.gz
# where <commit> is the restore commit: the deployed version whose database
# the dump holds (RESTORE_SHA), or the literal crossed-merge for a crossed
# install's dumps. The name is the binding, and it appears with the dump in
# one durable rename (take_dump), so no dump is selectable without it.
# rollback-update.sh selects a dump by default only when it is bound to the
# commit pre-update-SHA names, or when its name carries no binding at all
# (a dump from before this release, selected as before); a dump bound to
# another commit, or with a malformed binding, is not selected by default.
# dump_name <stamp> <commit>: the path of a dump taken at <stamp> for
# <commit>.
dump_name() {
    printf '%s' "$BACKUP_DIR/pre-update-$1.for-$2.sql.gz"
}

# take_dump <dump>: pg_dump into <dump>'s unselectable name, <dump>.partial
# (rollback-update.sh selects only backups/pre-update-*.sql.gz, as does the
# pruning here), verified (pg_dump's exit status through write_dump, then
# the size check: a failed pg_dump can still leave a valid gzip of ~20
# bytes), and only then published under <dump> by one durable rename. A dump
# that fails any check is removed. Sets DUMP_TAKEN_BYTES. Non-zero, with a
# message, on failure.
partial_name() { printf '%s' "$1.partial"; }
take_dump() {
    local dump="$1" partial
    partial="$(partial_name "$1")"
    DUMP_TAKEN_BYTES=0
    if ! write_dump "$partial" $COMPOSE exec -T db pg_dump -U "$DATABASE_USER" -d "$DATABASE_NAME"; then
        echo "✗ pg_dump failed; the partial backup is not kept."
        state_remove "$partial" 2>/dev/null || echo "  ⚠ Could not remove $partial; it is not a name a rollback selects."
        return 1
    fi
    DUMP_TAKEN_BYTES="$(wc -c < "$partial" | tr -d ' ')"
    if [ "${DUMP_TAKEN_BYTES:-0}" -lt 100 ]; then
        echo "✗ Backup looks empty (${DUMP_TAKEN_BYTES} bytes) — pg_dump likely failed."
        state_remove "$partial" 2>/dev/null || echo "  ⚠ Could not remove $partial; it is not a name a rollback selects."
        return 1
    fi
    if ! state_publish "$partial" "$dump"; then
        echo "✗ Could not publish the backup as $dump."
        state_remove "$partial" 2>/dev/null || true
        return 1
    fi
}

# prune_dumps: keep the newest $KEEP_DUMPS dumps, and, however many dumps
# there are and whatever their dates, the newest one bound to the commit
# pre-update-SHA names: the dump the default rollback takes.
prune_dumps() {
    local want="" keep="" old
    want="$(tr -d '[:space:]' < "$SHA_FILE" 2>/dev/null || true)"
    if printf '%s\n' "$want" | grep -Eqx '[0-9a-f]{40,64}|crossed-merge'; then
        # shellcheck disable=SC2012
        keep="$(ls -1t "$BACKUP_DIR"/pre-update-*.for-"$want".sql.gz 2>/dev/null | head -n 1 || true)"
    fi
    # Filenames are our own fixed timestamped pattern; ls -t sorting is safe here.
    # shellcheck disable=SC2012
    ls -1t "$BACKUP_DIR"/pre-update-*.sql.gz 2>/dev/null | tail -n +$((KEEP_DUMPS + 1)) | while read -r old; do
        if [ "$old" = "$keep" ]; then
            echo "    keeping $old: the newest backup bound to $want, which pre-update-SHA names"
            continue
        fi
        echo "    removing $old"
        rm -f "$old"
    done
}

# A partial dump left by an earlier run (cut off mid-dump) is no backup:
# every backups/pre-update-*.sql.gz.partial is removed here, under the lock
# and before anything else. One that cannot be removed stops the run with
# nothing changed. A symlinked backups directory is left alone here;
# secure_backup_dir refuses it before any dump is taken.
prune_partial_dumps() {
    local f
    [ -d "$BACKUP_DIR" ] && [ ! -L "$BACKUP_DIR" ] || return 0
    for f in "$BACKUP_DIR"/pre-update-*.sql.gz.partial; do
        { [ -e "$f" ] || [ -L "$f" ]; } || continue
        if ! state_remove "$f" 2>/dev/null; then
            echo "✗ Could not remove the partial backup $f, left by an earlier"
            echo "  update that was cut off. Nothing has been changed. Move it aside"
            echo "  (it is not a usable backup), then run this again."
            return 1
        fi
        echo "  Removed a partial backup left by an earlier update: $f"
    done
}
# A handed-over run: the previous update.sh did this before the pull.
if [ "$HANDOVER_IN" -ne 1 ]; then
    prune_partial_dumps || exit 1
fi

cd "$PROJECT_ROOT"

# Is the unit serving? The service active AND the backend answering /health.
# is-active alone is not enough: a backend that refuses to start (a schema
# not at head, assert_schema_at_head in backend app/main.py) exits and is
# started again under Restart=on-failure, and the unit reads as active for
# part of every attempt. ExecStartPost (check-stack-health.sh) keeps the unit
# "activating" until the containers are up, so is-active covers the db and
# frontend; /health covers the backend, which answers only once its startup
# checks have passed.
backend_healthy() {
    systemctl is-active --quiet "$SERVING_UNIT" 2>/dev/null || return 1
    curl -fsS --max-time 5 http://127.0.0.1:8000/health 2>/dev/null | grep -q '"status": *"ok"'
}

# Immutable image id of the running frontend container; empty on any error.
frontend_image_id() {
    local cid
    cid="$($COMPOSE ps -q frontend 2>/dev/null | head -n 1)" || return 1
    [ -n "$cid" ] || return 1
    docker container inspect --format '{{.Image}}' "$cid" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Installing from a crossing. The bridge release's update.sh crosses a unit
# from the layout in which frontend/ and backend/ were repositories of their
# own to this one, and stops there: the new checkout at the root with HEAD
# at the target, the old one at <root>.pre-merge, the unresolved-deployment
# flag set (captua does not start), the service stopped, and the record
# CROSS_RECORD at step `crossed`. The record's identities (filesystem
# UUID:inode:generation) and its header and lines are the bridge's, read
# here with the bridge's rules (the same owner, mode and no-symlink checks).
#
# The crossed install carries its own phase in the record's `step` line,
# written durably (state_write) before each phase begins, with every other
# line kept as the bridge wrote it and the header unchanged:
#   crossed       as the bridge leaves it; nothing installed yet.
#   installing    the dumps, the pixi environment, the frontend image.
#   migrating     written before the migration starts, with a `dump <path>`
#                 line naming the verified dump taken with the backend
#                 stopped; the record's `target` line is the commit.
#   starting      written before the flag is cleared and the service
#                 started.
#   checkpointed  written once last-deployed-SHA names the target, on disk.
# The bridge refuses a record at any of the new steps and changes nothing:
# its reader ends on "names a step this script does not know"
# (scripts/update.sh:1268-1271 at 0f4b969), and it reads a record only for
# its own root, which, run from <root>.pre-merge, it is not.
#
# The rule: the phase record, bound to the verified dump and the commit, is
# the authority for recovery. Every exit and resume decision reads the
# record's step and last-deployed-SHA from disk, the exit trap included.
#   • A failure or a signal before migrating: the flag stays set, the
#     service stopped, the record at crossed or installing. The next run
#     installs again from the start, with new dumps.
#   • At migrating or starting (a failed or partial migration, a failed
#     start or health check, a signal): no automatic restore. The service
#     is stopped if it was started, the flag set again if it can be (a
#     failure is reported, not retried), the record kept at its step. The
#     next run refuses, printing the step, the dump, the commit and the ways
#     out: restore that dump by hand, or the rollback across the merge to
#     <root>.pre-merge (scripts/rollback-across-merge.sh).
#   • From the flag's removal to the checkpoint, a reboot can start the new
#     version: the flag is gone, and `starting` is not a systemd condition.
#     This is an accepted limit; the next update run refuses on the record
#     at starting, as above.
#   • Past the checkpoint (the record at checkpointed AND last-deployed-SHA
#     naming the target, both on disk): the healthy version is never
#     stopped. The run writes last-deployed-frontend, then removes the
#     record. A run that ends before the removal is finished by the next run
#     when the record is at checkpointed, last-deployed-SHA is the target,
#     the flag is absent, pre-update-SHA is crossed-merge and the backend is
#     healthy; anything else at checkpointed is refused. A death between
#     the last-deployed-SHA write and the checkpointed write counts as
#     starting.
# The crossed install writes no unresolved-deployment record: the crossing
# record is the only one. Its first act, before installing, is the literal
# crossed-merge in pre-update-SHA, on which rollback-update.sh refuses: the
# commit before is in the old layout, and a rollback to it would cross the
# merge. <root>.pre-merge is kept: it is the way back across the merge.
#
# A record at a bridge step (building, copying, exchanging, renaming,
# discarding, discarded) is the bridge's to settle, from <root>.pre-merge.
# ---------------------------------------------------------------------------
# Before the rename phase, rename_preflight reads these records under their
# old names too (scripts/captua-names.sh), and refuses a crossing record, or
# a rollback-across-merge record not at done: such a unit takes 0.3.1 first.
CROSS_RECORD="$UNRESOLVED_FLAG_DIR/crossing"
CROSSED=0
CROSS_ROOT=""
CROSS_ROOT_ID=""
CROSS_NEW=""
CROSS_NEW_ID=""
CROSS_PRE_DIR=""
CROSS_OLD=""
CROSS_TARGET=""
CROSS_FLAG=""
CROSS_DUMP=""

# crossing_physical <dir>: <dir>'s path with every symlink resolved.
crossing_physical() {
    ( cd "$1" 2>/dev/null && pwd -P ) || true
}

# crossing_id <path>: "<filesystem UUID>:<st_ino>:<generation>" when <path>
# is a real directory (lstat: a symlink is not one) on a filesystem with a
# UUID; empty otherwise, with a non-zero status (and nothing printed) for one
# mounted on its own (findmnt's mount point is not its parent's), or one
# whose inode generation cannot be read. The generation (FS_IOC_GETVERSION,
# which ext4 keeps per inode and changes when an inode number is used again)
# tells a directory from another that was later given the same inode number.
# (Test only: CROSS_GEN_READER=fake, set by the suite, reads generations from
# FAKE_GENERATIONS, and fails for the path FAKE_GEN_FAIL names.) The same
# function as the bridge's update.sh, which wrote the identities.
CROSS_GEN_READER="ioctl"
crossing_id() {
    local ino uuid
    ino="$(CROSS_GEN_READER="$CROSS_GEN_READER" python3 -c 'import ctypes, fcntl, os, stat, struct, sys
path = sys.argv[1]
try:
    st = os.lstat(path)
except OSError:
    sys.exit(0)
if not stat.S_ISDIR(st.st_mode):
    sys.exit(0)
if os.environ.get("CROSS_GEN_READER") == "fake":
    # Test only: the suite gives generations by path.
    gen = 1
    if os.environ.get("FAKE_GEN_FAIL") and os.path.realpath(os.environ["FAKE_GEN_FAIL"]) == os.path.realpath(path):
        sys.exit(0)
    for pair in os.environ.get("FAKE_GENERATIONS", "").split(";"):
        p, _, g = pair.rpartition("=")
        if p and p == os.path.realpath(path):
            gen = int(g)
else:
    try:
        fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    except OSError:
        sys.exit(0)
    try:
        size = ctypes.sizeof(ctypes.c_long)
        FS_IOC_GETVERSION = (2 << 30) | (size << 16) | (ord("v") << 8) | 1
        buf = fcntl.ioctl(fd, FS_IOC_GETVERSION, bytes(size))
        st2 = os.fstat(fd)
    except OSError:
        sys.exit(0)
    finally:
        os.close(fd)
    if st2.st_ino != st.st_ino:
        sys.exit(0)
    gen = struct.unpack("I", buf[:4])[0]
print("%d:%d" % (st.st_ino, gen))' "$1")"
    [ -n "$ino" ] || return 1
    uuid="$(findmnt -n -o UUID -T "$1" 2>/dev/null || true)"
    [ -n "$uuid" ] || return 1
    # And on the filesystem mounted where its parent is, now: a copy of the
    # filesystem (the same UUID and inodes) mounted at the path is not it.
    [ "$(findmnt -n -o TARGET -T "$1" 2>/dev/null)" = "$(findmnt -n -o TARGET -T "$(dirname "$1")" 2>/dev/null)" ] || return 1
    crossing_id_wellformed "$uuid:$ino" || return 1
    echo "$uuid:$ino"
}

# crossing_id_wellformed <id>: <id> has the three parts of an identity, a
# UUID, an inode number and a generation; empty is not one.
crossing_id_wellformed() {
    printf '%s\n' "$1" | grep -Eqx '[^:[:space:]]+:[0-9]+:[0-9]+'
}

# crossing_id_is <path> <id>: <path> has exactly identity <id>. Both sides
# must be read and well formed: an identity that cannot be read, or an empty
# recorded one, never matches, not even another empty one.
crossing_id_is() {
    local id
    crossing_id_wellformed "$2" || return 1
    id="$(crossing_id "$1")" || return 1
    [ "$id" = "$2" ]
}

# crossing_absent <path>: nothing at all is at <path>, not even a symlink.
crossing_absent() {
    [ ! -e "$1" ] && [ ! -L "$1" ]
}

# crossing_head <dir>: the HEAD of the repository whose .git is <dir>/.git
# (never one found further up); empty when there is none.
crossing_head() {
    [ -d "$1/.git" ] && [ ! -L "$1/.git" ] || return 0
    run_as_repo_owner git --git-dir="$1/.git" rev-parse --verify --quiet HEAD 2>/dev/null || true
}

# The record's directory and file, checked with lstat: a real directory
# owned by the user this script runs as, mode 0700; a regular file of that
# owner, mode 0600.
CROSS_PY_CHECK='
import os, stat, sys
def dir_ok(d, make):
    if make and not os.path.lexists(d):
        os.mkdir(d, 0o700)
        os.chmod(d, 0o700)
    st = os.lstat(d)
    if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.geteuid() or stat.S_IMODE(st.st_mode) != 0o700:
        sys.exit("%s must be a directory (not a symlink) owned by uid %d with mode 0700" % (d, os.geteuid()))
def file_ok(f):
    st = os.lstat(f)
    if not stat.S_ISREG(st.st_mode) or st.st_uid != os.geteuid() or stat.S_IMODE(st.st_mode) != 0o600:
        sys.exit("%s must be a regular file (not a symlink) owned by uid %d with mode 0600" % (f, os.geteuid()))
'
crossing_record_ok() {
    python3 -c "$CROSS_PY_CHECK"'
dir_ok(os.path.dirname(sys.argv[1]), False)
file_ok(sys.argv[1])' "$CROSS_RECORD"
}

# crossing_record_remove: remove the record, checked first as the reader
# checks it, durably.
crossing_record_remove() {
    if ! crossing_absent "$CROSS_RECORD"; then
        crossing_record_ok >/dev/null || return 1
    fi
    state_remove "$CROSS_RECORD"
}

# crossing_field <field>: the value of a record line.
crossing_field() {
    sed -n "s/^$1 //p" "$CROSS_RECORD" 2>/dev/null | head -n 1
}

# CROSS_PY_BODY: the parser the record is rewritten through. A record body
# (with or without one final newline) is valid when its first line is
# exactly "captua-crossing 6" and every
# other line is "<field> <value>", each field at most once, from the
# bridge's fields (step root rootid new newid pre old target flag service)
# and this script's dump; step is one of the steps this script or the
# bridge writes; root, rootid, new, newid, pre, old, target and flag are
# all there, new is <root>.new, pre is <root>.pre-merge, both identities
# are UUID:inode:generation, flag is crossing; a dump is an absolute path.
#   check <body>                   0 when <body> is valid
#   phase <path> <step> [<dump>]   <path>'s body, read and found valid, with
#                                  step set to <step> and, with <dump>, the
#                                  dump line set; printed only when the new
#                                  body is valid too. Fields keep the
#                                  bridge's order, the dump line last.
CROSS_PY_BODY='
import re, sys
FIELDS = ["step", "root", "rootid", "new", "newid", "pre", "old", "target", "flag", "service", "dump"]
STEPS = {"building", "copying", "exchanging", "renaming", "discarding", "discarded",
         "crossed", "installing", "migrating", "starting", "checkpointed"}
ID = re.compile(r"[^:\s]+:[0-9]+:[0-9]+\Z")
def parse(text):
    # One final newline is optional: the bridge writes its record without
    # one (its body passes through a command substitution), and this
    # script writes one.
    if text.endswith("\n"):
        text = text[:-1]
    lines = text.split("\n")
    if lines[0] != "captua-crossing 6":
        raise ValueError("its first line is not captua-crossing 6")
    order, values = [], {}
    for line in lines[1:]:
        key, sep, value = line.partition(" ")
        if not sep or key not in FIELDS or key in values or not value or "\r" in value:
            raise ValueError("a line is not a known field with a value: %r" % line)
        order.append(key)
        values[key] = value
    for key in ("step", "root", "rootid", "new", "newid", "pre", "old", "target", "flag"):
        if key not in values:
            raise ValueError("the field %s is missing" % key)
    if values["step"] not in STEPS:
        raise ValueError("the step %r is not one this script knows" % values["step"])
    if values["new"] != values["root"] + ".new" or values["pre"] != values["root"] + ".pre-merge":
        raise ValueError("its new or pre path is not the root'"'"'s")
    if not ID.match(values["rootid"]) or not ID.match(values["newid"]):
        raise ValueError("an identity is not a UUID:inode:generation")
    if values["flag"] != "crossing":
        raise ValueError("its flag is not crossing")
    if "dump" in values and not values["dump"].startswith("/"):
        raise ValueError("its dump is not an absolute path")
    return order, values
def render(order, values):
    keys = [k for k in order if k != "dump"] + (["dump"] if "dump" in values else [])
    return "captua-crossing 6\n" + "".join("%s %s\n" % (k, values[k]) for k in keys)
try:
    if sys.argv[1] == "check":
        parse(sys.argv[2])
    elif sys.argv[1] == "phase":
        with open(sys.argv[2], encoding="utf-8") as f:
            order, values = parse(f.read())
        values["step"] = sys.argv[3]
        if len(sys.argv) > 4 and sys.argv[4]:
            values["dump"] = sys.argv[4]
            if "dump" not in order:
                order.append("dump")
        body = render(order, values)
        parse(body)
        sys.stdout.write(body)
    else:
        sys.exit("unknown operation")
except (OSError, ValueError, UnicodeError) as e:
    sys.exit(str(e))
'

# crossing_set_phase <step> [dump]: the record at <step>, durably. The new
# body is built only from the record's own fields, read and validated
# (CROSS_PY_BODY phase), with step set to <step> and, with <dump>, the dump
# line set; it is checked again as a variable (CROSS_PY_BODY check) before
# it is written. Any read, parse or check that fails writes nothing and
# returns non-zero, so the step it guards does not begin.
# (Test only: with CAPTUA_TEST_DURABLE_LOG set, "phase <step>[ dump <dump>]"
# is appended to it after the write. With CAPTUA_UPDATE_KILL_AT=term:<step>,
# this function sends this script SIGTERM right after the durable write of
# <step>, before its caller's next statement.)
CHECKPOINT_WRITE_OK=0
crossing_set_phase() {
    local step="$1" dump="${2:-}" body out log
    if ! out="$(crossing_record_ok 2>&1)"; then
        echo "✗ The crossing record cannot be rewritten: $out"
        return 1
    fi
    # The body ends with a newline, which a command substitution would
    # strip: a marker after it keeps it.
    if ! body="$(python3 -c "$CROSS_PY_BODY" phase "$CROSS_RECORD" "$step" "$dump" 2>&1 && printf x)"; then
        echo "✗ The crossing record $CROSS_RECORD cannot be read and rewritten at step"
        echo "  $step: ${body%x}. It is left as it is."
        return 1
    fi
    body="${body%x}"
    if ! out="$(python3 -c "$CROSS_PY_BODY" check "$body" 2>&1)"; then
        echo "✗ The record built for step $step is not valid ($out); nothing is written."
        return 1
    fi
    if ! state_write 600 "$CROSS_RECORD" "$body"; then
        echo "✗ Could not write the crossing record $CROSS_RECORD at step $step."
        return 1
    fi
    [ "$step" != checkpointed ] || CHECKPOINT_WRITE_OK=1
    log="$(captua_env TEST_DURABLE_LOG)"
    [ -z "$log" ] || printf 'phase %s%s\n' "$step" "${2:+ dump $2}" >> "$log"
    if [ "$KILL_AT" = "term:$step" ]; then
        kill -TERM $$
    fi
    return 0
}

# crossing_refuse <line>...: print the lines and end the run, changing
# nothing.
crossing_refuse() {
    local line
    for line in "$@"; do echo "$line"; done
    echo "  Nothing has been changed; the crossing record ($CROSS_RECORD) is kept."
    exit 1
}

# crossing_unresolved <step>: the refusal for a record at migrating or
# starting (see the rule above).
crossing_unresolved() {
    echo "✗ The install of the crossed checkout ($CROSS_TARGET) stopped before its"
    echo "  success checkpoint (step: $1), so this update will not run."
    if [ "$1" = migrating ]; then
        echo "  The migration had begun: the database may be migrated or partly migrated."
    else
        echo "  The new version was started, or was about to be, and may have saved data."
    fi
    echo "  The backup taken with the backend stopped, before the migration, is:"
    echo "      ${CROSS_DUMP:-(not recorded)}"
    echo "  bound to crossed-merge: the database of $CROSS_OLD, the version before the"
    echo "  crossing. The code is $CROSS_TARGET."
    echo "  The ways out:"
    echo "    • restore that backup by hand (the database only; the code stays on"
    echo "      $CROSS_TARGET), then install again;"
    echo "    • roll back across the merge, to the previous checkout kept at"
    echo "      $CROSS_PRE_DIR:"
    echo "          sudo $SCRIPT_DIR/rollback-across-merge.sh"
    echo "  Nothing has been changed; the crossing record ($CROSS_RECORD) is kept."
    exit 1
}

# crossing_check: the rules above, up to the choice between an ordinary
# update and a crossed install (CROSSED=1). Every other outcome ends the run.
crossing_check() {
    local out step deployed sentinel img
    crossing_absent "$CROSS_RECORD" && return 0
    if ! out="$(crossing_record_ok 2>&1)"; then
        crossing_refuse "✗ The crossing record cannot be used: $out"
    fi
    if [ "$(head -n 1 "$CROSS_RECORD" 2>/dev/null)" != "captua-crossing 6" ]; then
        crossing_refuse "✗ $CROSS_RECORD is a crossing record this script cannot use: its first" \
            "  line is not 'captua-crossing 6'. See: sudo cat $CROSS_RECORD"
    fi
    CROSS_ROOT="$(crossing_field root)"
    CROSS_ROOT_ID="$(crossing_field rootid)"
    CROSS_NEW="$(crossing_field new)"
    CROSS_NEW_ID="$(crossing_field newid)"
    CROSS_PRE_DIR="$(crossing_field pre)"
    CROSS_OLD="$(crossing_field old)"
    CROSS_TARGET="$(crossing_field target)"
    CROSS_FLAG="$(crossing_field flag)"
    CROSS_DUMP="$(crossing_field dump)"
    step="$(crossing_field step)"
    if [ "$RESOLVE_FORWARD" -eq 1 ]; then
        crossing_refuse "✗ --resolve-forward does not apply while a crossing record exists" \
            "  ($CROSS_RECORD, step: $step)."
    fi
    case "$step" in
        crossed|installing|migrating|starting|checkpointed) ;;
        building|copying|exchanging|renaming|discarding|discarded)
            crossing_refuse "✗ An update that crosses this unit to the merged layout was stopped" \
                "  part-way (step: $step), so this update will not run. The bridge's" \
                "  update.sh, in the previous checkout, settles it:" \
                "      sudo ${CROSS_PRE_DIR:-$PROJECT_ROOT.pre-merge}/scripts/update.sh" ;;
        *)
            crossing_refuse "✗ $CROSS_RECORD names a step this script does not know ('$step')." ;;
    esac
    if [ -z "$CROSS_ROOT" ] || [ "$CROSS_ROOT" != "$(crossing_physical "$PROJECT_ROOT")" ] \
            || [ -L "$PROJECT_ROOT" ] \
            || [ "$CROSS_NEW" != "$CROSS_ROOT.new" ] || [ "$CROSS_PRE_DIR" != "$CROSS_ROOT.pre-merge" ] \
            || [ -z "$CROSS_OLD" ] || [ -z "$CROSS_TARGET" ] \
            || ! crossing_id_wellformed "$CROSS_ROOT_ID" || ! crossing_id_wellformed "$CROSS_NEW_ID"; then
        crossing_refuse "✗ $CROSS_RECORD is a crossing record this script cannot use for" \
            "  $PROJECT_ROOT: its root, new or pre paths are not this checkout's, or an" \
            "  identity is empty or not a UUID:inode:generation (step: $step). See:" \
            "      sudo cat $CROSS_RECORD"
    fi
    crossing_id_is "$CROSS_ROOT" "$CROSS_NEW_ID" \
        || crossing_refuse "✗ $CROSS_ROOT is not the new checkout the crossing made (its identity" \
            "  is $(crossing_id "$CROSS_ROOT" || echo unreadable), the record says $CROSS_NEW_ID; step: $step)."
    [ "$(crossing_head "$CROSS_ROOT")" = "$CROSS_TARGET" ] \
        || crossing_refuse "✗ $CROSS_ROOT is not at the crossing's target $CROSS_TARGET (HEAD is" \
            "  $(crossing_head "$CROSS_ROOT" | grep . || echo unreadable); step: $step)."
    crossing_absent "$CROSS_NEW" \
        || crossing_refuse "✗ $CROSS_NEW exists, and a completed crossing leaves none (step: $step)."
    crossing_id_is "$CROSS_PRE_DIR" "$CROSS_ROOT_ID" \
        || crossing_refuse "✗ $CROSS_PRE_DIR is not the previous checkout the crossing kept: it is" \
            "  missing, not a real directory, or its identity is not $CROSS_ROOT_ID (step: $step)."
    [ "$(crossing_head "$CROSS_PRE_DIR")" = "$CROSS_OLD" ] \
        || crossing_refuse "✗ $CROSS_PRE_DIR is not at the previous commit $CROSS_OLD (HEAD is" \
            "  $(crossing_head "$CROSS_PRE_DIR" | grep . || echo unreadable); step: $step)."
    [ "$CROSS_FLAG" = crossing ] \
        || crossing_refuse "✗ The crossing record does not say the crossing set the start flag" \
            "  (flag: ${CROSS_FLAG:-none}; step: $step)."
    case "$step" in
        migrating|starting) crossing_unresolved "$step" ;;
        checkpointed)
            deployed="$(tr -d '[:space:]' < "$LAST_DEPLOYED_SHA_FILE" 2>/dev/null || true)"
            sentinel="$(tr -d '[:space:]' < "$SHA_FILE" 2>/dev/null || true)"
            # The checkpoint counts only once it is durable: the record
            # synced, with its directory, before anything is finished.
            if ! state_sync "$CROSS_RECORD"; then
                crossing_refuse "✗ The crossing record is at step: checkpointed, but it" \
                    "  could not be made durable (the fsync of $CROSS_RECORD or its" \
                    "  directory failed), so the checkpoint is not trusted. The previous" \
                    "  checkout is kept at $CROSS_PRE_DIR."
            fi
            if [ "$deployed" = "$CROSS_TARGET" ] && crossing_absent "$UNRESOLVED_FLAG" \
                    && [ "$sentinel" = crossed-merge ] && backend_healthy; then
                echo "→ The install of $CROSS_TARGET stopped after its checkpoint (step: checkpointed):"
                echo "  it answered /health and was recorded as deployed. Recording its frontend"
                echo "  image, then removing the crossing record..."
                # Every record the success path writes, before the crossing
                # record goes: last-deployed-frontend naming the running
                # image. The record is removed only once it does: an image
                # that cannot be read (a failed lookup, or no frontend
                # container: captua can answer /health with the frontend
                # container gone, since check-stack-health.sh checks it at
                # startup only) stops the run with the crossing record kept,
                # and a later run completes it.
                img="$(frontend_image_id || true)"
                if [ -z "$img" ]; then
                    echo "✗ The running frontend image could not be read, so it cannot be"
                    echo "  recorded in $LAST_DEPLOYED_FRONTEND_FILE. The unit runs $CROSS_TARGET;"
                    echo "  the crossing record is kept. Check the frontend container"
                    echo "  (docker compose ps), then run this again."
                    exit 1
                fi
                if ! state_write 644 "$LAST_DEPLOYED_FRONTEND_FILE" "sha: $CROSS_TARGET"$'\n'"image: $img"$'\n'; then
                    echo "✗ Could not write $LAST_DEPLOYED_FRONTEND_FILE. The unit runs"
                    echo "  $CROSS_TARGET; the crossing record is kept. Run this again."
                    exit 1
                fi
                if ! crossing_record_remove; then
                    echo "✗ Could not remove $CROSS_RECORD. The unit runs $CROSS_TARGET; run this"
                    echo "  again."
                    exit 1
                fi
                echo "  ✓ Done. The unit runs $CROSS_TARGET; the previous checkout is kept at"
                echo "    $CROSS_PRE_DIR."
                exit 0
            fi
            crossing_refuse "✗ The crossing record is at step: checkpointed, but the install is not" \
                "  in the state a checkpoint leaves: last-deployed-SHA ${deployed:-none} (the target is" \
                "  $CROSS_TARGET), the start flag $(crossing_absent "$UNRESOLVED_FLAG" && echo absent || echo present)," \
                "  pre-update-SHA ${sentinel:-none}, the backend $(backend_healthy && echo healthy || echo 'not healthy')." \
                "  The previous checkout is kept at $CROSS_PRE_DIR." ;;
    esac
    # crossed or installing: the install runs, from the start.
    if [ -e "$UNRESOLVED_FILE" ] || [ -L "$UNRESOLVED_FILE" ]; then
        echo "✗ $UNRESOLVED_FILE exists beside the crossing record (step: $step), so this"
        echo "  update will not run. It recorded:"
        sed -e '/^rollback-command:/d' -e 's/^/      /' "$UNRESOLVED_FILE" 2>/dev/null || echo "      (the record could not be read)"
        echo "  The crossed install writes no such record; it is not this install's."
        echo "  The previous checkout, before the merge, is kept at $CROSS_PRE_DIR."
        echo "  Nothing has been changed; the crossing record ($CROSS_RECORD) is kept."
        exit 1
    fi
    if crossing_absent "$UNRESOLVED_FLAG"; then
        crossing_refuse "✗ The crossing record is at step: $step, but the start flag" \
            "  ($UNRESOLVED_FLAG) is missing."
    fi
    CROSSED=1
}
# A rollback across the merge (rollback-across-merge.sh) that stopped
# part-way keeps its record in /etc/captua until it is resolved; while it
# exists this script refuses before anything changes, whatever else it
# finds. The rollback script is in the merged checkout: here, or at
# <root>.post-merge once the checkouts have been exchanged.
# A record at done is finished business, removed here in the states
# across_done_settle names (below), and this run goes on.
# ---------------------------------------------------------------------------
# A rollback across the merge left at done. rollback-across-merge.sh writes
# its record at done once the old version answers /health and is recorded as
# deployed, then removes, each durably and in this order, the crossing
# record it undid, the crossed-merge sentinel (pre-update-SHA) and the
# record itself. A record at done is finished business: across_done_settle
# finishes what done left, in done's order, in either of two states, and
# returns 0 then (ACROSS_DONE_STATE a or b), or when there is no record or it
# is not at done; it returns 1, the record kept and the reason in
# ACROSS_DONE_ERR, otherwise:
#   (a) The old checkout (the record's preid) at the record's root, at its
#       old commit; last-deployed-SHA that commit; captua healthy; and no
#       crossing record, or the one this rollback undid (its newid the
#       record's rootid, its target the record's merged). That crossing
#       record, then the sentinel when it reads crossed-merge, then the
#       record are removed.
#   (b) A crossing record at crossed whose rootid is the record's preid,
#       whose old is the record's old and whose pre is the record's pre,
#       with that checkout there at that commit, and last-deployed-SHA the
#       old commit: the bridge has crossed again from the checkout the
#       rollback restored, and that crossing is not this rollback's to
#       remove; the record is removed. This depends on the bridge leaving
#       last-deployed-SHA as it was while it crosses: 0f4b969:scripts/
#       update.sh ends a crossing with exit 3 at line 3511, before any write
#       of it, and writes it only at line 2921 (--resolve-forward) and line
#       4164 (an update that completes).
# The files it reads and removes are named here, once, for the three
# scripts that carry this block (update.sh, rollback-update.sh,
# rollback-across-merge.sh). The records are read with rollback-across-
# merge.sh's checks (no symlinks, this user's, 0600 in a 0700 directory, the
# exact header and fields). It uses crossing_id_is, crossing_head,
# crossing_absent, backend_healthy and state_remove.
# ---------------------------------------------------------------------------
# Before the rename phase, rename_preflight reads these records under their
# old names too (scripts/captua-names.sh), and refuses a crossing record, or
# a rollback-across-merge record not at done: such a unit takes 0.3.1 first.
ACROSS_RECORD="/etc/captua/rollback-across-merge"
ACROSS_CROSS_RECORD="/etc/captua/crossing"
ACROSS_DEPLOYED_FILE="/var/lib/captua/backups/last-deployed-SHA"
ACROSS_SENTINEL_FILE="/var/lib/captua/backups/pre-update-SHA"
ACROSS_DONE_PY='
import os, re, stat, sys
def ok_file(f):
    d = os.path.dirname(f)
    sd, sf = os.lstat(d), os.lstat(f)
    if not stat.S_ISDIR(sd.st_mode) or sd.st_uid != os.geteuid() or stat.S_IMODE(sd.st_mode) != 0o700:
        sys.exit("%s must be a directory (not a symlink) owned by uid %d with mode 0700" % (d, os.geteuid()))
    if not stat.S_ISREG(sf.st_mode) or sf.st_uid != os.geteuid() or stat.S_IMODE(sf.st_mode) != 0o600:
        sys.exit("%s must be a regular file (not a symlink) owned by uid %d with mode 0600" % (f, os.geteuid()))
FIELDS = ["step", "rule", "crossing", "root", "rootid", "pre", "post", "preid",
          "old", "merged", "dump", "digest", "image", "flag",
          "dbname", "dbuser", "dbhost", "dbport", "envkeep"]
ID = re.compile(r"[^:\s]+:[0-9]+:[0-9]+\Z")
SHA = re.compile(r"[0-9a-f]{40,64}\Z")
rec, cross = sys.argv[1], sys.argv[2]
try:
    ok_file(rec)
    text = open(rec, encoding="utf-8").read()
    if text.endswith("\n"):
        text = text[:-1]
    lines = text.split("\n")
    if lines[0] != "captua-rollback-across-merge 1" or len(lines) != len(FIELDS) + 1:
        sys.exit("%s is not a rollback record this script reads" % rec)
    v = {}
    for key, line in zip(FIELDS, lines[1:]):
        k, sep, value = line.partition(" ")
        if k != key or not sep or not value or " " in value or "\r" in value:
            sys.exit("%s: the line %r is not the field %s" % (rec, line, key))
        v[key] = value
    if v["step"] != "done":
        print("notdone")
        sys.exit(0)
    if not ID.match(v["preid"]) or not ID.match(v["rootid"]) or not SHA.match(v["old"]) \
            or not SHA.match(v["merged"]) or v["pre"] != v["root"] + ".pre-merge":
        sys.exit("%s names no valid checkouts" % rec)
    out = [v["root"], v["pre"], v["preid"], v["old"], v["rootid"], v["merged"]]
    if os.path.lexists(cross):
        ok_file(cross)
        ctext = open(cross, encoding="utf-8").read()
        if ctext.endswith("\n"):
            ctext = ctext[:-1]
        clines = ctext.split("\n")
        if clines[0] != "captua-crossing 6":
            sys.exit("%s is not a crossing record this script reads" % cross)
        c = {}
        for line in clines[1:]:
            k, sep, value = line.partition(" ")
            if sep and k not in c:
                c[k] = value
        out += ["crossing"] + [c.get(k) or "-" for k in ("step", "rootid", "old", "pre", "newid", "target")]
    else:
        out += ["nocrossing", "-", "-", "-", "-", "-", "-"]
    print(" ".join(out))
except (OSError, UnicodeError) as e:
    sys.exit(str(e))
'
ACROSS_DONE_ERR=""
ACROSS_DONE_STATE=""
across_done_settle() {
    local out root pre preid old rootid merged has step c_rootid c_old c_pre c_newid c_target deployed
    ACROSS_DONE_ERR=""; ACROSS_DONE_STATE=""
    crossing_absent "$ACROSS_RECORD" && return 0
    if ! out="$(python3 -c "$ACROSS_DONE_PY" "$ACROSS_RECORD" "$ACROSS_CROSS_RECORD" 2>&1)"; then
        ACROSS_DONE_ERR="$out"
        return 1
    fi
    [ "$out" != notdone ] || return 1
    read -r root pre preid old rootid merged has step c_rootid c_old c_pre c_newid c_target <<< "$out"
    deployed="$(tr -d '[:space:]' < "$ACROSS_DEPLOYED_FILE" 2>/dev/null || true)"
    if crossing_id_is "$root" "$preid" && [ "$(crossing_head "$root")" = "$old" ] \
            && [ "$deployed" = "$old" ] \
            && { [ "$has" = nocrossing ] || { [ "$c_newid" = "$rootid" ] && [ "$c_target" = "$merged" ]; }; } \
            && backend_healthy; then
        if [ "$has" = crossing ] && ! state_remove "$ACROSS_CROSS_RECORD"; then
            ACROSS_DONE_ERR="could not remove $ACROSS_CROSS_RECORD"
            return 1
        fi
        if [ "$(tr -d '[:space:]' < "$ACROSS_SENTINEL_FILE" 2>/dev/null)" = crossed-merge ] \
                && ! state_remove "$ACROSS_SENTINEL_FILE"; then
            ACROSS_DONE_ERR="could not remove $ACROSS_SENTINEL_FILE"
            return 1
        fi
        ACROSS_DONE_STATE=a
    elif [ "$has" = crossing ] && [ "$step" = crossed ] && [ "$c_rootid" = "$preid" ] \
            && [ "$c_old" = "$old" ] && [ "$c_pre" = "$pre" ] && crossing_id_is "$pre" "$preid" \
            && [ "$(crossing_head "$pre")" = "$old" ] && [ "$deployed" = "$old" ]; then
        ACROSS_DONE_STATE=b
    else
        ACROSS_DONE_ERR="the rollback record is at done, but the unit is in neither state that finishes it (see across_done_settle)"
        return 1
    fi
    if ! state_remove "$ACROSS_RECORD"; then
        ACROSS_DONE_ERR="could not remove $ACROSS_RECORD"
        ACROSS_DONE_STATE=""
        return 1
    fi
    echo "→ A rollback across the merge to $old had finished; what its done phase left is removed."
}
# A handed-over run skips the checks below, up to the banner: the previous
# update.sh made them before it pulled, and found no record that stops an
# update, and no crossing (a crossed install does not pull, so it never hands
# over).
# The rename phase's record (see rename_load): whether this unit still has
# its old names, and whether an install after the phase is under way. A
# stopped install refuses here (rename_check).
rename_load
rename_reexec_accept
rename_check
[ "$HANDOVER_IN" -eq 1 ] || across_done_settle || true
if [ "$HANDOVER_IN" -ne 1 ] && { [ -e "$ACROSS_RECORD" ] || [ -L "$ACROSS_RECORD" ]; }; then
    across="$SCRIPT_DIR/rollback-across-merge.sh"
    [ ! -f "$(crossing_physical "$PROJECT_ROOT").post-merge/scripts/rollback-across-merge.sh" ] \
        || across="$(crossing_physical "$PROJECT_ROOT").post-merge/scripts/rollback-across-merge.sh"
    echo "✗ A rollback across the merge stopped part-way ($ACROSS_RECORD, phase:"
    echo "  $(sed -n 's/^step //p' "$ACROSS_RECORD" 2>/dev/null | head -n 1 | grep . || echo unreadable)), so this update will not run. That script resolves it:"
    echo "      sudo $across --resume-after-restore"
    echo "  Run without --resume-after-restore, it prints the phase, the backup and"
    echo "  the ways out."
    [ -z "$ACROSS_DONE_ERR" ] || echo "  ($ACROSS_DONE_ERR.)"
    echo "  Nothing has been changed."
    exit 1
fi
[ "$HANDOVER_IN" -eq 1 ] || crossing_check

# An earlier update was left unresolved (see UNRESOLVED_FILE). Refuse before
# anything is fetched, built, stopped or written. The record's kinds:
#   started-failed  the new version was started and the update then failed;
#                   the database is migrated for it (the default for a record
#                   with no kind field)
#   restore-failed  the automatic database restore failed after the database
#                   had been dropped; only the rollback can repair it
#   restore-refused the automatic restore was refused before anything was
#                   dropped; the database is as the migration left it
#   migrated-not-restored
#                   a migration began and the code was not moved back (the
#                   restore failed, or the run was cut off)
record_field() {
    sed -n "s/^$1: //p" "$UNRESOLVED_FILE" 2>/dev/null | head -n 1
}
UNRESOLVED_KIND=""
# A crossed install (crossing_check, above) owns the flag: the crossing set
# it, and no record goes with it.
# So does the rename record, from the phase to the end of the install after it.
if [ "$HANDOVER_IN" -ne 1 ] && [ "$CROSSED" -ne 1 ] && ! { rename_present "$RENAME_RECORD" && [ "$RENAME_INSTALL" != done ]; } && ! { [ -e "$UNRESOLVED_FILE" ] || [ -L "$UNRESOLVED_FILE" ]; } && [ -e "$UNRESOLVED_FLAG" ]; then
    echo "✗ $UNRESOLVED_FLAG exists without its record, so this update will not run."
    echo "  An earlier update or rollback could not write $UNRESOLVED_FILE, or it"
    echo "  was removed by hand. While the flag exists systemd does not start captua."
    echo "  Find out which version the code is on and whether the database matches"
    echo "  it (that run's output, systemctl status captua) before going on. When"
    echo "  they agree, remove the flag and run this again:"
    echo "      sudo rm $UNRESOLVED_FLAG"
    exit 1
fi
if [ "$HANDOVER_IN" -ne 1 ] && { [ -e "$UNRESOLVED_FILE" ] || [ -L "$UNRESOLVED_FILE" ]; }; then
    UNRESOLVED_KIND="$(record_field kind)"
    [ -n "$UNRESOLVED_KIND" ] || UNRESOLVED_KIND=started-failed
fi
if [ -n "$UNRESOLVED_KIND" ] && [ "$RESOLVE_FORWARD" -ne 1 ]; then
    echo "✗ An earlier update was left unresolved, so this update will not run."
    echo ""
    if [ "$UNRESOLVED_KIND" = restore-refused ]; then
        echo "  That update failed after its migration, and the database restore was"
        echo "  refused ($(record_field refused-because)): nothing was dropped, and the"
        echo "  database is as the migration left it, while the code is back on"
        echo "  code-commit below. The unit was left stopped. It recorded, in"
        echo "  $UNRESOLVED_FILE:"
    elif [ "$UNRESOLVED_KIND" = restore-failed ] && [ "$(record_field recorded-by)" = rollback-update.sh ]; then
        echo "  A rollback dropped the database and did not finish loading its backup"
        echo "  (it failed or was cut off): the database may be empty or partly"
        echo "  restored. The unit was left stopped. It recorded, in"
        echo "  $UNRESOLVED_FILE:"
    elif [ "$UNRESOLVED_KIND" = restore-failed ]; then
        echo "  That update failed, and restoring the database from its backup then"
        echo "  failed too: the database may be empty or partly restored. The unit"
        echo "  was left stopped. It recorded, in $UNRESOLVED_FILE:"
    elif [ "$UNRESOLVED_KIND" = migrated-not-restored ]; then
        echo "  That update failed after its migration began (or was cut off during"
        echo "  it), and the code was not moved back: code-commit below is where the"
        echo "  checkout is. The database may be migrated or partly migrated. The unit"
        echo "  was left stopped. It recorded, in $UNRESOLVED_FILE:"
    else
        echo "  That update started the new version and then failed: the code is the"
        echo "  new version's, and the database is migrated for it."
        if [ -e "$UNRESOLVED_FLAG" ]; then
            echo "  The unit was left stopped."
        fi
        echo "  It recorded, in $UNRESOLVED_FILE:"
    fi
    sed 's/^/      /' "$UNRESOLVED_FILE" 2>/dev/null || echo "      (the record could not be read)"
    if [ ! -e "$UNRESOLVED_FLAG" ]; then
        echo "  ⚠ The unit was NOT kept stopped: there is no start flag"
        echo "    ($UNRESOLVED_FLAG), so captua may have run since, on a reboot or a"
        echo "    restart, and may have taken writes that a rollback would discard."
    fi
    rec_mtime="$(stat -c %Y "$UNRESOLVED_FILE" 2>/dev/null || stat -f %m "$UNRESOLVED_FILE" 2>/dev/null || echo "")"
    if [ -n "$rec_mtime" ]; then
        rec_age=$(( $(date +%s) - rec_mtime ))
        echo "  The record is $((rec_age / 3600))h $(((rec_age % 3600) / 60))m old."
        # From the second after the record: the failed version's own start
        # can share the second the record was written in.
        if rec_starts="$(journalctl -u captua --since "@$((rec_mtime + 1))" -o cat --no-pager 2>/dev/null)"; then
            if printf '%s\n' "$rec_starts" | grep -q 'Started captua[.]service'; then
                echo "  ⚠ captua HAS been started since it was written (journal): the unit may"
                echo "    have run on code and data that do not agree. Check before choosing."
            else
                echo "  captua has not been started since it was written (journal)."
            fi
        else
            echo "  Whether captua has been started since could not be read from the journal."
        fi
    fi
    echo ""
    if [ "$UNRESOLVED_KIND" = restore-failed ] || [ "$UNRESOLVED_KIND" = restore-refused ]; then
        echo "  The way forward is to restore the database from that backup, with:"
        echo "       $(record_field rollback-command)"
        echo "  It removes this record when it succeeds."
    else
        echo "  Two ways forward:"
        echo "  1. Return to the previous version, code and database:"
        echo "       $(record_field rollback-command)"
        echo "     It discards everything written since that backup. It removes this"
        echo "     record when it succeeds."
        echo "     (If the checkout has modified files, clear them first: the rollback"
        echo "     refuses a checkout with local changes.)"
        echo "  2. Keep the failed version, once whatever stopped it is fixed:"
        echo "       sudo $SCRIPT_DIR/update.sh --resolve-forward"
        echo "     It checks that the code is that version and that the database is at"
        echo "     its migration head, records it as deployed and starts it. To deploy"
        echo "     a fixed commit instead of starting this one, add --no-start, then"
        echo "     run update.sh as usual."
    fi
    exit 1
fi
if [ "$HANDOVER_IN" -ne 1 ] && [ "$RESOLVE_FORWARD" -eq 1 ] && [ -z "$UNRESOLVED_KIND" ]; then
    echo "✗ --resolve-forward: there is no unresolved update to resolve"
    echo "  ($UNRESOLVED_FILE does not exist)."
    exit 2
fi
if [ "$RESOLVE_FORWARD" -eq 1 ] && { [ "$UNRESOLVED_KIND" = restore-failed ] || [ "$UNRESOLVED_KIND" = restore-refused ]; }; then
    echo "✗ --resolve-forward cannot resolve this record (kind: $UNRESOLVED_KIND)."
    echo "  The database restore failed, so there is no version to keep. Restore"
    echo "  the database with:"
    echo "       $(record_field rollback-command)"
    exit 1
fi

if [ "$HANDOVER_IN" -ne 1 ]; then
    echo "=========================================="
    echo " Digitization Toolkit — Update"
    echo "=========================================="
    echo ""
fi

# ---------------------------------------------------------------------------
# 0. Safety net. A failure after the code has moved puts the previous
#    version back (step 0a records it). Before the service is stopped, the
#    checkout, frontend image and pixi environment are put back under the
#    version still running. After, the stopped unit also gets its database
#    back from this run's dump if a migration began, and is started on the
#    previous version and checked against /health. The restarted NEW version
#    is never what the trap brings up: after a failed migration it refuses an
#    unmigrated schema and loops under Restart=on-failure.
# ---------------------------------------------------------------------------
SERVICE_STOPPED=0
UPDATE_OK=0
DB_STARTED_BY_US=0
# Set when step 0b discarded local modifications after saving them. The abort
# message must not then say "nothing changed" — same standard as NEH-215.
TREE_TOUCHED=0
MODS_DIR=""
# Set the moment anything changes container state before the service stop —
# the abort message must never claim "nothing changed" after that (NEH-215).
STACK_TOUCHED=0
DUMP_FILE=""
BACKUP_VERIFIED=0

# What this run has changed, so a failure undoes exactly that (see 0a).
# RESTORE_ARMED: the checkout may no longer be the version that is running —
# set just before the fast-forward, and before the build on --no-pull.
RESTORE_ARMED=0
BUILD_STARTED=0
PIXI_INSTALL_STARTED=0
MIGRATION_STARTED=0
# The dump a failed update restores (step 7, backend stopped), and whether the
# new version has served since step 8 started it.
RESTORE_DUMP=""
RESTORE_DUMP_VERIFIED=0
RESTORE_DB_NOT_DROPPED_WHY=""
NEW_STARTED_AT=""
NEW_SERVED=0
MIGRATED_REVISION=""
# Filled in by step 0a.
RESTORE_SHA=""
RESTORE_SHA_SOURCE=""
SAVED_FRONTEND_IMAGE=""
SAVED_FRONTEND_TAG=""
FRONTEND_IMAGE=""
NEW_LOCK_DIGEST=""
# What the restore did and did not do, printed together at the end.
RESTORED_LINES=""
NOT_RESTORED_LINES=""
CODE_RESTORED=0
ROLLBACK_CMD="sudo $SCRIPT_DIR/rollback-update.sh"

note_restored()    { RESTORED_LINES="${RESTORED_LINES}    • $1"$'\n'; }
note_not_restored() { NOT_RESTORED_LINES="${NOT_RESTORED_LINES}    • $1"$'\n'; }

# Test only (see the header): fail here when CAPTUA_UPDATE_FAIL_AT names this point.
fail_point() {
    if [ "$FAIL_AT" = "$1" ]; then
        echo "✗ CAPTUA_UPDATE_FAIL_AT=$1: failing here on purpose (test only)."
        exit 1
    fi
}

file_digest() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" 2>/dev/null | cut -d' ' -f1
    else
        shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1
    fi
}

# lock_digest_at <commit>: digest of backend/pixi.lock in that commit's tree;
# empty when the commit or the file cannot be read.
lock_digest_at() {
    [ -n "$1" ] || return 1
    run_as_repo_owner git -C "$PROJECT_ROOT" cat-file -e "$1:backend/pixi.lock" 2>/dev/null || return 1
    if command -v sha256sum >/dev/null 2>&1; then
        run_as_repo_owner git -C "$PROJECT_ROOT" show "$1:backend/pixi.lock" 2>/dev/null | sha256sum | cut -d' ' -f1
    else
        run_as_repo_owner git -C "$PROJECT_ROOT" show "$1:backend/pixi.lock" 2>/dev/null | shasum -a 256 | cut -d' ' -f1
    fi
}

# The name Compose tags the frontend build with. The frontend service has no
# image: key, so the name is implicit (<project>-frontend), and not every
# Compose version reports an implicit name from `config --images`: the bench
# unit's v5.3.1 does. Asked three ways, in order: `config --images frontend`;
# the image reference the running frontend container was created from
# (.Config.Image, which Compose sets to that same name); and <project>-frontend
# from the project name Compose itself resolved (`config`'s name: line, already
# normalised from COMPOSE_PROJECT_NAME or the directory). Empty if none answers.
frontend_image_name() {
    local name cid project
    name="$($COMPOSE config --images frontend 2>/dev/null | head -n 1)"
    if [ -z "$name" ]; then
        cid="$($COMPOSE ps -q frontend 2>/dev/null | head -n 1)"
        [ -n "$cid" ] && name="$(docker container inspect --format '{{.Config.Image}}' "$cid" 2>/dev/null)"
    fi
    case "$name" in sha256:*) name="" ;; esac
    if [ -z "$name" ]; then
        project="$($COMPOSE config 2>/dev/null | sed -n 's/^name: *//p' | head -n 1)"
        [ -n "$project" ] && name="$project-frontend"
    fi
    printf '%s' "$name"
}


# wait_for_health [timeout-seconds]: poll backend_healthy until it holds or
# the timeout passes.
wait_for_health() {
    local timeout="${1:-$HEALTH_TIMEOUT}" start now
    start="$(date +%s)"
    while :; do
        if backend_healthy; then
            return 0
        fi
        now="$(date +%s)"
        if [ $((now - start)) -ge "$timeout" ]; then
            return 1
        fi
        sleep "$HEALTH_POLL"
    done
}

# flagged_index_entries: print "<tag> <path>" for every index entry marked
# assume-unchanged (a lowercase tag in `git ls-files -v`) or skip-worktree
# (S). Exit 2 when the listing failed. git does not report changes to such an
# entry, so tracked_files_modified cannot see them; rollback-update.sh
# refuses the same flags in its own preflight.
flagged_index_entries() {
    local all
    # git's output is held first, so a failed listing is not read as empty.
    all="$(run_as_repo_owner git -C "$PROJECT_ROOT" ls-files -v 2>/dev/null)" || return 2
    printf '%s\n' "$all" | grep '^[a-zS] '
    return 0
}

# Tracked files modified in the checkout? 0 clean, 1 modified, anything else
# a read that failed (treated as modified). A modified file is someone's
# work, and the restore will not discard it. The same refusal
# rollback-update.sh makes.
tracked_files_modified() {
    local rc=0
    # Working tree against HEAD, then the index against HEAD: `diff HEAD`
    # alone misses a change that is staged and then undone in the file.
    run_as_repo_owner git -C "$PROJECT_ROOT" diff HEAD --quiet 2>/dev/null || rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    run_as_repo_owner git -C "$PROJECT_ROOT" diff --cached HEAD --quiet 2>/dev/null || rc=$?
    return "$rc"
}

# Return the checkout to RESTORE_SHA by the mechanism rollback-update.sh
# uses (step 3 there): git as the checkout's owner, `checkout
# --no-overwrite-ignore -B <branch>` so the branch moves and HEAD stays
# attached, then HEAD and the tracked files verified rather than inferred
# from exit statuses. That script's functions are written against its own globals
# and it runs from a copy of itself outside the checkout, so they are not
# sourced from here.
restore_code() {
    local now branch rc keep
    if [ -z "$RESTORE_SHA" ]; then
        note_not_restored "code: there is no record of the version that was running, so the checkout was left where it is"
        return 1
    fi
    now="$(run_as_repo_owner git -C "$PROJECT_ROOT" rev-parse HEAD 2>/dev/null)"
    if [ -z "$now" ]; then
        note_not_restored "code: git could not read the checkout at $PROJECT_ROOT"
        return 1
    fi
    rc=0
    tracked_files_modified || rc=$?
    if [ "$rc" -ne 0 ]; then
        note_not_restored "code: the checkout has modified tracked files (or could not be read), and this script does not discard them; it is still on $now"
        return 1
    fi
    if [ "$now" = "$RESTORE_SHA" ]; then
        CODE_RESTORED=1
        note_restored "code: still on $RESTORE_SHA; the update had not moved it"
        return 0
    fi
    if [ "$now" != "$RESTORE_SHA" ]; then
        # The commit being left must stay reachable by name. On the pull path
        # it is the remote's; on --no-pull it may exist only here.
        if [ -z "$(run_as_repo_owner git -C "$PROJECT_ROOT" branch -r --contains "$now" 2>/dev/null)" ]; then
            keep="failed-update/$(date +%Y%m%d-%H%M%S)"
            if run_as_repo_owner git -C "$PROJECT_ROOT" branch "$keep" "$now" 2>/dev/null; then
                echo "  The new version $now is kept as branch '$keep'."
            else
                echo "  ⚠ Could not keep $now as a branch; note it down."
            fi
        fi
        branch="$(run_as_repo_owner git -C "$PROJECT_ROOT" symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
        if [ -n "$branch" ]; then
            run_as_repo_owner git -C "$PROJECT_ROOT" checkout --quiet --no-overwrite-ignore -B "$branch" "$RESTORE_SHA" || {
                note_not_restored "code: the checkout to $RESTORE_SHA failed (git says why above)"
                return 1
            }
        else
            run_as_repo_owner git -C "$PROJECT_ROOT" checkout --quiet --no-overwrite-ignore "$RESTORE_SHA" || {
                note_not_restored "code: the checkout to $RESTORE_SHA failed (git says why above)"
                return 1
            }
        fi
    fi
    now="$(run_as_repo_owner git -C "$PROJECT_ROOT" rev-parse HEAD 2>/dev/null)"
    if [ "$now" != "$RESTORE_SHA" ]; then
        note_not_restored "code: HEAD is at '${now:-unreadable}', not at $RESTORE_SHA"
        return 1
    fi
    rc=0
    tracked_files_modified || rc=$?
    if [ "$rc" -ne 0 ]; then
        note_not_restored "code: on $RESTORE_SHA, but the tracked files are not that commit's (or could not be read)"
        return 1
    fi
    CODE_RESTORED=1
    note_restored "code: $RESTORE_SHA ($RESTORE_SHA_SOURCE)"
    return 0
}

# Point the compose image name back at the image saved in 0a.
restore_frontend_image() {
    [ "$BUILD_STARTED" -eq 1 ] || return 0
    if [ -z "$SAVED_FRONTEND_IMAGE" ] || [ -z "$FRONTEND_IMAGE" ]; then
        note_not_restored "frontend image: no image was recorded before the rebuild, so '${FRONTEND_IMAGE:-the frontend image}' may be the new build. To rebuild it for the restored code: $COMPOSE build frontend (needs the npm registry)"
        return 1
    fi
    if docker tag "$SAVED_FRONTEND_IMAGE" "$FRONTEND_IMAGE" >/dev/null 2>&1; then
        note_restored "frontend image: $FRONTEND_IMAGE is $SAVED_FRONTEND_IMAGE again (also tagged $SAVED_FRONTEND_TAG)"
        return 0
    fi
    note_not_restored "frontend image: could not retag $SAVED_FRONTEND_IMAGE as $FRONTEND_IMAGE. By hand: docker tag ${SAVED_FRONTEND_TAG:-$SAVED_FRONTEND_IMAGE} $FRONTEND_IMAGE"
    return 1
}

# Reinstall the pixi environment for the restored lock, if this run
# reinstalled it for a different one.
restore_pixi() {
    local now_lock
    [ "$PIXI_INSTALL_STARTED" -eq 1 ] || return 0
    if [ "$CODE_RESTORED" -ne 1 ]; then
        note_not_restored "pixi environment: left as this update installed it, because the code was not restored"
        return 1
    fi
    now_lock="$(file_digest "$PROJECT_ROOT/backend/pixi.lock" || true)"
    if [ -n "$now_lock" ] && [ "$now_lock" = "$NEW_LOCK_DIGEST" ]; then
        note_restored "pixi environment: backend/pixi.lock is the same in both versions, so the environment already matches"
        return 0
    fi
    echo "→ Reinstalling the pixi environment for the restored backend/pixi.lock..."
    if ( cd "$PROJECT_ROOT/backend" && run_as_user "$PIXI_BIN" install --locked ); then
        note_restored "pixi environment: reinstalled for the restored backend/pixi.lock"
        return 0
    fi
    echo ""
    echo "  ⚠⚠ THE PIXI ENVIRONMENT COULD NOT BE REINSTALLED FOR THE RESTORED LOCK."
    echo "     backend/pixi.lock changed in this update, and putting the old"
    echo "     environment back needs the conda registry unless every package is"
    echo "     still in pixi's cache. If this unit is offline, that is why. Until it"
    echo "     is reinstalled the backend may not start."
    echo ""
    note_not_restored "pixi environment: reinstall for the restored lock FAILED (offline?). With internet: cd $PROJECT_ROOT/backend && sudo -u $CAPTUA_USER $PIXI_BIN install --locked"
    return 1
}

# Restore the dump taken in step 7 with the backend stopped (RESTORE_DUMP),
# never step 5's trial dump, as rollback-update.sh step 4 does: db container up,
# other sessions ended, the database dropped and recreated, the dump loaded
# with ON_ERROR_STOP, the container stopped again.
restore_database() {
    local i
    [ -n "$RESTORE_DUMP" ] && [ "$RESTORE_DUMP_VERIFIED" -eq 1 ] || return 1
    echo "→ Restoring the database from $RESTORE_DUMP ..."
    $COMPOSE up -d db || return 1
    for i in $(seq 1 30); do
        if $COMPOSE exec -T db pg_isready -U "$DATABASE_USER" -d "$DATABASE_NAME" >/dev/null 2>&1; then
            break
        fi
        [ "$i" -lt 30 ] || return 1
        sleep 2
    done
    # Nothing may write between here and the end of the load: a backend found
    # now is refused, with nothing dropped.
    if ! backend_fully_stopped; then
        echo "  ✗ A backend is running; the database was NOT dropped."
        RESTORE_DB_NOT_DROPPED_WHY="a backend was running"
        return 1
    fi
    # The record goes down before the irreversible step, so that a run killed
    # in the middle of it (a signal, a power cut) still leaves one.
    write_unresolved_marker restore-failed || {
        echo "  ✗ Could not write $UNRESOLVED_FILE with its start flag and drop-in;"
        echo "    the database was NOT dropped."
        RESTORE_DB_NOT_DROPPED_WHY="the start guard (flag or drop-in) could not be put in place"
        return 1
    }
    $COMPOSE exec -T db psql -U "$DATABASE_USER" -d postgres -v ON_ERROR_STOP=1 \
        -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '$DATABASE_NAME' AND pid <> pg_backend_pid();" \
        >/dev/null || return 1
    $COMPOSE exec -T db psql -U "$DATABASE_USER" -d postgres -v ON_ERROR_STOP=1 \
        -c "DROP DATABASE IF EXISTS \"$DATABASE_NAME\";" \
        -c "CREATE DATABASE \"$DATABASE_NAME\" OWNER \"$DATABASE_USER\";" \
        >/dev/null || return 1
    ( set -o pipefail
      gunzip -c "$RESTORE_DUMP" | $COMPOSE exec -T db psql -U "$DATABASE_USER" -d "$DATABASE_NAME" -v ON_ERROR_STOP=1 >/dev/null ) || return 1
    $COMPOSE down --remove-orphans >/dev/null 2>&1 || true
    # Verified loaded, with the code already back (restore_code ran first):
    # code and database agree again.
    clear_unresolved_marker
    return 0
}

# A copy of rollback-update.sh outside the checkout, taken while scripts/ is
# still the new version's: the manual command printed on a failed restore has
# to name a script the restore cannot have replaced. Same path and same
# tmp-and-rename as rollback-update.sh's own copy.
keep_rollback_copy() {
    if cp "$SCRIPT_DIR/rollback-update.sh" "$ROLLBACK_SCRIPT_COPY.tmp" 2>/dev/null \
            && chmod 755 "$ROLLBACK_SCRIPT_COPY.tmp" 2>/dev/null \
            && mv -f "$ROLLBACK_SCRIPT_COPY.tmp" "$ROLLBACK_SCRIPT_COPY" 2>/dev/null; then
        ROLLBACK_CMD="sudo $ROLLBACK_SCRIPT_COPY --project-root=$PROJECT_ROOT --yes $RESTORE_DUMP"
    else
        rm -f "$ROLLBACK_SCRIPT_COPY.tmp" 2>/dev/null || true
        ROLLBACK_CMD="sudo $SCRIPT_DIR/rollback-update.sh --yes $RESTORE_DUMP"
    fi
}

print_restore_summary() {
    echo ""
    if [ -n "$RESTORED_LINES" ]; then
        echo "  Restored to the previous version:"
        printf '%s' "$RESTORED_LINES"
    fi
    if [ -n "$NOT_RESTORED_LINES" ]; then
        echo "  NOT restored:"
        printf '%s' "$NOT_RESTORED_LINES"
    fi
    if [ "$PIXI_INSTALL_STARTED" -eq 1 ] || [ "$BUILD_STARTED" -eq 1 ]; then
        echo "  Not undone: the CHDK USB rule and the rclone install (steps 4b and 4c)"
        echo "  if they ran; both leave the running service alone."
    fi
    if [ -n "$MODS_DIR" ]; then
        echo "  Not put back: the local modifications set aside before the update,"
        echo "  saved in $MODS_DIR"
    fi
}

# Is the new backend fully stopped? The unit inactive or failed with no main
# process, and no uvicorn left for it (stop.sh, the unit's ExecStop, finds the
# backend by "uvicorn app.main:app" and SIGTERMs it, then SIGKILLs it after
# 2s). The bracket keeps pgrep from matching a command line that merely
# contains the pattern.
backend_fully_stopped() {
    local state pid
    state="$(systemctl show captua -p ActiveState --value 2>/dev/null)"
    case "$state" in inactive|failed) ;; *) return 1 ;; esac
    pid="$(systemctl show captua -p MainPID --value 2>/dev/null)"
    [ -z "$pid" ] || [ "$pid" = 0 ] || return 1
    ! pgrep -f '[u]vicorn app[.]main:app' >/dev/null 2>&1
}

wait_backend_stopped() {
    local i
    for i in $(seq 1 30); do
        backend_fully_stopped && return 0
        sleep 2
    done
    return 1
}

# The drop-in that keeps captua from starting while the flag exists. Written
# idempotently, root's, with a daemon-reload only when it changed.
ensure_unresolved_dropin() {
    local want
    want="$(printf '%s\n' \
        "# Written by scripts/update.sh. While $UNRESOLVED_FLAG exists an update" \
        "# was left unresolved (see $UNRESOLVED_FILE) and captua must not start." \
        "[Unit]" \
        "ConditionPathExists=!$UNRESOLVED_FLAG")"
    if [ "$(cat "$UNRESOLVED_DROPIN" 2>/dev/null)" != "$want" ]; then
        mkdir -p "$(dirname "$UNRESOLVED_DROPIN")" \
            && printf '%s\n' "$want" > "$UNRESOLVED_DROPIN.tmp" \
            && mv -f "$UNRESOLVED_DROPIN.tmp" "$UNRESOLVED_DROPIN" || return 1
    fi
    # Always: a drop-in already on disk but never loaded does nothing.
    systemctl daemon-reload
}

clear_unresolved_marker() {
    rm -f "$UNRESOLVED_FILE" "$UNRESOLVED_FLAG" 2>/dev/null || true
}

# The update page (scripts/update-page), served on port 80 by
# captua-system-helper while update.sh has the stack down. This script owns
# it; nothing else starts it. mark_update_page writes the marker the helper
# requires (root's, in /run) immediately before the deliberate stop of captua,
# so a crash of the backend before then, and systemd's restart of it, show
# nothing. show_update_page asks for the page once the stack is down.
# end_update_page stops it and removes the marker, immediately before every
# start of captua, so port 80 is free for nginx. show_update_page_if_unresolved
# runs on exit: with the unresolved flag left, the page stays up (or comes
# up) saying the update failed; otherwise a page this run wanted is stopped.
#
# Each call tolerates a helper without the verbs, or none, and never changes
# how the script ends. Since the update.sh that runs an update is the copy
# from before its pull, the page first appears on the update after the one
# that installs this code: from then on this script, the helper and start.sh
# all know the page, and so does any version a failed update restores.
mark_update_page() {
    ( umask 022; : > "$UPDATE_PAGE_MARKER" ) 2>/dev/null || true
}
show_update_page() {
    if [ -x "$SYSTEM_HELPER" ]; then
        "$SYSTEM_HELPER" update-page-start >/dev/null 2>&1 || true
    fi
    return 0
}
end_update_page() {
    if [ -x "$SYSTEM_HELPER" ]; then
        "$SYSTEM_HELPER" update-page-stop >/dev/null 2>&1 || true
    fi
    rm -f "$UPDATE_PAGE_MARKER" 2>/dev/null || true
}
show_update_page_if_unresolved() {
    if [ -e "$UNRESOLVED_FLAG" ]; then
        rm -f "$UPDATE_PAGE_MARKER" 2>/dev/null || true
        show_update_page
    elif [ -e "$UPDATE_PAGE_MARKER" ]; then
        end_update_page
    fi
    return 0
}

# write_unresolved_marker [started-failed|restore-failed|restore-refused|migrated-not-restored]
# Record the unresolved state (see UNRESOLVED_FILE): root's alone, 0600 from
# the start, written to a temporary name and renamed.
# The record, the flag and the drop-in, in that order of importance: the
# record is what update.sh refuses on, the flag what keeps captua from starting.
# Returns non-zero unless all three are in place, so a caller about to
# migrate or DROP refuses to without the start guard. The record is written
# even when the flag or the drop-in fails: it is what update.sh refuses on.
write_unresolved_marker() {
    local kind="${1:-started-failed}" head guard_ok=1
    head="$(run_as_repo_owner git -C "$PROJECT_ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"
    if ! ( mkdir -p "$UNRESOLVED_FLAG_DIR" && chmod 0700 "$UNRESOLVED_FLAG_DIR" \
            && ( umask 077; : > "$UNRESOLVED_FLAG" ) ) 2>/dev/null; then
        echo "  ⚠ Could not create $UNRESOLVED_FLAG: captua is NOT kept from starting."
        guard_ok=0
    fi
    if ! ensure_unresolved_dropin 2>/dev/null; then
        echo "  ⚠ Could not install $UNRESOLVED_DROPIN: captua is NOT kept from starting."
        guard_ok=0
    fi
    if ( umask 077
         {
             echo "kind: $kind"
             echo "code-commit: $head"
             if [ "$kind" = restore-failed ] || [ "$kind" = restore-refused ]; then
                 echo "dump-to-restore: $RESTORE_DUMP"
                 [ -z "$RESTORE_DB_NOT_DROPPED_WHY" ] || echo "refused-because: $RESTORE_DB_NOT_DROPPED_WHY"
             else
                 echo "failed-commit: $CURRENT_SHA"
                 # The commit a failure restores to and pre-update-SHA names,
                 # so the rollback accepts the record.
                 echo "restore-target: $RESTORE_SHA"
                 echo "migrated-revision: ${MIGRATED_REVISION:-(unknown)}"
             fi
             echo "dump: $RESTORE_DUMP"
             echo "rollback-command: $ROLLBACK_CMD"
             echo "recorded-at: $(date +%Y-%m-%dT%H:%M:%S%z)"
         } > "$UNRESOLVED_FILE.tmp" ) 2>/dev/null \
         && mv -f "$UNRESOLVED_FILE.tmp" "$UNRESOLVED_FILE" 2>/dev/null; then
        # An explicit status: this runs inside the EXIT trap, where bash 5 gives a
        # `return` with no argument the status from before the trap (the failed
        # update's), not the status of the line above it.
        [ "$guard_ok" -eq 1 ] && return 0
        return 1
    fi
    rm -f "$UNRESOLVED_FILE.tmp" 2>/dev/null || true
    return 1
}

# The code was restored to the previous version, and with it that version's
# scripts/update.sh. One older than the record does not know it, so it would
# not refuse: say so, loudly, where the record is written.
warn_if_restored_update_ignores_record() {
    grep -q 'unresolved-deployment' "$PROJECT_ROOT/scripts/update.sh" 2>/dev/null && return 0
    echo ""
    echo "  ⚠⚠⚠ DO NOT RUN scripts/update.sh ON THIS UNIT UNTIL THE ROLLBACK HAS SUCCEEDED."
    echo "      The code is back on $(run_as_repo_owner git -C "$PROJECT_ROOT" rev-parse HEAD 2>/dev/null || echo 'the previous version'),"
    echo "      whose update.sh predates the unresolved-deployment record: it will NOT"
    echo "      refuse, and would update over the broken database. The only way"
    echo "      forward is the rollback command above."
    echo ""
}

# The new version was started in step 8 and the update then failed. From its
# start it could take writes, and nothing on the unit can prove it did not: a
# handler commits before it responds, uvicorn logs the request only on the
# response, and stop.sh kills the backend 2s after asking it to stop. So the
# database is never restored automatically from here, and the code is not
# moved back either, because the old code cannot run over the migrated
# database. The caller stops the new version, fully, and leaves the unit
# stopped; this reports that state and writes the record.
report_started_failure() {
    echo ""
    echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
    echo "  UPDATE FAILED after the new version was started"
    echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
    echo ""
    if [ "$NEW_SERVED" -eq 1 ]; then
        echo "  The new version ($CURRENT_SHA) answered /health, and the update"
        echo "  failed after that."
    else
        echo "  The new version ($CURRENT_SHA) did not become healthy: the backend"
        echo "  did not answer /health."
    fi
    echo ""
    echo "  State of the unit:"
    if [ "$1" = stopped ]; then
        echo "    • captua service: STOPPED, with no backend process left running"
    else
        echo "    • captua service: asked to stop, but the backend was still running after"
        echo "      60s. Check: systemctl status captua"
    fi
    echo "    • code: the new version, $CURRENT_SHA (not moved back: the previous"
    echo "      code cannot run over the migrated database)"
    echo "    • database: migrated for the new version, NOT restored. The new"
    echo "      version was running and may have saved data that a restore would"
    echo "      discard, so this script does not restore it on its own."
    echo ""
    echo "  To return to the previous version, code and database, run:"
    echo "      $ROLLBACK_CMD"
    echo "  ⚠ That restores $RESTORE_DUMP,"
    echo "    taken with the backend stopped before the migration, and DISCARDS"
    echo "    everything written since, which may include writes the new version"
    echo "    accepted before it failed."
    if write_unresolved_marker; then
        echo "  Until this is resolved, update.sh refuses to run; the record is"
        echo "  $UNRESOLVED_FILE, and the rollback removes it when it succeeds."
    else
        echo "  ⚠ Could not write $UNRESOLVED_FILE. Do NOT run update.sh again"
        echo "    before the rollback: it would treat the previous version as current."
    fi
    echo ""
}

# The failure came after the service was stopped. Put the previous version
# back, component by component, and start it only when the code is back and,
# if a migration began, the database too: starting the new code after a failed
# migration is what left units looping on a backend that refuses an unmigrated
# schema while this script said they were online. Only for a failure before
# step 8 started the new version; after that, see report_started_failure.
restore_after_stop() {
    local db_ok=1
    if [ -n "$RESTORE_DUMP" ] && [ "$RESTORE_DUMP_VERIFIED" -eq 0 ]; then
        rm -f "$(partial_name "$RESTORE_DUMP")"
    fi
    if [ -n "$NEW_STARTED_AT" ]; then
        keep_rollback_copy
        systemctl stop captua 2>/dev/null || true
        if wait_backend_stopped; then
            $COMPOSE down --remove-orphans >/dev/null 2>&1 || true
            report_started_failure stopped
        else
            report_started_failure running
        fi
        return 0
    fi
    echo ""
    echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
    echo "  UPDATE FAILED — restoring the previous version"
    echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
    echo ""
    [ "$MIGRATION_STARTED" -eq 1 ] && keep_rollback_copy
    # Make sure nothing is up before anything moves under it. The unit is
    # stopped already; this also takes down any container still running.
    # --remove-orphans: containers from services dropped between releases must
    # go too, or they keep an endpoint on the project network and wedge the
    # restart (NEH-214).
    systemctl stop captua 2>/dev/null || true
    $COMPOSE down --remove-orphans >/dev/null 2>&1 || true

    if ! restore_code; then
        print_restore_summary
        echo ""
        echo "  ✗ The appliance has NOT been started: the code is not back on the"
        echo "    previous version, and starting what is checked out would run the"
        echo "    new version."
        if [ "$MIGRATION_STARTED" -eq 1 ]; then
            echo "    The database may be partly or fully migrated and has NOT been"
            echo "    restored. This run's backup is $RESTORE_DUMP. Once the reason the"
            echo "    code could not move is cleared, this restores code and database:"
            echo "      $ROLLBACK_CMD"
            if write_unresolved_marker migrated-not-restored; then
                echo "    Until then update.sh refuses to run; the record is"
                echo "    $UNRESOLVED_FILE."
            else
                echo "  ⚠ Could not write $UNRESOLVED_FILE. Do NOT run update.sh again"
                echo "    before the rollback."
            fi
            # The checkout may already be back on the previous commit, with
            # the failure after the move: then its update.sh is what is on
            # disk now.
            if [ "$(run_as_repo_owner git -C "$PROJECT_ROOT" rev-parse HEAD 2>/dev/null)" != "$CURRENT_SHA" ]; then
                warn_if_restored_update_ignores_record
            fi
        else
            echo "    The database was not changed by this update. To move the code"
            echo "    back by hand, then start the unit:"
            echo "      sudo -u $REPO_USER git -C $PROJECT_ROOT checkout -B <branch> ${RESTORE_SHA:-<previous commit>}"
            echo "      sudo systemctl start captua"
        fi
        echo ""
        return 0
    fi
    if ! restore_frontend_image; then
        # The previous version will start with whatever the tag holds now, not
        # with the image last-deployed-frontend names for it; that record must
        # not then claim to describe what is serving.
        rm -f "$LAST_DEPLOYED_FRONTEND_FILE" 2>/dev/null || true
        note_not_restored "frontend record: $LAST_DEPLOYED_FRONTEND_FILE removed, because the image that will serve is not the one it names"
    fi
    restore_pixi || true
    if [ "$MIGRATION_STARTED" -eq 1 ]; then
        if restore_database; then
            note_restored "database: restored from this run's backup $RESTORE_DUMP (taken with the backend stopped, before the migration)"
        else
            db_ok=0
            $COMPOSE down --remove-orphans >/dev/null 2>&1 || true
            if [ -n "$RESTORE_DB_NOT_DROPPED_WHY" ]; then
                note_not_restored "database: NOT restored, because $RESTORE_DB_NOT_DROPPED_WHY; nothing was dropped, and the database is as the migration left it"
            else
                note_not_restored "database: the restore from $RESTORE_DUMP FAILED; the database may be partly migrated or partly restored"
            fi
        fi
    else
        note_restored "database: untouched (the failure came before any migration ran)"
    fi

    if [ "$db_ok" -ne 1 ]; then
        print_restore_summary
        echo ""
        echo "  ✗ The appliance has NOT been started: the database is not in a known"
        echo "    state. The backup is intact. To restore code and database by hand:"
        echo "      $ROLLBACK_CMD"
        if write_unresolved_marker "$( [ -n "$RESTORE_DB_NOT_DROPPED_WHY" ] && echo restore-refused || echo restore-failed )"; then
            echo "  Until that succeeds, update.sh refuses to run; the record is"
            echo "  $UNRESOLVED_FILE, and the rollback removes it."
        else
            echo "  ⚠ Could not write $UNRESOLVED_FILE. Do NOT run update.sh again"
            echo "    before the rollback."
        fi
        warn_if_restored_update_ignores_record
        echo ""
        return 0
    fi

    if [ -e "$UNRESOLVED_FLAG" ]; then
        print_restore_summary
        echo ""
        echo "  ✗ The previous version was NOT started: $UNRESOLVED_FLAG exists,"
        echo "    and while it does systemd does not start captua. ${UNRESOLVED_KIND:+(record: $UNRESOLVED_KIND)}"
        echo "    Check $UNRESOLVED_FILE before removing it."
        echo ""
        return 0
    fi
    echo "→ Starting the previous version..."
    end_update_page
    systemctl start captua 2>/dev/null || true
    echo "  Waiting up to ${HEALTH_TIMEOUT}s for the backend to answer /health..."
    if wait_for_health "$HEALTH_TIMEOUT"; then
        print_restore_summary
        echo ""
        echo "  ✓ The appliance is back online on the previous version"
        echo "    ($RESTORE_SHA): the service is active and the backend answers /health."
    else
        print_restore_summary
        echo ""
        echo "  ✗ The previous version did NOT come back up: the backend did not"
        echo "    answer /health within ${HEALTH_TIMEOUT}s."
        echo "    Check logs:  journalctl -u captua -n 50"
        if [ "$MIGRATION_STARTED" -eq 1 ]; then
            echo "    This run's backup is $RESTORE_DUMP. To restore code and database again:"
            echo "      $ROLLBACK_CMD"
        fi
    fi
    echo ""
}

# The failure came before the service was stopped, after the code moved. The
# previous version is still running from what it loaded at its last start;
# put the checkout, image and environment back under it, so that its next
# restart starts the same version against the same, unmigrated database.
restore_before_stop() {
    echo ""
    echo "→ Update failed before the service was stopped. Putting back what it"
    echo "  had changed, under the version that is still running..."
    if restore_code; then
        restore_frontend_image || true
        restore_pixi || true
    else
        if [ "$BUILD_STARTED" -eq 1 ]; then
            note_not_restored "frontend image: left as rebuilt, because the code was not restored (saved as ${SAVED_FRONTEND_TAG:-nothing})"
        fi
        if [ "$PIXI_INSTALL_STARTED" -eq 1 ]; then
            note_not_restored "pixi environment: left as this update installed it, because the code was not restored"
        fi
    fi
    note_restored "database: untouched (the service was never stopped and no migration ran)"
}

# Positive listen check on the db's published port (127.0.0.1:5432,
# docker-compose.yml). The container-internal healthcheck can pass while the
# port is dead on the host — the Rionegro 2026-08-03 failure mode. grep
# without -q reads to EOF, so the pipeline status is grep's own.
db_port_listening() {
    ss -ltn 2>/dev/null | grep -E '[:.]5432[[:space:]]' >/dev/null
}

# The abort happened after container state had already been changed (the db
# was started for the backup) but before the service was stopped. Undo what
# is safe to undo, then report the REAL state of the unit. Never print
# "nothing changed" from here: Rionegro got exactly that message on
# 2026-08-03 while its database sat stopped and detached from the network.
report_touched_abort() {
    if [ -n "$DUMP_FILE" ] && [ "$BACKUP_VERIFIED" -eq 0 ]; then
        rm -f "$(partial_name "$DUMP_FILE")"
    fi
    local svc_active=0
    if systemctl is-active --quiet captua 2>/dev/null; then
        svc_active=1
    fi
    if [ "$DB_STARTED_BY_US" -eq 1 ] && [ "$svc_active" -eq 0 ]; then
        # We started db and the service is down: stopping db returns the unit
        # to its pre-update state. When the service IS active, db stays up —
        # the backend needs it, and it can only have been down before because
        # the unit was already degraded.
        $COMPOSE stop db >/dev/null 2>&1 || true
    fi
    echo ""
    echo "✗ Update aborted AFTER container state had been touched."
    echo "  Actual state of this unit right now:"
    if [ "$svc_active" -eq 1 ]; then
        echo "    • captua service:  active"
    else
        echo "    • captua service:  NOT active"
    fi
    echo "    • containers:"
    $COMPOSE ps --format '        {{.Service}}: {{.State}}' 2>/dev/null \
        || echo "        (docker compose ps failed)"
    if ! command -v ss >/dev/null 2>&1; then
        echo "    • database:     (cannot check port 5432 — ss unavailable)"
    elif db_port_listening; then
        echo "    • database:     listening on 127.0.0.1:5432 ✓"
    else
        echo "    • database:     NOT listening on 127.0.0.1:5432 ✗"
        echo ""
        echo "  The database is not serving. To recover, run:"
        echo "    sudo $SCRIPT_DIR/stop.sh && sudo systemctl start captua"
    fi
    echo ""
}

# After a full teardown nothing from this compose project may survive: a
# leftover container from a service that no longer exists in the compose
# files keeps an endpoint on the project network, and the next start then
# brings up a db detached from its published port (NEH-214). Failing here
# (under set -e) trips the EXIT trap, which restores the previous stack.
assert_stack_gone() {
    local project leftovers
    project="$($COMPOSE config 2>/dev/null | sed -n 's/^name: *//p' | head -n 1)"
    if [ -z "$project" ]; then
        echo "  ⚠ Could not determine the compose project name — skipping the"
        echo "    teardown completeness check."
        return 0
    fi
    leftovers="$(docker ps -aq --filter "label=com.docker.compose.project=$project" 2>/dev/null || true)"
    if [ -n "$leftovers" ]; then
        echo "✗ Teardown incomplete — containers from project '$project' survive:"
        docker ps -a --filter "label=com.docker.compose.project=$project" \
            --format '    {{.Names}}  ({{.Status}})' 2>/dev/null || true
        return 1
    fi
    if docker network inspect "${project}_default" >/dev/null 2>&1; then
        echo "✗ Teardown incomplete — network ${project}_default still exists"
        echo "  (something outside this compose project is attached to it)."
        return 1
    fi
    return 0
}

# The restore's output goes to a log file first and is copied to the
# original output when it ends. A closed output (a `| tee` killed by the same
# hangup) then cannot interrupt it, and a write that failed cannot leave text
# in bash's output buffer to be flushed into the next file the trap writes,
# such as the record: both were seen when the output closed mid-restore.
TRAP_LOG=""
start_trap_log() {
    local log
    log="$BACKUP_DIR/update-failure-$(date +%Y%m%d-%H%M%S).log"
    exec 3>&1
    if [ -d "$BACKUP_DIR" ] && ( umask 077; : >> "$log" ) 2>/dev/null && exec >>"$log" 2>&1; then
        TRAP_LOG="$log"
        printf '%s\n' "→ The update failed; restoring. The output is kept in $log" >&3 2>/dev/null
        printf '%s\n' "  and shown here when the restore has finished." >&3 2>/dev/null
        # The newest few, as with the dumps.
        # shellcheck disable=SC2012
        ls -1t "$BACKUP_DIR"/update-failure-*.log 2>/dev/null | tail -n +$((KEEP_DUMPS + 1)) | while read -r old; do
            rm -f "$old"
        done
    fi
}
end_trap() {
    if [ -n "$TRAP_LOG" ]; then
        cat "$TRAP_LOG" >&3 2>/dev/null
    fi
    exit "$1"
}

# crossed_on_exit <status>: the end of a crossed install that did not
# succeed (see the rules above crossing_check). What it does is decided by
# the record's step and last-deployed-SHA as they are on disk now, never by
# what this run believes it reached. The code is never moved and the
# database never restored.
crossed_on_exit() {
    local rc="$1" step deployed svc_line flag_line="" disk_step=""
    set +e
    start_trap_log
    [ -z "$DUMP_FILE" ] || rm -f "$(partial_name "$DUMP_FILE")" 2>/dev/null
    [ -z "$RESTORE_DUMP" ] || rm -f "$(partial_name "$RESTORE_DUMP")" 2>/dev/null
    if crossing_absent "$CROSS_RECORD"; then
        step=absent
    else
        step="$(crossing_field step)"
    fi
    deployed="$(tr -d '[:space:]' < "$LAST_DEPLOYED_SHA_FILE" 2>/dev/null)"
    # A checkpointed record whose write did not return success is trusted
    # only once it is synced, with its directory; otherwise the run is
    # treated as starting.
    if [ "$step" = checkpointed ] && [ "$CHECKPOINT_WRITE_OK" -ne 1 ] && ! state_sync "$CROSS_RECORD"; then
        echo "  ⚠ The crossing record reads checkpointed, but it could not be made durable;"
        echo "    the run is treated as starting."
        disk_step="$step"
        step=starting
    fi
    if { [ "$step" = checkpointed ] || [ "$step" = absent ]; } && [ "$deployed" = "$CROSS_TARGET" ]; then
        echo ""
        echo "✗ The install ended after $CROSS_TARGET was started, answered /health and was"
        echo "  recorded in $LAST_DEPLOYED_SHA_FILE. It is left running."
        if [ "$step" = checkpointed ]; then
            echo "  The crossing record ($CROSS_RECORD) is kept at step checkpointed: the next"
            echo "  run of this script removes it:"
            echo "      sudo $SCRIPT_DIR/update.sh"
        fi
        echo "  The previous checkout, before the merge, is kept at $CROSS_PRE_DIR."
        echo ""
        end_trap "$rc"
    fi
    echo ""
    echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
    echo "  INSTALL OF THE CROSSED CHECKOUT FAILED (step: $step)"
    echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
    echo ""
    systemctl stop captua 2>/dev/null
    if wait_backend_stopped; then
        $COMPOSE down --remove-orphans >/dev/null 2>&1
        svc_line="STOPPED, with no backend process left running"
    else
        svc_line="asked to stop, but the backend was still running after 60s (systemctl status captua)"
    fi
    # The flag again, once: a failure is reported, not retried.
    if crossing_absent "$UNRESOLVED_FLAG"; then
        if ( mkdir -p "$UNRESOLVED_FLAG_DIR" && chmod 0700 "$UNRESOLVED_FLAG_DIR" \
                && state_write 600 "$UNRESOLVED_FLAG" "" ) 2>/dev/null && ensure_unresolved_dropin 2>/dev/null; then
            flag_line="set again ($UNRESOLVED_FLAG)"
        else
            flag_line="⚠ Could not set the start flag $UNRESOLVED_FLAG again: captua is NOT kept from starting on a reboot"
        fi
    else
        flag_line="kept from starting by $UNRESOLVED_FLAG"
    fi
    echo "  State of the unit:"
    echo "    • code: $CROSS_TARGET, the crossing's target, not moved (there is no"
    echo "      earlier commit in this layout to return to)"
    echo "    • captua service: $svc_line; $flag_line"
    echo "    • crossing record: $CROSS_RECORD, at step ${disk_step:-$step}"
    case "$step" in
        crossed|installing)
            echo "    • database: not migrated by this run"
            echo ""
            echo "  The next run installs again, from the start, with new backups:"
            echo "      sudo $SCRIPT_DIR/update.sh" ;;
        *)
            echo "    • database: NOT restored. The migration had begun, and the new version"
            echo "      may have been started and saved data."
            echo "    • backup taken with the backend stopped, before the migration:"
            echo "      $(crossing_field dump | grep . || echo '(not recorded)')"
            echo ""
            echo "  The next run refuses until this is resolved: restore that backup by hand"
            echo "  (the database only), or roll back across the merge to the previous"
            echo "  checkout:"
            echo "      sudo $SCRIPT_DIR/rollback-across-merge.sh" ;;
    esac
    echo "  The previous checkout, before the merge, is kept at $CROSS_PRE_DIR."
    echo ""
    show_update_page_if_unresolved
    end_trap "$rc"
}

on_exit() {
    local rc=$?
    trap '' HUP INT TERM PIPE
    if [ "$UPDATE_OK" -eq 1 ]; then
        return 0
    fi
    if [ "$CROSSED" -eq 1 ]; then
        crossed_on_exit "$rc"
    fi
    # A refusal of the rename phase with its record past the service row
    # changes nothing and puts nothing back: the record says where the next
    # run starts.
    if [ "$RENAME_REFUSED" -eq 1 ] && rename_present "$RENAME_RECORD" && rename_past_service; then
        rename_refused_on_exit "$rc"
    fi
    # The service row done, nothing after it: the previous version is started
    # again as it ran, from its own code (rename_abandon_on_exit).
    if rename_present "$RENAME_RECORD" && ! rename_past_service && [ "$(rename_row_state service)" != pending ]; then
        rename_abandon_on_exit "$rc"
    fi
    if [ "$RENAME_CHANGED" -eq 1 ] || [ "$RENAME_BEGUN" -eq 1 ] || [ "$RENAMED" -eq 1 ]; then
        renamed_on_exit "$rc"
    fi
    # Every step below handles its own failures; one failing must not abort
    # the rest of the restore.
    set +e
    # A refusal before anything changed has nothing to restore, and is not
    # announced as a restore.
    if [ "$SERVICE_STOPPED" -eq 1 ] || [ "$RESTORE_ARMED" -eq 1 ] || [ "$STACK_TOUCHED" -eq 1 ]; then
        start_trap_log
    fi
    if [ "$SERVICE_STOPPED" -eq 1 ]; then
        restore_after_stop
        show_update_page_if_unresolved
        end_trap "$rc"
    fi
    if [ "$RESTORE_ARMED" -eq 1 ]; then
        restore_before_stop
    fi
    if [ "$STACK_TOUCHED" -eq 1 ]; then
        report_touched_abort
    else
        # Pre-stop failure with container state untouched: clean up only what
        # this script itself created.
        if [ -n "$DUMP_FILE" ] && [ "$BACKUP_VERIFIED" -eq 0 ]; then
            # An unverified dump never had a selectable name; its partial
            # file goes.
            rm -f "$(partial_name "$DUMP_FILE")"
        fi
        echo ""
        echo "✗ Update aborted before the running service was touched."
        if [ "$RESTORE_ARMED" -ne 1 ]; then
            echo "  The appliance is still serving the current version."
            if [ "$TREE_TOUCHED" -eq 1 ]; then
                echo ""
                echo "  One thing DID change: this unit's local modifications were set"
                echo "  aside before the failure. They are saved in:"
                echo "    $MODS_DIR"
            else
                echo "  Nothing changed."
            fi
            echo ""
        fi
    fi
    if [ "$RESTORE_ARMED" -eq 1 ]; then
        print_restore_summary
        echo ""
        if [ "$CODE_RESTORED" -ne 1 ]; then
            echo "  ✗ The checkout is NOT on the version that is running. The service"
            echo "    was not restarted, so it still serves what it loaded at its last"
            echo "    start, but its next restart would start the code checked out"
            echo "    now, against a database this update did not migrate."
            echo "    To move the code back by hand:"
            echo "      sudo -u $REPO_USER git -C $PROJECT_ROOT checkout -B <branch> ${RESTORE_SHA:-<previous commit>}"
        elif backend_healthy; then
            echo "  ✓ The service was not restarted and is still serving the previous"
            echo "    version ($RESTORE_SHA): it is active and the backend answers /health."
        else
            echo "  ⚠ The checkout is back on the previous version ($RESTORE_SHA), but"
            echo "    the service is not answering /health. It was not stopped by this"
            echo "    update; it may already have been down. Check:"
            echo "      systemctl status $SERVING_UNIT;  journalctl -u $SERVING_UNIT -n 50"
        fi
        echo ""
    fi
    rename_journal_advice
    end_trap "$rc"
}
# The kiosk's Chromium runs in the tty1 login session, which restarting captua
# does not reach, and keeps the address start-kiosk.sh gave it at launch.
# Ending cage makes getty log in again and relaunch it from the start-kiosk.sh
# now on disk: from 0.1.0 that opens http://localhost through nginx, since
# the frontend container on :3000 has no /api. Only CAPTUA_USER's cage: on a
# unit as shipped that is pi, the user the tty1 autologin runs the kiosk as
# (install-kiosk-service.sh). A unit with no kiosk has no cage to end.
relaunch_kiosk() {  # relaunch_kiosk <which address, for the message>
    if pkill -u "$CAPTUA_USER" -x cage 2>/dev/null; then
        echo "→ Relaunched the kiosk on $1."
    fi
}

# ---------------------------------------------------------------------------
# --resolve-forward: accept the version a started-then-failed update left in
# place, instead of rolling back. Nothing is changed until everything checks:
#   • HEAD is exactly the record's failed commit and no tracked file is
#     modified (a different commit would need its
#     own update, with its own backup and migration);
#   • the database's alembic_version equals the migration head of the backend
#     checked out, read with only the db container running, as in step 7.
# Then last-deployed-SHA names that commit, so the next update restores to it
# and not to the version before, the record is removed, and the unit is
# started and checked against /health: it was left stopped, and resolving
# forward is the decision to run this version. The kiosk is relaunched, as
# after an update.
# ---------------------------------------------------------------------------
resolve_forward() {
    local want now db_rev heads i
    want="$(record_field failed-commit)"
    now="$(run_as_repo_owner git -C "$PROJECT_ROOT" rev-parse HEAD 2>/dev/null)"
    echo "→ Resolving forward to the failed update's version: ${want:-(not recorded)}"
    if [ -z "$want" ] || [ "$now" != "$want" ]; then
        echo "✗ The checkout is on ${now:-(unreadable)}, not on the recorded version"
        echo "  ${want:-(none recorded)}. Check that version out, then run this again."
        return 1
    fi
    if ! tracked_files_modified; then
        echo "✗ The checkout has modified tracked files. Resolve them first:"
        echo "      sudo -u $REPO_USER git -C $PROJECT_ROOT status"
        return 1
    fi
    if ! backend_fully_stopped; then
        echo "✗ captua or a backend process is running. Stop it first: sudo systemctl stop captua"
        return 1
    fi
    heads="$(cd "$PROJECT_ROOT/backend" && run_as_user "$PIXI_BIN" run alembic heads 2>/dev/null \
        | awk '/\(head\)/ {print $1}' | sort | tr '\n' ' ' | sed 's/ *$//')"
    if [ -z "$heads" ]; then
        echo "✗ Could not read the backend's migration head (pixi run alembic heads)."
        return 1
    fi
    $COMPOSE up -d db >/dev/null 2>&1 || { echo "✗ Could not start the db container."; return 1; }
    for i in $(seq 1 30); do
        $COMPOSE exec -T db pg_isready -U "$DATABASE_USER" -d "$DATABASE_NAME" >/dev/null 2>&1 && break
        [ "$i" -lt 30 ] || { echo "✗ The database did not become ready."; $COMPOSE down --remove-orphans >/dev/null 2>&1; return 1; }
        sleep 2
    done
    db_rev="$($COMPOSE exec -T db psql -U "$DATABASE_USER" -d "$DATABASE_NAME" -Atc 'SELECT version_num FROM alembic_version' 2>/dev/null \
        | sort | tr '\n' ' ' | sed 's/ *$//')"
    $COMPOSE down --remove-orphans >/dev/null 2>&1 || true
    echo "  Database revision: ${db_rev:-(unreadable)}; backend head: $heads"
    if [ -z "$db_rev" ] || [ "$db_rev" != "$heads" ]; then
        echo "✗ The database is not at the migration head of the checked-out backend,"
        echo "  so this version cannot be accepted as deployed. Nothing was changed."
        echo "  The record stays; the rollback is: $(record_field rollback-command)"
        return 1
    fi
    if ! printf '%s\n' "$want" > "$LAST_DEPLOYED_SHA_FILE"; then
        echo "✗ Could not write $LAST_DEPLOYED_SHA_FILE. Nothing else was changed."
        return 1
    fi
    clear_unresolved_marker
    if [ -e "$UNRESOLVED_FLAG" ]; then
        echo "✗ $UNRESOLVED_FLAG could not be removed; captua cannot start while it exists."
        return 1
    fi
    echo "  ✓ Recorded $want as the deployed version; $UNRESOLVED_FILE removed."
    if [ "$RESOLVE_NO_START" -eq 1 ]; then
        # No container serves this version's frontend yet, so there is no
        # image to record against it.
        rm -f "$LAST_DEPLOYED_FRONTEND_FILE" 2>/dev/null || true
        echo "  --no-start: the unit is left stopped. Deploy the fixed version with an"
        echo "  ordinary update now:"
        echo "      sudo $SCRIPT_DIR/update.sh"
        end_update_page
        return 0
    fi
    echo "→ Starting the service..."
    end_update_page
    systemctl start captua 2>/dev/null || true
    echo "  Waiting up to ${HEALTH_TIMEOUT}s for the backend to answer /health..."
    local healthy=0 img
    wait_for_health "$HEALTH_TIMEOUT" && healthy=1
    # Healthy or not: the kiosk waits for nginx itself, and the one running
    # still has the address of the version before the failed update.
    relaunch_kiosk "this version's address"
    # As the success path does: the image serving now, recorded against this
    # commit, so a later rollback to it can put that image back. No record
    # rather than a wrong one when it cannot be read.
    img="$(frontend_image_id || true)"
    if [ -n "$img" ] && { echo "sha: $want"; echo "image: $img"; } > "$LAST_DEPLOYED_FRONTEND_FILE" 2>/dev/null; then
        echo "  Frontend image recorded for $want: $img"
    else
        rm -f "$LAST_DEPLOYED_FRONTEND_FILE" 2>/dev/null || true
        echo "  ⚠ The running frontend image could not be read; no frontend record kept."
    fi
    if [ "$healthy" -eq 1 ]; then
        echo "  ✓ The appliance is online on $want: the backend answers /health."
        return 0
    fi
    echo "  ✗ The service did not answer /health within ${HEALTH_TIMEOUT}s. The code"
    echo "    and the database agree and are recorded as deployed, so update.sh"
    echo "    can be run again once the cause is found: journalctl -u captua -n 50"
    return 1
}
if [ "$RESOLVE_FORWARD" -eq 1 ] && [ "$HANDOVER_IN" -ne 1 ]; then
    if resolve_forward; then exit 0; else exit 1; fi
fi

# ---------------------------------------------------------------------------
# The hand-over (NEH-337). Right after the fast-forward (step 0b), before any
# build, backup or migration, hand_over replaces this process with the new
# checkout's scripts/update.sh (exec), given the operator's arguments and,
# in the environment, the marker CAPTUA_UPDATE_HANDOVER=<HANDOVER_VERSION>
# with the fields below: what only this run knows.
#   _PID       this process; exec keeps it
#   _ROOT      the checkout
#   _FROM      the commit checked out before the pull
#   _TO        the commit the pull fast-forwarded to
#   _RESTORE_SHA, _RESTORE_SOURCE
#              the version a failure puts back, and where it came from (0a)
#   _PREV_STATE, _PREV_SHA
#              the last-deployed-SHA record as 0a read it
#   _LOCK      held, or none when flock is not installed
#   _FRONTEND_IMAGE, _FRONTEND_SAVED, _FRONTEND_TAG
#              the frontend image's name, the image running, and the
#              pre-update tag 0a kept it under
#   _TREE_TOUCHED, _MODS_DIR
#              whether 0b set local modifications aside, and where
# The update lock is held through descriptor 9, which exec keeps open (see
# handover_lock_check). The EXIT trap does not run on exec: this script's
# trap is responsible up to the exec, and the new script's from its own
# `trap on_exit EXIT`, after which handover_accept arms the restore before
# it checks anything. A failure in the new script then restores as a failure
# after the pull does here. An exec that fails returns (execfail), and the
# run ends through this script's trap.
# Between the exec and the new script's `trap on_exit EXIT` no trap is set.
# That window holds only the new script's argument parse, the lock check
# (handover_lock_check), the .env read, function definitions and the skipped
# checks; nothing in it changes the unit. A signal there, or a new file bash
# cannot read, ends the run with no restore and leaves: the checkout on the
# new commit, the previous version serving what it loaded at its last start,
# nothing built, installed, stopped or migrated, and last-deployed-SHA,
# pre-update-SHA and the dumps as they were before the run. The lock goes
# with the process. The next run's checks are the recovery: an ordinary
# update takes its restore target from last-deployed-SHA (0a), not from
# HEAD, so it records the previous version as the one to put back,
# fast-forwards from where the checkout is, hands over again and installs
# the new commit as any update does; a failure in it restores the previous
# version.
# The new script is handed the run only when it carries this script's
# support line (see the header); otherwise this script carries on.
# ---------------------------------------------------------------------------
hand_over() {
    local new="$SCRIPT_DIR/update.sh" to
    if [ ! -f "$new" ] || [ ! -r "$new" ] \
            || ! grep -qxF "# captua-update-handover: $HANDOVER_VERSION" "$new" 2>/dev/null; then
        echo "  The new version's update.sh does not take over a run (it is from before"
        echo "  the hand-over), so this one carries on."
        echo ""
        return 0
    fi
    to="$(run_as_repo_owner git -C "$PROJECT_ROOT" rev-parse HEAD 2>/dev/null || true)"
    export CAPTUA_UPDATE_HANDOVER="$HANDOVER_VERSION" \
        CAPTUA_UPDATE_HANDOVER_PID="$$" \
        CAPTUA_UPDATE_HANDOVER_ROOT="$PROJECT_ROOT" \
        CAPTUA_UPDATE_HANDOVER_FROM="$PRE_HEAD" \
        CAPTUA_UPDATE_HANDOVER_TO="$to" \
        CAPTUA_UPDATE_HANDOVER_RESTORE_SHA="$RESTORE_SHA" \
        CAPTUA_UPDATE_HANDOVER_RESTORE_SOURCE="$RESTORE_SHA_SOURCE" \
        CAPTUA_UPDATE_HANDOVER_PREV_STATE="$PREV_RECORD_STATE" \
        CAPTUA_UPDATE_HANDOVER_PREV_SHA="$PREV_DEPLOYED_SHA" \
        CAPTUA_UPDATE_HANDOVER_LOCK="$UPDATE_LOCK" \
        CAPTUA_UPDATE_HANDOVER_FRONTEND_IMAGE="$FRONTEND_IMAGE" \
        CAPTUA_UPDATE_HANDOVER_FRONTEND_SAVED="$SAVED_FRONTEND_IMAGE" \
        CAPTUA_UPDATE_HANDOVER_FRONTEND_TAG="$SAVED_FRONTEND_TAG" \
        CAPTUA_UPDATE_HANDOVER_TREE_TOUCHED="$TREE_TOUCHED" \
        CAPTUA_UPDATE_HANDOVER_MODS_DIR="$MODS_DIR"
    echo "→ Handing over to the new version's update.sh, which runs the rest of this"
    echo "  update. The checkout is now at ${to:-(unknown)}."
    echo ""
    shopt -s execfail
    exec "$BASH" "$new" "${ORIG_ARGS[@]}"
    echo "✗ Could not start the new version's update.sh ($new)."
    exit 1   # EXIT trap: puts the code back
}

# full_sha <value>: <value> is a full commit id.
full_sha() {
    printf '%s\n' "$1" | grep -Eqx '[0-9a-f]{40}|[0-9a-f]{64}'
}

# handover_accept: in a handed-over run, take over what the previous
# update.sh knew (hand_over), or refuse a hand-over this script does not
# understand. The restore is armed first, from the restore target alone, so
# that a refusal puts the code back as a failure after the pull does: the
# code has moved, and nothing has been built yet.
handover_accept() {
    local why="" head
    RESTORE_ARMED=1
    RESTORE_SHA=""
    if full_sha "${CAPTUA_UPDATE_HANDOVER_RESTORE_SHA:-}"; then
        RESTORE_SHA="$(run_as_repo_owner git -C "$PROJECT_ROOT" rev-parse --verify --quiet "$CAPTUA_UPDATE_HANDOVER_RESTORE_SHA^{commit}" 2>/dev/null || true)"
    fi
    RESTORE_SHA_SOURCE="${CAPTUA_UPDATE_HANDOVER_RESTORE_SOURCE:-}"
    PRE_HEAD="${CAPTUA_UPDATE_HANDOVER_FROM:-}"
    PREV_RECORD_STATE="${CAPTUA_UPDATE_HANDOVER_PREV_STATE:-}"
    PREV_DEPLOYED_SHA="${CAPTUA_UPDATE_HANDOVER_PREV_SHA:-}"
    FRONTEND_IMAGE="${CAPTUA_UPDATE_HANDOVER_FRONTEND_IMAGE:-}"
    SAVED_FRONTEND_IMAGE="${CAPTUA_UPDATE_HANDOVER_FRONTEND_SAVED:-}"
    SAVED_FRONTEND_TAG="${CAPTUA_UPDATE_HANDOVER_FRONTEND_TAG:-}"
    MODS_DIR="${CAPTUA_UPDATE_HANDOVER_MODS_DIR:-}"
    case "${CAPTUA_UPDATE_HANDOVER_TREE_TOUCHED:-}" in
        0) TREE_TOUCHED=0 ;;
        *) TREE_TOUCHED=1 ;;
    esac
    head="$(run_as_repo_owner git -C "$PROJECT_ROOT" rev-parse HEAD 2>/dev/null || true)"
    if [ "$CAPTUA_UPDATE_HANDOVER" != "$HANDOVER_VERSION" ]; then
        why="its marker version is '$CAPTUA_UPDATE_HANDOVER', and this one understands $HANDOVER_VERSION"
    elif [ "${CAPTUA_UPDATE_HANDOVER_ROOT:-}" != "$PROJECT_ROOT" ]; then
        why="it was for ${CAPTUA_UPDATE_HANDOVER_ROOT:-(no checkout)}, and this checkout is $PROJECT_ROOT"
    elif [ -z "$RESTORE_SHA" ]; then
        why="its restore target '${CAPTUA_UPDATE_HANDOVER_RESTORE_SHA:-}' is not a commit in this checkout"
    elif ! full_sha "$PRE_HEAD" || ! full_sha "${CAPTUA_UPDATE_HANDOVER_TO:-}"; then
        why="the commits before and after the pull ('$PRE_HEAD', '${CAPTUA_UPDATE_HANDOVER_TO:-}') are not commit ids"
    elif [ "$head" != "$CAPTUA_UPDATE_HANDOVER_TO" ]; then
        why="the checkout is at ${head:-(unreadable)}, and the pull left it at $CAPTUA_UPDATE_HANDOVER_TO"
    elif { [ "$DO_PULL" -ne 1 ] && [ "$RENAME_REEXEC_IN" -ne 1 ]; } || [ "$RESOLVE_FORWARD" -eq 1 ]; then
        why="its arguments (${ORIG_ARGS[*]}) are not those of an update that pulls"
    else
        case "$PREV_RECORD_STATE" in
            absent|unreadable|empty|present) ;;
            *) why="it does not say what the last-deployed-SHA record held" ;;
        esac
    fi
    # Not passed on to what this script runs.
    unset "${!CAPTUA_UPDATE_HANDOVER@}"
    if [ -n "$why" ]; then
        echo "✗ The hand-over from the previous version's update.sh is not one this"
        echo "  update.sh understands: $why."
        echo "  Putting the code back..."
        exit 1   # EXIT trap: restores, as after the pull
    fi
    if [ "$RENAME_REEXEC_IN" -eq 1 ]; then
        echo "→ The update goes on from $PROJECT_ROOT."
    else
        echo "→ The new version's update.sh has taken over this update. The previous"
        echo "  version, $RESTORE_SHA, is still running."
    fi
    echo ""
}

trap on_exit EXIT
# A signal must end the run as a failure, never as a success: the EXIT trap
# then restores. on_exit itself ignores them, so a SIGHUP in the middle of a
# restore (a closed SSH session) cannot cut it short.
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
# A closed output (a `| tee` killed by the same hangup) must not kill the run
# by SIGPIPE: a write then fails instead, set -e ends the run, and on_exit
# restores, logging to a file.
trap '' PIPE

if [ "$HANDOVER_IN" -eq 1 ]; then
    handover_accept
fi

# record_frontend_image: the running frontend image, kept under a
# pre-update tag. A run that renames does it after the phase.
record_frontend_image() {
    FRONTEND_IMAGE="$(frontend_image_name || true)"
    SAVED_FRONTEND_IMAGE="$(frontend_image_id || true)"
    if [ -z "$SAVED_FRONTEND_IMAGE" ] && [ -n "$FRONTEND_IMAGE" ]; then
        SAVED_FRONTEND_IMAGE="$(docker image inspect --format '{{.Id}}' "$FRONTEND_IMAGE" 2>/dev/null || true)"
    fi
    if [ -n "$SAVED_FRONTEND_IMAGE" ] && [ -n "$FRONTEND_IMAGE" ]; then
        # The repository part of the name: no digest, and no tag after the last
        # slash (a registry host may carry a port).
        FRONTEND_REPO="${FRONTEND_IMAGE%%@*}"
        case "${FRONTEND_REPO##*/}" in
            *:*) FRONTEND_REPO="${FRONTEND_REPO%:*}" ;;
        esac
        SAVED_FRONTEND_TAG="$FRONTEND_REPO:pre-update-${RUN_TS:-$(date +%Y%m%d-%H%M%S)}"
        if docker tag "$SAVED_FRONTEND_IMAGE" "$SAVED_FRONTEND_TAG" >/dev/null 2>&1; then
            # The newest few, as with the dumps.
            docker image ls "$FRONTEND_REPO" --format '{{.Tag}}' 2>/dev/null \
                | grep '^pre-update-' | sort -r | tail -n +$((KEEP_DUMPS + 1)) \
                | while read -r old_tag; do
                    docker image rm "$FRONTEND_REPO:$old_tag" >/dev/null 2>&1 || true
                done
        else
            SAVED_FRONTEND_TAG=""
        fi
    fi

    echo "→ Recorded what is running, to put back if the update fails:"
    if [ "$CROSSED" -eq 1 ]; then
        echo "    code:     (a crossed install: a failure leaves the checkout on $PRE_HEAD)"
    else
        echo "    code:     ${RESTORE_SHA:-(unknown — a failure will leave the checkout where it is)}"
    fi
    if [ -n "$SAVED_FRONTEND_TAG" ]; then
        echo "    frontend: $SAVED_FRONTEND_IMAGE (kept as $SAVED_FRONTEND_TAG)"
    elif [ -n "$SAVED_FRONTEND_IMAGE" ]; then
        echo "    frontend: $SAVED_FRONTEND_IMAGE (could not be tagged; it may be pruned)"
    else
        echo "    frontend: (unknown)"
    fi
    if [ -z "$SAVED_FRONTEND_TAG" ]; then
        echo ""
        echo "  ⚠⚠ THE FRONTEND IMAGE COULD NOT BE KEPT: $( [ -z "$FRONTEND_IMAGE" ] && echo "Compose did not give its name" || echo "no image for $FRONTEND_IMAGE could be found or tagged")."
        echo "     If this update fails after the rebuild, the frontend will NOT be put"
        echo "     back, and the restored version will run with the new build's frontend."
    fi
    echo ""
}

# The rename phase starts only once the checkout is at the commit this run
# installs, with no tracked file modified; everything before it runs on the
# names the unit has. So: in a handed-over run, right after the hand-over (the
# previous update.sh saved and reset local modifications and fast-forwarded
# before it). In a direct pull run, after 0b's save-and-reset and its
# fast-forward: the hand-over there execs the fetched update.sh, which runs
# the phase as a handed-over run; only a fetched script that takes no
# hand-over leaves it to this one. In a --no-pull run, after 0a, which
# refuses a modified tracked file. A run that renames records the frontend
# image after the phase, under its new name (0a leaves it).
if [ "$RENAME_NEEDED" -eq 1 ] && [ "$HANDOVER_IN" -eq 1 ]; then
    rename_phase
    rename_handover_values
    [ -n "$SAVED_FRONTEND_IMAGE" ] || record_frontend_image
fi
rename_direct_phase() {
    [ "$RENAME_NEEDED" -eq 1 ] && [ "$HANDOVER_IN" -ne 1 ] || return 0
    rename_phase
    record_frontend_image
}

if [ -n "$FAIL_AT" ] && [ "$HANDOVER_IN" -ne 1 ]; then
    echo "⚠ CAPTUA_UPDATE_FAIL_AT=$FAIL_AT is set: this run will fail on purpose (test only)."
    echo ""
fi

# ---------------------------------------------------------------------------
# 0a. Record what is running, before anything changes, so that a failure
#     later can put it back (the EXIT trap above).
#
#     The version to return to is the last successfully deployed commit
#     (last-deployed-SHA, which only a successful update or a rollback
#     writes), not HEAD: with --no-pull, or after an earlier failed update,
#     HEAD can already be newer code than the processes running. The checkout's
#     own HEAD is the fallback when there is no usable record.
#
#     The frontend image is the running container's, or the tag's when no
#     container runs, kept under a pre-update-<timestamp> tag so that the
#     rebuild in step 3 cannot leave it untagged and prunable.
# ---------------------------------------------------------------------------
# A handed-over run took all of this over from the previous update.sh
# (handover_accept), which recorded it before the pull.
if [ "$HANDOVER_IN" -ne 1 ]; then
    RUN_TS="$(date +%Y%m%d-%H%M%S)"
    PRE_HEAD="$(run_as_repo_owner git -C "$PROJECT_ROOT" rev-parse HEAD 2>/dev/null || true)"

    # A file that cannot be read is not a file that is not there.
    # PREV_RECORD_STATE carries which it was, so that the messages here and in
    # step 2 can say which.
    # Before the rename phase the record is under its old name.
    PREV_RECORD_FILE="$LAST_DEPLOYED_SHA_FILE"
    if [ "$RENAME_NEEDED" -eq 1 ] && rename_absent "$PREV_RECORD_FILE" \
            && rename_present "$(rename_old_path "$PREV_RECORD_FILE")"; then
        PREV_RECORD_FILE="$(rename_old_path "$PREV_RECORD_FILE")"
    fi
    PREV_DEPLOYED_SHA=""
    if [ ! -e "$PREV_RECORD_FILE" ]; then
        PREV_RECORD_STATE=absent
    elif ! PREV_DEPLOYED_SHA="$(cat "$PREV_RECORD_FILE" 2>/dev/null)"; then
        PREV_RECORD_STATE=unreadable
        PREV_DEPLOYED_SHA=""
    elif [ -z "$PREV_DEPLOYED_SHA" ]; then
        PREV_RECORD_STATE=empty
    else
        PREV_RECORD_STATE=present
    fi

    if [ "$PREV_RECORD_STATE" = present ] \
            && RESOLVED="$(run_as_repo_owner git -C "$PROJECT_ROOT" rev-parse --verify --quiet "$PREV_DEPLOYED_SHA^{commit}" 2>/dev/null)" \
            && [ -n "$RESOLVED" ]; then
        RESTORE_SHA="$RESOLVED"
        RESTORE_SHA_SOURCE="the last deployed version"
    elif [ -n "$PRE_HEAD" ] && [ "$DO_PULL" -eq 1 ]; then
        # On the pull path HEAD is still what was checked out before this run. On
        # --no-pull it is already the new code, so it is never a restore target:
        # with no usable record there is none, and a failure leaves the checkout.
        RESTORE_SHA="$PRE_HEAD"
        RESTORE_SHA_SOURCE="the commit checked out before this update; there was no usable record of the last deployed version"
    fi

    # A crossed install has no version to return to in this layout: a failure
    # leaves the code where the crossing put it (see crossed_on_exit), and there
    # is no pull.
    if [ "$CROSSED" -eq 1 ]; then
        RESTORE_SHA=""
        RESTORE_SHA_SOURCE=""
        DO_PULL=0
    fi

    # Without a version to return to, a failure after the stop could be put back
    # by nothing, and the unit would be left in a state no script can resolve.
    # Refused here, before anything has changed.
    if [ -z "$RESTORE_SHA" ] && [ "$CROSSED" -ne 1 ]; then
        echo "✗ There is no record of which version this unit is running, so a failed"
        echo "  update could not be undone. Nothing has been changed."
        case "$PREV_RECORD_STATE" in
            present) echo "  $PREV_RECORD_FILE names '$PREV_DEPLOYED_SHA', which is not a commit in this checkout." ;;
            *) echo "  $PREV_RECORD_FILE is $PREV_RECORD_STATE." ;;
        esac
        if [ "$DO_PULL" -eq 0 ]; then
            echo "  With --no-pull the checkout is already the new code, so it cannot stand"
            echo "  in for that record. Write the commit this unit runs (the one checked"
            echo "  out before the new code was put in place) into the record, then run"
            echo "  this again:"
            echo "      echo <commit> | sudo tee $PREV_RECORD_FILE"
        fi
        exit 1
    fi

    # --no-pull installs whatever is checked out, which this script did not put
    # there: the pull path fast-forwards to the remote and sets local changes
    # aside (0b), but here nothing vouches for the checkout. So it is checked as
    # it is, before anything changes, and refused if it is not exactly a commit
    # that descends from the deployed one:
    #   • no tracked file is modified or staged (tracked_files_modified), and
    #     none is marked assume-unchanged or skip-worktree
    #     (flagged_index_entries), so the commit installed is the commit that
    #     will be recorded as deployed;
    #   • last-deployed-SHA is HEAD or an ancestor of it. Going back to an older
    #     version is a rollback: rollback-update.sh restores the database the
    #     older code expects, which an update cannot. Nothing here consults the
    #     remote: --no-pull is for units without a network.
    # An unresolved record (a failed update, kept or resolved by --resolve-forward)
    # is refused earlier, before this point; a commit kept as a failed-update/
    # branch can be checked out and installed again, since it descends from the
    # deployed one.
    if [ "$DO_PULL" -eq 0 ]; then
        NOPULL_RC=0
        NOPULL_FLAGGED="$(flagged_index_entries)" || NOPULL_RC=$?
        if [ "$NOPULL_RC" -ne 0 ] || [ -n "$NOPULL_FLAGGED" ]; then
            echo "✗ --no-pull: tracked files are marked assume-unchanged or skip-worktree"
            echo "  (or the index could not be read), so git does not report changes to"
            echo "  them, and installing the checkout could deploy modified code as the"
            echo "  commit recorded as deployed. Nothing has been changed."
            if [ -n "$NOPULL_FLAGGED" ]; then
                echo "  The files (a lowercase tag is assume-unchanged, S is skip-worktree):"
                printf '%s\n' "$NOPULL_FLAGGED" | sed 's/^/      /'
            fi
            echo "  Clear the flag on each file, look at what git then reports, and run"
            echo "  this again:"
            echo "      sudo -u $REPO_USER git -C $PROJECT_ROOT update-index --no-assume-unchanged --no-skip-worktree <file>"
            echo "      sudo -u $REPO_USER git -C $PROJECT_ROOT status --short"
            exit 1
        fi
        NOPULL_RC=0
        tracked_files_modified || NOPULL_RC=$?
        if [ "$NOPULL_RC" -ne 0 ]; then
            echo "✗ --no-pull: the checkout has modified tracked files (changed or staged),"
            echo "  or this could not be read."
            echo "  Installing them would deploy code that is not the commit recorded as"
            echo "  deployed. Nothing has been changed. To see them:"
            echo "      sudo -u $REPO_USER git -C $PROJECT_ROOT status --short"
            echo "  Copy aside anything worth keeping, commit it, or discard it, then run"
            echo "  this again. To discard every local change to tracked files:"
            echo "      sudo -u $REPO_USER git -C $PROJECT_ROOT reset --hard HEAD"
            exit 1
        fi
        # RESTORE_SHA is the deployed commit here: --no-pull takes no other target.
        # A crossed install has none; the crossing checked its HEAD.
        NOPULL_RC=0
        [ "$CROSSED" -eq 1 ] || run_as_repo_owner git -C "$PROJECT_ROOT" merge-base --is-ancestor "$RESTORE_SHA" "$PRE_HEAD" 2>/dev/null || NOPULL_RC=$?
        if [ "$NOPULL_RC" -ne 0 ]; then
            if [ "$NOPULL_RC" -eq 1 ]; then
                echo "✗ --no-pull: the code checked out ($PRE_HEAD) does not descend from the version"
                echo "  this unit last deployed ($RESTORE_SHA)."
            else
                echo "✗ --no-pull: could not check whether the code checked out ($PRE_HEAD)"
                echo "  descends from the version this unit last deployed ($RESTORE_SHA)."
            fi
            echo "  It would be an older or an unrelated version, installed over a database"
            echo "  migrated for $RESTORE_SHA. Nothing has been changed."
            echo "  Going back to an earlier version is rollback-update.sh's job: it returns"
            echo "  the code and restores the database that version expects:"
            echo "      sudo $SCRIPT_DIR/rollback-update.sh"
            echo "  To install a newer version instead, check out a commit that contains"
            echo "  $RESTORE_SHA and run this again."
            exit 1
        fi
    fi

    [ "$RENAME_NEEDED" -eq 1 ] || record_frontend_image
fi

# ---------------------------------------------------------------------------
# 0b. Fetch the new code (NEH-270).
#
#     The script pulls, not the operator. On a unit that has been fixed by
#     hand in the field, a plain `git pull` aborts — "Your local changes to
#     the following files would be overwritten by merge" — then tells the
#     operator to "commit or stash", which is not an instruction an archive
#     can act on. Pulling here handles the dirty-tree case once, in the open,
#     and the same way whether a person or NEH-186's admin-triggered update
#     started this.
#
#     Local modifications are COPIED ASIDE, never discarded unseen: every
#     modified tracked file is saved under
#     /var/lib/captua/local-mods-<timestamp>/checkout/ with a patch that
#     reproduces the whole set. Untracked files are left where they are.
#     On an appliance an unknown file may be the only copy of something, so
#     this script never deletes one — a pull that an untracked file would
#     block is reported, not forced.
#
#     Runs before anything is built or stopped, so any failure here leaves
#     the unit serving the current version (the EXIT trap's "nothing
#     changed" branch).
# ---------------------------------------------------------------------------
# A handed-over run does not fetch or pull: the previous update.sh did.
if [ "$DO_PULL" -eq 1 ] && [ "$HANDOVER_IN" -ne 1 ]; then
    echo "→ Fetching the new code..."

    # A detached HEAD has no branch to pull into. A rollback-update.sh older
    # than NEH-273 leaves a rolled-back unit detached.
    PULL_BRANCH="$(run_as_repo_owner git -C "$PROJECT_ROOT" symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
    if [ -z "$PULL_BRANCH" ]; then
        echo "✗ This repository is not on a branch, so there is nothing to pull into."
        echo "  A rollback on an older unit leaves it this way. To recover:"
        echo "      sudo -u $CAPTUA_USER git -C $PROJECT_ROOT checkout dev"
        echo "  then run this script again."
        exit 1
    fi
    PULL_UPSTREAM="$(run_as_repo_owner git -C "$PROJECT_ROOT" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null || true)"
    if [ -z "$PULL_UPSTREAM" ]; then
        echo "✗ Branch '$PULL_BRANCH' is not tracking a remote branch, so there is"
        echo "  nothing to pull from. Set one, e.g.:"
        echo "      sudo -u $CAPTUA_USER git -C $PROJECT_ROOT branch --set-upstream-to=origin/$PULL_BRANCH"
        echo "  or run with --no-pull to update to what is already checked out."
        exit 1
    fi
    echo "  Branch: $PULL_BRANCH → $PULL_UPSTREAM"

    # Network first, working tree afterwards. Everything up to the merge is
    # read-only, so an unreachable remote or a diverged history aborts with
    # the unit exactly as it was — local modifications included. Discarding
    # work and THEN discovering there is no network would be the wrong order.
    if run_as_repo_owner git -C "$PROJECT_ROOT" fetch origin; then
        RENAME_FETCHED=1
    else
        echo ""
        echo "✗ Could not reach the remote to fetch. If this unit is offline,"
        echo "  copy the new code into place and re-run with --no-pull."
        exit 1
    fi
    if ! run_as_repo_owner git -C "$PROJECT_ROOT" merge-base --is-ancestor HEAD "$PULL_UPSTREAM"; then
        echo ""
        echo "✗ '$PULL_BRANCH' cannot be fast-forwarded to $PULL_UPSTREAM: this unit"
        echo "  has commits of its own that the remote does not. Someone has to"
        echo "  decide what to keep — this script will not merge or discard"
        echo "  committed work. Nothing has been changed."
        exit 1
    fi

    # Modified tracked files.
    #
    # Captured by assignment, never inside `[ -n "$(...)" ]`. A git failure
    # there yields empty stdout, reads as "clean", and set -e does not fire on
    # a substitution inside a test — verified with a diff exiting 128. A
    # repository we cannot interrogate must abort, not be reset unsaved.
    LOCAL_DIRTY="$(run_as_repo_owner git -C "$PROJECT_ROOT" diff HEAD --name-only)"

    if [ -n "$LOCAL_DIRTY" ]; then
        # Under the state directory's name as it is now: the old one until
        # the rename phase moves it (rename_handover_values follows it).
        MODS_DIR="$STATE_DIR"
        if rename_absent "$MODS_DIR" && rename_present "$(rename_old_path "$MODS_DIR")"; then
            MODS_DIR="$(rename_old_path "$MODS_DIR")"
        fi
        MODS_DIR="$MODS_DIR/local-mods-$(date +%Y%m%d-%H%M%S)"
        echo ""
        echo "  ⚠ This unit has locally modified files. Saving them to:"
        echo "      $MODS_DIR"
        mkdir -p "$MODS_DIR"

        # save_local_mods <dest>: a copy of each modified file under its own
        # path, plus one patch that reproduces the set. Either alone recovers the work; together
        # they also show what it was applied to.
        #
        # Deliberately strict — no `|| true` anywhere in here. If a diff
        # cannot be read or a copy cannot be written, this fails while the
        # working tree is still intact, and the reset below never runs. A
        # failure to save must not be followed by a discard.
        save_local_mods() {
            local dir="$PROJECT_ROOT" dest="$1" f
            mkdir -p "$dest"
            # --binary so a changed binary file's bytes survive in the patch
            # as well as in the copy below.
            run_as_repo_owner git -C "$dir" diff HEAD --binary > "$dest/local.patch"
            # -z into a file, because a NUL-delimited list cannot be held in a
            # shell variable and `--name-only` alone returns non-ASCII paths
            # git-quoted ("caf\303\251.txt"), which no file test then matches
            # — the file would be silently skipped and then reset away.
            # Redirecting to a file keeps the git call's own exit status under
            # set -e, unlike a pipe.
            run_as_repo_owner git -C "$dir" diff HEAD --name-only -z > "$dest/.names"
            while IFS= read -r -d "" f; do
                [ -n "$f" ] || continue
                if [ -e "$dir/$f" ] && [ ! -f "$dir/$f" ]; then
                    # The tracked path has been replaced by a directory (or
                    # something else). `reset --hard` would delete whatever is
                    # inside it to restore the tracked file, and there is no
                    # copy to make — so refuse. Verified: a tracked file
                    # replaced by a directory holding an untracked file loses
                    # that file to the reset.
                    echo ""
                    echo "✗ '$f' is tracked as a file but is now something else"
                    echo "  on this unit. Restoring the tracked file would delete"
                    echo "  whatever is there, and this script does not delete what it"
                    echo "  cannot save. Move it aside by hand, then run this again."
                    rm -f "$dest/.names"
                    return 1
                fi
                # A locally DELETED tracked file has nothing to copy; the
                # patch above still records the deletion.
                [ -f "$dir/$f" ] || continue
                install -D "$dir/$f" "$dest/files/$f"
                echo "      $f"
            done < "$dest/.names"
            rm -f "$dest/.names"
        }

        save_local_mods "$MODS_DIR/checkout"

        # Now discard them, so the unit ends up running the commit it says it
        # is running. Only tracked files are touched: untracked files are left
        # alone, because on an appliance an unknown file may be the only copy
        # of something and this script will not delete one.
        # Set BEFORE the reset: a reset that fails part-way may already have
        # discarded modifications, and the trap must not then print "nothing
        # changed" (NEH-215).
        TREE_TOUCHED=1
        run_as_repo_owner git -C "$PROJECT_ROOT" reset --hard HEAD >/dev/null
        echo "  ✓ Saved and reset. To see what was set aside:"
        echo "      ls -R $MODS_DIR"
    fi

    echo ""
    # From here the checkout may stop matching what is running: a failure
    # anywhere below puts it back (0a, and the EXIT trap).
    RESTORE_ARMED=1
    if ! run_as_repo_owner git -C "$PROJECT_ROOT" merge --ff-only "$PULL_UPSTREAM"; then
        echo ""
        echo "✗ Fast-forward to $PULL_UPSTREAM failed. The usual cause left at this"
        echo "  point is an untracked file on the unit that the update would"
        echo "  overwrite — git names it above. Move it aside by hand; this"
        echo "  script will not delete a file it did not put there."
        exit 1
    fi
    echo ""
    fail_point fetched
    hand_over
fi
# --no-pull, or a fetched update.sh that took no hand-over: the phase here.
rename_direct_phase

# ---------------------------------------------------------------------------
# 1. Note the commit being installed. Step 0b has already pulled (or --no-pull
#    said the new code is in place), so HEAD is the NEW version; the rollback
#    target is the previously deployed commit, handled in step 5.
# ---------------------------------------------------------------------------
secure_backup_dir || exit 1
tighten_existing_dumps || true
# git runs as the repo owner: root-run git can fail dubious-ownership on the
# user-cloned repo, and "unknown" here would poison both the snapshot and
# (on success) last-deployed-SHA.
if [ "$CROSSED" -eq 1 ]; then
    # The record's target, checked against HEAD by crossing_check. Before
    # anything is built: the sentinel crossed-merge in pre-update-SHA, then
    # the record at installing, both durable.
    CURRENT_SHA="$CROSS_TARGET"
    if ! state_write 644 "$SHA_FILE" "crossed-merge"$'\n'; then
        echo "✗ Could not write crossed-merge to $SHA_FILE; not installing without it."
        exit 1
    fi
    crossing_set_phase installing || exit 1
else
    CURRENT_SHA="$(run_as_repo_owner git -C "$PROJECT_ROOT" rev-parse HEAD 2>/dev/null || echo "unknown")"
fi
echo "→ Version being installed: $CURRENT_SHA"

# Manual-recovery snapshot, taken BEFORE any build or dependency work so the
# pre-update state is knowable even if this update aborts early (NEH-216).
# Best-effort: a failure to write it never aborts an update. The only reader
# is rollback-update.sh, which uses it solely to say in its summary which
# components (pixi environment, frontend image) still correspond to the
# restored version (NEH-218); it never changes what rollback does. Its
# inputs, pre-update-SHA (step 5) and the dump that is kept (step 7), are
# written by the same run, after this snapshot, so the NEWEST dump and the
# recorded SHA correspond; older retained dumps do not (rollback-update.sh
# warns when an older dump is selected).
# Recording pre-update-SHA this early instead would let an abort-during-build
# pair a fresh SHA with a stale dump.
#
# The lock digest is of backend/pixi.lock as checked out NOW, i.e. the NEW
# lock the pixi step below installs; the pre-update lock is no longer in the
# tree when this script runs. The frontend image recorded here is the one
# that was serving when the PREVIOUS commit was successfully deployed (the
# last-deployed-frontend record, accepted only if it names that same commit).
# It is NOT read from the running container: an update that failed after
# rebuilding leaves the unit serving a new-code image under the old
# last-deployed-SHA, so "what is serving now" does not belong to that commit.
# Empty when there is no record (e.g. a unit provisioned before this field
# existed); rollback then reports the image as unknown.
#
# Several records can share one previously-deployed value (an update that
# aborts before step 5 writes a record but advances nothing), so a record is
# identified by its own file name, which steps 5 and 7 store in
# pre-update-ref together with the dump name.
previous_frontend_image() {
    local want
    want="$(cat "$LAST_DEPLOYED_SHA_FILE" 2>/dev/null)" || return 1
    [ -n "$want" ] || return 1
    [ "$(sed -n 's/^sha: //p' "$LAST_DEPLOYED_FRONTEND_FILE" 2>/dev/null | head -n 1)" = "$want" ] || return 1
    # Only a complete image id counts. A record truncated mid-write leaves a
    # short but non-empty value, and a prefix compared against a full id reads
    # as a definite mismatch — the kind of false certainty this whole record
    # exists to remove. Incomplete evidence must reach rollback as nothing.
    img="$(sed -n 's/^image: //p' "$LAST_DEPLOYED_FRONTEND_FILE" 2>/dev/null | head -n 1)"
    case "$img" in
        sha256:[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;;
        *) return 1 ;;
    esac
    printf '%s\n' "$img"
}
STATE_FILE="$BACKUP_DIR/pre-update-state-$(date +%Y%m%d-%H%M%S)"
if {
    echo "recorded-at: $(date +%Y-%m-%dT%H:%M:%S%z)"
    echo "installing-superproject: $CURRENT_SHA"
    if [ -f "$LAST_DEPLOYED_SHA_FILE" ]; then
        echo "previously-deployed: $(cat "$LAST_DEPLOYED_SHA_FILE")"
    else
        echo "previously-deployed: (no record)"
    fi
    echo "pixi: $(run_as_user "$PIXI_BIN" --version 2>/dev/null || echo '(unavailable)')"
    echo "installing-pixi-lock-sha256: $(file_digest "$PROJECT_ROOT/backend/pixi.lock" || true)"
    echo "previously-deployed-frontend-image: $(previous_frontend_image || true)"
} > "$STATE_FILE" 2>/dev/null; then
    echo "  Pre-update state recorded: $STATE_FILE"
else
    echo "  ⚠ Could not write the pre-update state file ($STATE_FILE) —"
    echo "    check free space on /var/lib/captua. Continuing; the file is"
    echo "    informational only."
    rm -f "$STATE_FILE"
fi
# Same retention policy as the dumps.
# shellcheck disable=SC2012
ls -1t "$BACKUP_DIR"/pre-update-state-* 2>/dev/null | tail -n +$((KEEP_DUMPS + 1)) | while read -r old; do
    rm -f "$old"
done
echo ""

# ---------------------------------------------------------------------------
# 2. Honesty check: does this update need the internet?
#    The dependency manifests (frontend/package*.json, backend/pixi.toml,
#    backend/pixi.lock, backend/package*.json) are compared between the last
#    successfully-deployed commit and HEAD; a change in any of them warns.
#    A crossed install (see CROSSED) is not compared: the previous commit is
#    in the old layout, and the whole install runs.
#
#    Every git call below runs as the repo owner. Root-run git fails
#    dubious-ownership on a user-cloned repo unless SUDO_UID happens to name
#    the owner, which holds for an interactive `sudo ./scripts/update.sh` and
#    not in a service context. With stderr discarded that failure is
#    invisible, and the script would report "no previous-deploy record
#    found" with the record present and correct, and never reach the offline
#    determination (NEH-271). The same reasoning governs CURRENT_SHA above
#    and rollback-update.sh's checkout.
# ---------------------------------------------------------------------------
NEEDS_INTERNET=0
# PREV_DEPLOYED_SHA and PREV_RECORD_STATE were read in step 0a, before the
# fetch.

# Likewise for the object check: cat-file -e exits 1 when the object is really
# absent and 128 when it could not be run or read. Only the first justifies
# saying the commit is not in this repository.
PREV_OBJ_STATE=skipped
if [ "$PREV_RECORD_STATE" = present ] && [ "$PREV_DEPLOYED_SHA" != "$CURRENT_SHA" ]; then
    PREV_OBJ_STATUS=0
    run_as_repo_owner git -C "$PROJECT_ROOT" cat-file -e "$PREV_DEPLOYED_SHA^{commit}" 2>/dev/null \
        || PREV_OBJ_STATUS=$?
    case "$PREV_OBJ_STATUS" in
        0) PREV_OBJ_STATE=present ;;
        1) PREV_OBJ_STATE=missing ;;
        *) PREV_OBJ_STATE=uncheckable ;;
    esac
fi

if [ "$CROSSED" -eq 1 ]; then
    NEEDS_INTERNET=1
    echo "  • This is the first install in the merged layout: the whole install"
    echo "    runs, with nothing compared against the version before the crossing."
elif [ "$PREV_OBJ_STATE" = present ]; then
    MANIFESTS="frontend/package.json frontend/package-lock.json backend/pixi.toml backend/pixi.lock backend/package.json backend/package-lock.json"
    # $MANIFESTS is a space-separated list of pathspecs; word splitting is
    # intended here. Captured by assignment: a diff that cannot be read is a
    # change that cannot be ruled out.
    # shellcheck disable=SC2086
    if ! CHANGED_MANIFESTS="$(run_as_repo_owner git -C "$PROJECT_ROOT" diff --name-only "$PREV_DEPLOYED_SHA" "$CURRENT_SHA" -- $MANIFESTS 2>/dev/null)"; then
        NEEDS_INTERNET=1
        echo "  • Could not compare the dependency manifests with the deployed version."
    elif [ -n "$CHANGED_MANIFESTS" ]; then
        NEEDS_INTERNET=1
        echo "  • Dependencies changed: $(printf '%s' "$CHANGED_MANIFESTS" | tr '\n' ' ' | sed 's/ *$//')."
    fi
else
    # Three different situations reach this branch, and only the first is a
    # missing record: no usable record, a recorded commit that is missing or
    # cannot be checked, and an ordinary redeploy of the commit already
    # checked out. Each gets its own message, so that an operator is never
    # told the record is missing when it is present and correct.
    #
    # The conservative NEEDS_INTERNET=1 stays in all three. For a redeploy of
    # the same commit nothing can have changed, so it is stricter than it
    # needs to be.
    NEEDS_INTERNET=1
    case "$PREV_RECORD_STATE:$PREV_OBJ_STATE" in
        absent:*)
            echo "  • No previous-deploy record found — cannot confirm this update is offline-safe." ;;
        unreadable:*)
            echo "  • The previous-deploy record exists but could not be read, so the"
            echo "    change cannot be inspected — cannot confirm this update is"
            echo "    offline-safe." ;;
        empty:*)
            echo "  • The previous-deploy record is empty — cannot confirm this update"
            echo "    is offline-safe." ;;
        *:missing)
            echo "  • The recorded previous deploy ($PREV_DEPLOYED_SHA) is not in this"
            echo "    repository, so the change cannot be inspected — cannot confirm"
            echo "    this update is offline-safe." ;;
        *:uncheckable)
            echo "  • Could not check whether the recorded previous deploy"
            echo "    ($PREV_DEPLOYED_SHA) is in this repository, so the change cannot be"
            echo "    inspected — cannot confirm this update is offline-safe." ;;
        *)
            # The record is present and equals HEAD: an ordinary redeploy of the
            # commit already deployed. The record is correct; there is simply no
            # change to inspect.
            echo "  • Already deployed at this commit, so there is no change to inspect;"
            echo "    treating the update as possibly needing internet anyway." ;;
    esac
fi

if [ "$NEEDS_INTERNET" -eq 1 ]; then
    echo ""
    echo "⚠  This update may need INTERNET access."
    echo "   It rebuilds the frontend and/or re-solves backend dependencies,"
    echo "   which can reach the npm / conda registries. If this appliance is"
    echo "   offline right now, the update will likely fail partway."
    echo ""
    if [ "$ASSUME_YES" -eq 1 ]; then
        echo "   --yes given: continuing without prompting."
        echo ""
    elif [ ! -t 0 ]; then
        echo "✗ No terminal to confirm on, and --yes was not given. Aborting."
        echo "  Re-run with internet available, or pass --yes to proceed anyway."
        exit 1
    else
        printf "   Continue anyway? [y/N] "
        read -r reply
        case "$reply" in
            y|Y|yes|YES) echo "" ;;
            *) echo ""
               if [ "$RENAME_CHANGED" -eq 1 ] || [ "$RENAME_BEGUN" -eq 1 ] || [ "$RENAMED" -eq 1 ]; then
                   echo "Aborted by operator. The move to the captua names has begun, so"
                   echo "nothing is put back; the state of the unit follows."
               elif [ "$RESTORE_ARMED" -eq 1 ]; then
                   echo "Aborted by operator. Putting the code back..."
               else
                   echo "Aborted by operator. The code and the service are as they were;"
                   echo "the backup directory's permissions and a pre-update state record"
                   echo "may have been written."
               fi
               exit 1 ;;
        esac
    fi
fi

# ---------------------------------------------------------------------------
# 3. Rebuild frontend image (network/compile risk — done BEFORE stopping).
# ---------------------------------------------------------------------------
# On --no-pull the checkout was already new when this script started; from
# here this script changes things under it, so a failure puts the code back
# with them.
RESTORE_ARMED=1
echo "→ Rebuilding frontend image..."
BUILD_STARTED=1
$COMPOSE build frontend
echo ""
fail_point build

# ---------------------------------------------------------------------------
# 4. Update pixi environment (network risk — done BEFORE stopping).
# ---------------------------------------------------------------------------
echo "→ Updating backend dependencies (pixi)..."
NEW_LOCK_DIGEST="$(file_digest "$PROJECT_ROOT/backend/pixi.lock" || true)"
PREV_LOCK_DIGEST="$(lock_digest_at "$RESTORE_SHA" || true)"
if [ -n "$PREV_LOCK_DIGEST" ] && [ "$PREV_LOCK_DIGEST" = "$NEW_LOCK_DIGEST" ]; then
    echo "  backend/pixi.lock is unchanged by this update."
else
    echo "  backend/pixi.lock changes in this update (or could not be compared). If"
    echo "  the update fails, putting the old environment back may need the network."
fi
cd "$PROJECT_ROOT/backend"
PIXI_INSTALL_STARTED=1
run_as_user "$PIXI_BIN" install --locked
cd "$PROJECT_ROOT"
echo ""
fail_point pixi

# ---------------------------------------------------------------------------
# 4b. CHDK camera USB access (libusb + udev rule + group membership).
#     setup.sh only runs once, at first provisioning — this is the only path
#     an appliance already in the field takes to a new release. Without it
#     here too, an appliance upgrading to a release with the CHDK backend
#     would still have no udev rule and no group membership, and a camera
#     that cannot be opened would look exactly like a broken backend.
#     Shared with setup.sh via scripts/provision-chdk-usb.sh (idempotent,
#     touches neither the running service nor anything this script restarts).
# ---------------------------------------------------------------------------
"$SCRIPT_DIR/provision-chdk-usb.sh"

# ---------------------------------------------------------------------------
# 4c. Offsite catalogue backup: pinned rclone + the per-unit B2 remote.
#     Same reasoning as 4b. setup.sh runs once, at first provisioning, so this
#     is the only path an appliance already in the field takes to a release
#     whose backend uploads through rclone. Without it here, such a unit would
#     run a backup path with no rclone to run it.
#
#     Idempotent. It uses the network in two cases only: to fetch the pinned
#     build when the rclone present is missing or below the floor, and to
#     check a newly written credential against its bucket. A unit that
#     already has a good rclone takes neither path here — provision-rclone.sh's
#     step 2 finds the
#     existing credential and never probes — so on a provisioned unit this
#     is a no-op costing one version check.
#
#     --advisory, unlike setup.sh's plain call: here a merely-offline unit must
#     not lose an otherwise fine update over a backup binary it could not
#     fetch. The full diagnosis is printed either way; only the exit status
#     differs, and the next update with a connection provisions it.
# ---------------------------------------------------------------------------
"$SCRIPT_DIR/provision-rclone.sh" --advisory

# ---------------------------------------------------------------------------
# 4d. Unit name, first half: what renaming digitool to captua needs, installed
#     while the unit still serves (avahi-utils from apt, the digitool.local
#     alias service, its NetworkManager hook, and the captua.service drop-in that
#     finishes an interrupted rename). Renames nothing; the switch is in 6b.
#     apt is tried under --no-pull too: the 0.1.0 install runs --no-pull on
#     units that are online. Only --offline skips it, and a unit without
#     avahi-utils then keeps its name. Advisory for the reason 4c is.
# ---------------------------------------------------------------------------
if [ "$OFFLINE" -eq 1 ]; then
    "$SCRIPT_DIR/provision-hostname.sh" --prepare --advisory --offline
else
    "$SCRIPT_DIR/provision-hostname.sh" --prepare --advisory
fi

# ---------------------------------------------------------------------------
# 4e. Wi-Fi permissions: the polkit rule that lets pi, the user the backend
#     runs as, scan, join and forget Wi-Fi networks through NetworkManager.
#     setup.sh runs once, at first provisioning, so an appliance already in
#     the field receives the rule from update.sh. Without the rule, joining a
#     network from Captua's settings is refused on such a unit.
#     A unit updated by an update.sh that does not hand over after its pull
#     (0.3.1 and earlier, NEH-337) receives the rule on the next update, or
#     from one run of `sudo scripts/install-network-permissions.sh`. New
#     units receive it from setup.sh.
#     Idempotent, needs no network, and restarts nothing. Not advisory: the
#     script exits non-zero on a bad argument, when mktemp or the write of the
#     temporary file fails, when the write into /etc fails, and when a
#     directory sits at the rule's path. A missing rules directory is a
#     warning with exit 0.
# ---------------------------------------------------------------------------
echo "→ Configuring Wi-Fi permissions..."
"$SCRIPT_DIR/install-network-permissions.sh"
echo ""

# ---------------------------------------------------------------------------
# 4f. Privileged helper: /usr/local/bin/captua-system-helper and its sudoers
#     entry. setup.sh installs them once, at first provisioning, so a unit
#     already in the field receives a helper with new verbs from update.sh.
#     Without it such a unit keeps the helper it was installed with: pairing
#     with Fisqua needs the restart-backend verb and is refused there.
#     A unit updated by an update.sh that does not hand over after its pull
#     (0.3.1 and earlier, NEH-337) receives the helper on the next update, or
#     from one run of `sudo scripts/install-system-helper.sh`.
#     Runs while the old backend still serves. The helper only gains verbs
#     between versions, so the old backend works with the new helper, and a
#     restored update keeps it.
#     Idempotent, needs no network, and restarts nothing. Not advisory: the
#     script exits non-zero when the helper source is missing, when a copy
#     into place fails, and when visudo rejects the sudoers file, which is
#     then not installed.
# ---------------------------------------------------------------------------
"$SCRIPT_DIR/install-system-helper.sh"
echo ""

# ---------------------------------------------------------------------------
# 5. Trial backup, while the old stack is STILL RUNNING. pg_dump takes one
#    transactional snapshot, so this is safe on a live database, and a backup
#    that cannot be written (no space, a broken pg_dump) then aborts the update
#    with the appliance untouched, before any downtime.
#
#    This dump is NOT what a failed update restores: the unit keeps serving
#    until step 6, and anything written after the snapshot would be lost by
#    restoring it. The dump the restore uses is taken in step 7, with the
#    backend stopped, and replaces this one once it is verified.
# ---------------------------------------------------------------------------
echo "→ Making sure the database is up so we can back it up..."
# Probe container state WITHOUT mutating anything. An unconditional
# `up -d db` here could recreate a running db container — and try to recreate
# the project network under the live stack — whenever the new code changed
# the compose config or image: that is what took Rionegro down on 2026-08-03.
# If db is already running we use it as-is; only when it is not do we start
# it, with --no-recreate so a pending config/image change cannot recreate
# containers while the old stack may still be serving. (--no-recreate is
# container-scoped; the full, clean recreate happens after the service is
# stopped, in step 7.)
if ! RUNNING_SERVICES="$($COMPOSE ps --services --status running 2>/dev/null)"; then
    echo "✗ Cannot determine container state (docker compose ps failed)."
    echo "  Aborting before touching anything."
    exit 1
fi
if ! echo "$RUNNING_SERVICES" | grep -qx db; then
    DB_STARTED_BY_US=1
    STACK_TOUCHED=1
    $COMPOSE up -d --no-recreate db
fi

echo "  Waiting for PostgreSQL to be ready..."
for i in $(seq 1 30); do
    if $COMPOSE exec -T db pg_isready -U "$DATABASE_USER" -d "$DATABASE_NAME" >/dev/null 2>&1; then
        echo "  Database ready."
        break
    fi
    if [ "$i" -eq 30 ]; then
        echo "✗ Database did not become ready after 60s — cannot take a safe backup."
        echo "  Aborting the update."
        exit 1   # EXIT trap reports the actual state (touched or untouched)
    fi
    sleep 2
done

TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
# The commit every dump of this run is bound to (see dump_name): the version
# running, or crossed-merge in a crossed install.
if [ "$CROSSED" -eq 1 ]; then
    DUMP_BIND=crossed-merge
else
    DUMP_BIND="$RESTORE_SHA"
fi
DUMP_FILE="$(dump_name "$TIMESTAMP" "$DUMP_BIND")"
echo "→ Trial backup while the unit still serves (checks pg_dump and free space;"
echo "  replaced by the backup taken with the backend stopped in step 7):"
echo "    $DUMP_FILE"
# Through take_dump: written 0600 under an unselectable name, verified, then
# published.
if ! take_dump "$DUMP_FILE"; then
    echo "  Refusing to migrate without a real backup. Aborting."
    exit 1   # EXIT trap reports the actual state
fi
DUMP_BYTES="$DUMP_TAKEN_BYTES"
BACKUP_VERIFIED=1
echo "  ✓ Backup written (${DUMP_BYTES} bytes)."

# Record the commit to roll back to, next to the dump, for rollback-update.sh.
# IMPORTANT: step 0b has already pulled the new code (or --no-pull found it
# in place), so HEAD ($CURRENT_SHA) is the NEW version. The rollback target
# is the commit that was RUNNING before this update — RESTORE_SHA, from
# last-deployed-SHA or the pre-pull HEAD (step 0a) — never the new HEAD.
if [ "$CROSSED" -eq 1 ]; then
    # Written already (step 1): crossed-merge, on which rollback-update.sh
    # refuses.
    echo "  No rollback target recorded (pre-update-SHA says crossed-merge): the"
    echo "  version before this one is in the layout before the merge, kept at"
    echo "  $CROSS_PRE_DIR."
elif [ -n "$RESTORE_SHA" ]; then
    # The same commit a failure here restores to (0a), so that the rollback
    # the failure output names returns the code to it too.
    echo "$RESTORE_SHA" > "$SHA_FILE"
    echo "  Rollback target recorded: $RESTORE_SHA"
else
    # No record of the previously deployed version. Writing HEAD here would
    # make rollback-update.sh "roll back" to the very version being installed,
    # so record nothing: the DB restore still works without it.
    rm -f "$SHA_FILE"
    echo "  ⚠ No record of the previously deployed version — if this update"
    echo "    needs rolling back, rollback-update.sh will restore the database"
    echo "    but cannot switch the code back automatically."
fi

# Bind this attempt's state record to this attempt's dump, so rollback can
# tell which record describes the dump it restores (several attempts can
# share one previously-deployed commit). No record written, no reference:
# rollback then reports the pixi environment and frontend image as unknown.
if [ -f "$STATE_FILE" ]; then
    if ! {
        echo "state: $(basename "$STATE_FILE")"
        echo "dump: $(basename "$DUMP_FILE")"
    } > "$REF_FILE" 2>/dev/null; then
        rm -f "$REF_FILE" || true
    fi
else
    rm -f "$REF_FILE" || true
fi

# Retention: keep only the newest $KEEP_DUMPS dumps, and the one the default
# rollback takes (prune_dumps).
echo "→ Pruning old backups (keeping newest $KEEP_DUMPS)..."
prune_dumps
echo ""

# ---------------------------------------------------------------------------
# 6. Stop the service. From HERE the EXIT trap restores the previous version
#    and starts it on any failure. (The db container — whether it was already up under the service
#    or started by us for the backup — is stopped by systemd's stop path via
#    docker compose; we bring it back for the migration below.)
# ---------------------------------------------------------------------------
echo "→ Stopping service to apply migrations..."
SERVICE_STOPPED=1
mark_update_page
systemctl stop captua 2>/dev/null || true
# systemd runs ExecStop (stop.sh) only for an ACTIVE unit. If captua was already
# failed or inactive, the containers can still be up under their
# restart: unless-stopped policy — so tear down explicitly here.
# --remove-orphans also clears containers whose service no longer exists in
# the compose files; without it a stale container keeps an endpoint on the
# project network and wedges every later network operation (NEH-214).
$COMPOSE down --remove-orphans
assert_stack_gone
# assert_stack_gone sees only Docker. The backend runs natively, and one that
# survived the stop could reconnect once the db is back and write after the
# backup below, and a restore would then discard those writes. So the stop has
# to be confirmed (unit inactive or failed, no main PID, no uvicorn) before
# any backup or migration; otherwise abort here, with the database untouched.
if ! wait_backend_stopped; then
    echo "✗ The backend did not stop: captua is still active, or a"
    echo "  'uvicorn app.main:app' process survives (systemctl status captua; pgrep -af uvicorn)."
    echo "  Aborting before the backup and the migration; the database is untouched."
    exit 1   # EXIT trap: no migration ran, so it restores code and image and starts the previous version
fi
# The stack is down: the update page answers on port 80 until the start.
show_update_page
echo ""
fail_point stopped

# ---------------------------------------------------------------------------
# 6b. Unit name, second half: rename digitool to captua, keeping
#     digitool.local as an alias (scripts/provision-hostname.sh). Here, with
#     the stack stopped, because it rewrites .env (HOST_IP, CORS_ORIGINS),
#     which only a start reads. Only a unit named digitool with
#     HOST_IP=digitool.local is renamed; it checks that both names resolve
#     and undoes itself if they do not.
#
#     Never fatal: a unit that keeps the name digitool works, and the guard
#     below keeps an unexpected exit status from reaching the EXIT trap. A
#     failure later in this update restores the previous code but not the
#     name, and the previous code works under it: its frontend calls
#     http://${HOST_IP}/api, captua.local now, and CORS_ORIGINS lists both
#     names.
# ---------------------------------------------------------------------------
if ! "$SCRIPT_DIR/provision-hostname.sh" --switch --advisory; then
    echo "⚠ The rename to captua did not finish; the unit keeps its current name."
fi
echo ""

# ---------------------------------------------------------------------------
# 7. Apply DB migrations.
# ---------------------------------------------------------------------------
echo "→ Starting database for migrations..."
$COMPOSE up -d db

echo "  Waiting for PostgreSQL to be ready..."
for i in $(seq 1 30); do
    if $COMPOSE exec -T db pg_isready -U "$DATABASE_USER" -d "$DATABASE_NAME" >/dev/null 2>&1; then
        echo "  Database ready."
        break
    fi
    if [ "$i" -eq 30 ]; then
        echo "✗ Database did not become ready after 60s."
        exit 1   # EXIT trap restores the previous version
    fi
    sleep 2
done

# The backup a failed update restores, taken now that nothing writes: the
# backend is stopped and only the db container runs. Through take_dump, as
# the trial dump in step 5, bound to the same commit.
RESTORE_DUMP="$(dump_name "$(date +%Y%m%d-%H%M%S)" "$DUMP_BIND")"
if [ "$RESTORE_DUMP" = "$DUMP_FILE" ]; then
    RESTORE_DUMP="$(dump_name "$(date +%Y%m%d-%H%M%S)-stopped" "$DUMP_BIND")"
fi
echo "→ Backing up the database with the backend stopped, to:"
echo "    $RESTORE_DUMP"
DUMP_STARTED_AT="$(date +%s)"
if ! take_dump "$RESTORE_DUMP"; then
    echo "  Refusing to migrate without a real backup."
    exit 1   # EXIT trap: no migration ran, so the database is untouched
fi
RESTORE_DUMP_BYTES="$DUMP_TAKEN_BYTES"
RESTORE_DUMP_VERIFIED=1
echo "  ✓ Backup written (${RESTORE_DUMP_BYTES} bytes, $(( $(date +%s) - DUMP_STARTED_AT ))s)."
# It replaces the trial dump: rollback-update.sh takes the newest dump and the
# one pre-update-ref names, and both must now be this one.
if [ -f "$STATE_FILE" ]; then
    if ! {
        echo "state: $(basename "$STATE_FILE")"
        echo "dump: $(basename "$RESTORE_DUMP")"
    } > "$REF_FILE" 2>/dev/null; then
        rm -f "$REF_FILE" || true
    fi
fi
rm -f "$DUMP_FILE"
DUMP_FILE="$RESTORE_DUMP"
fail_point dumped

echo "→ Applying migrations..."
cd "$PROJECT_ROOT/backend"
# Checked again: nothing may have started a backend since the backup.
if ! wait_backend_stopped; then
    echo "✗ A backend is running again; aborting before the migration. The"
    echo "  database is untouched."
    exit 1
fi
# Set before the call: a migration that fails part-way can leave the database
# changed, and the restore then loads this run's dump. The record goes down
# first, for a run killed during the migration: until this update either
# succeeds or restores the database, code and database may not agree. In a
# crossed install the record is the crossing record, at migrating, naming
# the verified dump.
if [ "$CROSSED" -eq 1 ]; then
    if ! crossing_set_phase migrating "$RESTORE_DUMP"; then
        echo "  Not migrating without it."
        exit 1
    fi
elif [ "$RENAMED" -eq 1 ]; then
    # After the rename phase the record is the rename record, at migrating,
    # naming the verified dump; the start flag is set already (finish).
    if ! rename_set_install migrating "$RESTORE_DUMP"; then
        echo "  Not migrating without it."
        exit 1
    fi
elif ! write_unresolved_marker migrated-not-restored; then
    # Nothing has been migrated: whatever of the record and the flag went
    # down would only keep the previous version from starting again.
    clear_unresolved_marker
    echo "✗ Could not write $UNRESOLVED_FILE with its start flag and drop-in;"
    echo "  not migrating without them."
    exit 1
fi
MIGRATION_STARTED=1
run_as_user "$PIXI_BIN" run db-upgrade
cd "$PROJECT_ROOT"
echo ""
# The revision the database is now at, for the record a later failure writes.
MIGRATED_REVISION="$($COMPOSE exec -T db psql -U "$DATABASE_USER" -d "$DATABASE_NAME" -Atc 'SELECT version_num FROM alembic_version' 2>/dev/null | tr '\n' ' ' | sed 's/ *$//' || true)"
fail_point migrate

echo "→ Stopping database..."
$COMPOSE down --remove-orphans
assert_stack_gone
echo ""

# ---------------------------------------------------------------------------
# 8. Restart the service on the new version.
# ---------------------------------------------------------------------------
# The migration finished and the database is at the new version's head, with
# the new code checked out: the two agree, so the start flag goes. Before it
# does, the record is rewritten to what a run cut off from here on leaves:
# the new version started (or about to), possibly serving, possibly holding
# new data. It stays until the new version is healthy.
# In a crossed install the crossing record goes to starting, then the flag
# is removed, both durably; from here a reboot can start the new version
# (the accepted limit, see crossing_check's rules).
if [ "$CROSSED" -eq 1 ]; then
    if ! crossing_set_phase starting; then
        echo "  Not starting the new version."
        exit 1
    fi
    if ! state_remove "$UNRESOLVED_FLAG"; then
        echo "✗ Could not remove $UNRESOLVED_FLAG; not starting the new version."
        exit 1
    fi
elif [ "$RENAMED" -eq 1 ]; then
    if ! rename_set_install starting; then
        echo "  Not starting the new version."
        exit 1
    fi
    if ! state_remove "$UNRESOLVED_FLAG"; then
        echo "✗ Could not remove $UNRESOLVED_FLAG; not starting the new version."
        exit 1
    fi
else
    if ! write_unresolved_marker started-failed; then
        echo "✗ Could not rewrite $UNRESOLVED_FILE; not starting the new version."
        exit 1   # EXIT trap: the migration ran, so it restores code and database
    fi
    rm -f "$UNRESOLVED_FLAG" 2>/dev/null || true
fi
echo "→ Starting service..."
NEW_STARTED_AT="$(date +%s)"
end_update_page
systemctl start captua
fail_point started
echo "  Waiting up to ${HEALTH_TIMEOUT}s for the backend to answer /health..."
if wait_for_health "$HEALTH_TIMEOUT"; then
    NEW_SERVED=1
    echo "  Service running and the backend answers /health ✓"
    fail_point served
else
    echo "✗ The new version did not come up: the backend did not answer /health"
    echo "  within ${HEALTH_TIMEOUT}s."
    exit 1   # EXIT trap restores the previous version
fi
echo ""

# A crossed install's success, in order: last-deployed-SHA, then the
# checkpointed phase (the checkpoint is both, on disk), then the frontend
# record, then the crossing record removed. A failure after the checkpoint
# ends the run with the version running (crossed_on_exit).
if [ "$CROSSED" -eq 1 ]; then
    if ! state_write 644 "$LAST_DEPLOYED_SHA_FILE" "$CURRENT_SHA"$'\n'; then
        echo "✗ Could not write $LAST_DEPLOYED_SHA_FILE."
        exit 1
    fi
    crossing_set_phase checkpointed || exit 1
    # The finishing run's rule (crossing_check, checkpointed): the crossing
    # record goes only once last-deployed-frontend names the running image.
    # An image that cannot be read ends the run here, past the checkpoint:
    # crossed_on_exit leaves the version running and the record at
    # checkpointed, and the next run completes it.
    DEPLOYED_IMAGE="$(frontend_image_id || true)"
    if [ -z "$DEPLOYED_IMAGE" ]; then
        echo "✗ The running frontend image could not be read, so it cannot be recorded in"
        echo "  $LAST_DEPLOYED_FRONTEND_FILE; the crossing record is kept."
        exit 1
    fi
    if ! state_write 644 "$LAST_DEPLOYED_FRONTEND_FILE" "sha: $CURRENT_SHA"$'\n'"image: $DEPLOYED_IMAGE"$'\n'; then
        echo "✗ Could not write $LAST_DEPLOYED_FRONTEND_FILE."
        exit 1
    fi
    if ! crossing_record_remove; then
        echo "✗ Could not remove the crossing record $CROSS_RECORD."
        exit 1
    fi
    echo "→ The crossing is complete: the crossing record ($CROSS_RECORD) is removed."
    echo ""
# After the rename phase: last-deployed-SHA, then the record's install line
# at done, both durable, then the frontend record.
elif [ "$RENAMED" -eq 1 ]; then
    if ! state_write 644 "$LAST_DEPLOYED_SHA_FILE" "$CURRENT_SHA"$'\n'; then
        echo "✗ Could not write $LAST_DEPLOYED_SHA_FILE."
        exit 1
    fi
    rename_set_install done || exit 1
    DEPLOYED_IMAGE="$(frontend_image_id || true)"
    if [ -z "$DEPLOYED_IMAGE" ] || ! state_write 644 "$LAST_DEPLOYED_FRONTEND_FILE" "sha: $CURRENT_SHA"$'\n'"image: $DEPLOYED_IMAGE"$'\n'; then
        rm -f "$LAST_DEPLOYED_FRONTEND_FILE" || true
    fi
    RENAMED=0
# Success: record this commit as the last good deploy, and disarm the trap.
# Never write "unknown" — that would destroy a valid record (from
# provisioning or a previous update) and break the next rollback.
elif [ "$CURRENT_SHA" != "unknown" ]; then
    echo "$CURRENT_SHA" > "$LAST_DEPLOYED_SHA_FILE"
    # Immediately after: from here the deploy record names what is running.
    clear_unresolved_marker
    # Record the image that is serving now, against this commit, where the
    # provenance is known. Best-effort: a missing record only makes a later
    # rollback report the image as unknown.
    DEPLOYED_IMAGE="$(frontend_image_id || true)"
    if [ -n "$DEPLOYED_IMAGE" ] && {
        echo "sha: $CURRENT_SHA"
        echo "image: $DEPLOYED_IMAGE"
    } > "$LAST_DEPLOYED_FRONTEND_FILE" 2>/dev/null; then
        :
    else
        rm -f "$LAST_DEPLOYED_FRONTEND_FILE" || true
    fi
else
    echo "⚠ Could not resolve the installed commit; last-deployed-SHA left unchanged."
fi
# The record written before the migration: code and database now agree, on
# the version recorded as deployed (cleared above, with the deploy record;
# again here for a commit that could not be resolved). A crossed install
# wrote none, and its flag is already gone.
[ "$CROSSED" -eq 1 ] || clear_unresolved_marker
UPDATE_OK=1
SERVICE_STOPPED=0

relaunch_kiosk "the new version's address"

# ---------------------------------------------------------------------------
# Done
# ---------------------------------------------------------------------------
echo "=========================================="
echo " Update complete!"
echo "=========================================="
echo ""
echo "  Now running version: $CURRENT_SHA"
echo "  A pre-update backup was saved at:"
echo "    $DUMP_FILE"
if [ "$CROSSED" -eq 1 ]; then
    echo "  The previous checkout, before the merge, is kept at:"
    echo "    $CROSS_PRE_DIR"
    echo "  Once a crossing is complete there is no rollback across the merge:"
    echo "  a problem with this version is fixed with a later update."
elif [ "$RENAME_CHANGED" -eq 1 ]; then
    echo "  This update moved the unit to the captua names (record: $RENAME_RECORD)."
    echo "  rollback-update.sh does not move it back to the dtk names."
else
    echo "  If something looks wrong, you can roll back with:"
    echo "    sudo $SCRIPT_DIR/rollback-update.sh"
fi
echo ""
echo "  Frontend: http://localhost (nginx), or http://$(hostname 2>/dev/null || echo captua).local from the network"
echo "  Backend:  http://localhost:8000/health"
echo "  Logs:     journalctl -u captua -f"
echo ""
