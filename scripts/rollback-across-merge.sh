#!/bin/bash
# Roll a unit back across the merge: from the merged layout, where frontend/
# and backend/ are folders of one repository, to the checkout the bridge
# release kept at <root>.pre-merge when it crossed the unit, with the
# database as it was before the crossed install's migration.
#
# Usage: sudo <root>/scripts/rollback-across-merge.sh [--yes] [--accept-lost-stems]
#        sudo <root>.post-merge/scripts/rollback-across-merge.sh --resume-after-restore
#   --yes        no confirmation prompt (for scripted use).
#   --accept-lost-stems
#                restore although volumes would be cut off from their files
#                (the check rollback-update.sh makes, below).
#   --resume-after-restore
#                after a run that stopped at restoring, exchanging,
#                reinstalling or starting: the database is checked to hold
#                the dump's data (the data of a fresh pg_dump against the
#                dump file's, the file checked against the digest recorded
#                before the load), and the run goes on from the phase the
#                record names. Nothing is restored by it. A database that is
#                not the dump's (a load that failed, or the old version having
#                saved data once started) is refused: restore the dump by
#                hand, then resume.
# It runs as root, from the merged checkout (at <root> until the exchange,
# at <root>.post-merge after it), under the update lock update.sh and
# rollback-update.sh take.
#
# When it may run: a crossing record (/etc/dtk/crossing) at crossed,
# installing, migrating or starting, the crossed install's states before its
# checkpoint (or no install yet). The record's identities and paths are the
# authority, validated as update.sh validates them: the root is the new
# checkout at the target, <root>.new is absent, <root>.pre-merge is the
# previous checkout at the old commit, the start flag the crossing set is
# there. At crossed and installing no migration has run: there is no dump to
# restore (`dump none`). At migrating and starting the dump is the record's
# `dump` line. Anything else is refused, naming what differs, with nothing
# changed. After a completed crossing (the crossing record at checkpointed,
# or gone) there is no rollback across the merge in this release: problems
# on the merged layout are fixed forward, with an update.
# Before anything is stopped:
#   • the old checkout is clean and on its pins (no modified or staged
#     tracked file, every submodule initialised and on the commit the
#     superproject pins, no assume-unchanged or skip-worktree entry: the
#     bridge's own checks), checked again at every resume before it goes on;
#   • every path the run creates, <root>.post-merge and the .env backup, is
#     absent;
#   • the old frontend image, named by the last-deployed-frontend record of
#     the old commit, is on this unit (a rebuild would run npm and may need
#     the network);
#   • the database is the standard one: the old checkout's backend, with
#     the merged .env (the one it runs with after reinstalling), resolves
#     DATABASE_HOST to localhost or 127.0.0.1 (unset, its default is db,
#     which is not that endpoint) and DATABASE_PORT to the port the old
#     checkout's Compose configuration publishes for the db container; the
#     four values are literal in every file the backend reads (no "$", which
#     python-dotenv would interpolate against an environment the probe does
#     not have); all of it is checked again on every entry to restoring and
#     starting. The restore and every digest run
#     inside that container (docker compose exec db); the backend connects
#     to localhost at that published port, which Compose forwards to the
#     same container, so both reach one server. Anything else is refused.
#
# The phases, kept in its own record, ACR_RECORD (/etc/dtk/rollback-across-
# merge), written durably before each phase begins and read with the
# crossing record's rules (no symlinks, root's, 0600 in a 0700 directory,
# the exact header and fields):
#   stopping      the start flag set, durably, then the service stopped.
#   restoring     the database loaded from the dump (none: nothing done),
#                 as rollback-update.sh loads one, under the merged
#                 checkout's tools, and checked to be the dump's.
#   exchanging    <root> and <root>.pre-merge exchanged in one rename
#                 (renameat2 RENAME_EXCHANGE), then the merged checkout,
#                 now at <root>.pre-merge, renamed <root>.post-merge.
#   reinstalling  from the old checkout: the merged .env copied over the old
#                 one (the database role's password may have been set from
#                 it after the crossing, and a dump carries no role
#                 passwords; the old one is kept in backups/ as
#                 env-before-rollback-<timestamp>, 0600), the system helper
#                 and its drop-in (install-system-helper.sh), the Wi-Fi rule
#                 (install-network-permissions.sh), the start guard's
#                 drop-in, and the old frontend image tagged again. Not run
#                 again: provision-chdk-usb, provision-rclone and
#                 provision-hostname, the same in both layouts and able to
#                 use the network; the rename to captua is not undone (no
#                 update or rollback undoes it, and the old code runs under
#                 it). The pixi environment is the old checkout's own, which
#                 the crossing copied and never changed.
#   starting      the flag removed, durably, the service started, /health;
#                 then last-deployed-frontend and the checkpoint, the
#                 durable write of last-deployed-SHA = the old commit,
#                 followed by the record at done.
#   done          the crossing record, the crossed-merge sentinel
#                 (pre-update-SHA, when it reads crossed-merge) and this
#                 record removed, in that order, each durably.
#                 <root>.post-merge is kept.
# The rule: every exit and resume decision reads the record from disk.
#   • A failure or a signal at stopping: the service is stopped and the
#     flag kept; the next run starts again from stopping.
#   • At restoring, exchanging, reinstalling or starting: no automatic
#     restore beyond phase 2. The service is stopped, the flag set again,
#     the record kept; the next run refuses, printing the phase, the dump
#     and the ways out (--resume-after-restore, or restoring the dump by
#     hand first). From the flag's removal to the record at done a reboot
#     can start the old version; that is the accepted limit, and the next
#     run refuses at starting.
#   • At done: the unit is left running. A later run of this script
#     finishes it when the old checkout is at the root at its commit,
#     deployed and healthy (removing what of the crossing record and the
#     sentinel is left); a record at done is otherwise finished business,
#     removed by any of the three scripts in the states across_done_settle
#     names.
#
# Test only: CAPTUA_ACROSS_FAIL_AT=<phase> (DTK_ too) fails right after the
# durable write of <phase> (stopping restoring exchanging reinstalling
# starting done), =exchanged after the exchange and before the rename,
# =uncrossed after the crossing record is removed at done, before the
# sentinel; =cleared after the sentinel, before the record.
# CAPTUA_ACROSS_KILL_AT=term:<phase> sends this script SIGTERM right after
# the durable write of <phase>. Never set either on an appliance in
# service.
#
# Version: 0.3.1

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF_ROOT="$(dirname "$SCRIPT_DIR")"
# shellcheck source=captua-env.sh
. "$SCRIPT_DIR/captua-env.sh"

ASSUME_YES=0
ACCEPT_LOST_STEMS=0
RESUME=0
USAGE="Usage: sudo ./scripts/rollback-across-merge.sh [--yes] [--accept-lost-stems] [--resume-after-restore]"
for arg in "$@"; do
    case "$arg" in
        --yes|-y) ASSUME_YES=1 ;;
        --accept-lost-stems) ACCEPT_LOST_STEMS=1 ;;
        --resume-after-restore) RESUME=1 ;;
        *) echo "Unknown argument: $arg"; echo "$USAGE"; exit 2 ;;
    esac
done

FAIL_AT="$(captua_env ACROSS_FAIL_AT)"
case "$FAIL_AT" in
    ""|stopping|restoring|exchanging|exchanged|reinstalling|starting|done|uncrossed|cleared) ;;
    *) echo "✗ DTK_ACROSS_FAIL_AT='$FAIL_AT' is not a point this script knows (test only)."; exit 2 ;;
esac
KILL_AT="$(captua_env ACROSS_KILL_AT)"
case "$KILL_AT" in
    ""|term:stopping|term:restoring|term:exchanging|term:reinstalling|term:starting|term:done) ;;
    *) echo "✗ DTK_ACROSS_KILL_AT='$KILL_AT' is not a point this script knows (test only)."; exit 2 ;;
esac
HEALTH_TIMEOUT="$(captua_env UPDATE_HEALTH_TIMEOUT 300)"
HEALTH_POLL="$(captua_env UPDATE_HEALTH_POLL 5)"

# The paths update.sh and rollback-update.sh use; keep them in sync.
BACKUP_DIR="/var/lib/dtk/backups"
STATE_DIR="/var/lib/dtk"
SHA_FILE="$BACKUP_DIR/pre-update-SHA"
UNRESOLVED_FILE="$BACKUP_DIR/unresolved-deployment"
LAST_DEPLOYED_FRONTEND_FILE="$BACKUP_DIR/last-deployed-frontend"
LAST_DEPLOYED_SHA_FILE="$BACKUP_DIR/last-deployed-SHA"
UNRESOLVED_FLAG_DIR="/etc/dtk"
UNRESOLVED_FLAG="$UNRESOLVED_FLAG_DIR/unresolved-deployment"
UNRESOLVED_DROPIN="/etc/systemd/system/dtk.service.d/unresolved.conf"
CROSS_RECORD="$UNRESOLVED_FLAG_DIR/crossing"
ACR_RECORD="$UNRESOLVED_FLAG_DIR/rollback-across-merge"
DTK_LOCK_FILE="/run/dtk-update.lock"

# ---- verbatim from scripts/update.sh:141-158 (this release) ----
take_update_lock() {
    local holder
    if ! command -v flock >/dev/null 2>&1; then
        echo "⚠ flock is not installed: another update or rollback is not ruled out."
        return 0
    fi
    if ! exec 9<>"$DTK_LOCK_FILE"; then
        echo "✗ Could not open $DTK_LOCK_FILE."
        exit 1
    fi
    if ! flock -n 9; then
        holder="$(head -n 1 "$DTK_LOCK_FILE" 2>/dev/null | tr -dc '0-9')"
        echo "✗ Another update or rollback is running (pid ${holder:-unknown}). This one"
        echo "  will not run alongside it; wait for it to finish, then run this again."
        exit 1
    fi
    printf '%s\n' "$$" > "$DTK_LOCK_FILE" 2>/dev/null || true
}
# ---- end of the verbatim copy ----
take_update_lock
# And the lock of the scripts that carry the captua names, on descriptor 8,
# unless it is the file descriptor 9 holds.
CAPTUA_LOCK_FILE="/run/captua-update.lock"
if command -v flock >/dev/null 2>&1 \
        && ! python3 -c 'import os, sys
try:
    a, b = os.fstat(9), os.stat(sys.argv[1])
    sys.exit(0 if (a.st_dev, a.st_ino) == (b.st_dev, b.st_ino) else 1)
except OSError:
    sys.exit(1)' "$CAPTUA_LOCK_FILE" 2>/dev/null; then
    if ! exec 8<>"$CAPTUA_LOCK_FILE"; then
        echo "✗ Could not open $CAPTUA_LOCK_FILE."
        exit 1
    fi
    if ! flock -n 8; then
        echo "✗ Another update or rollback is running (pid $(head -n 1 "$CAPTUA_LOCK_FILE" 2>/dev/null | tr -dc '0-9')). This one"
        echo "  will not run alongside it; wait for it to finish, then run this again."
        exit 1
    fi
fi
# A unit that took 0.3.3's move to the captua names goes back through
# rollback-update.sh, which also reverses the move; this script knows only
# the old names.
if [ -e /var/lib/captua-rename ] || [ -L /var/lib/captua-rename ]; then
    echo "✗ This unit carries the captua names (/var/lib/captua-rename): roll 0.3.3 back first,"
    echo "  with rollback-update.sh, which also moves the unit back to the dtk names."
    echo "  Nothing has been changed."
    exit 1
fi

# Who runs what, as update.sh resolves it, for the checkout at
# PROJECT_ROOT (set_project_root).
run_as_user() {
    sudo -u "$DTK_USER" env HOME="$DTK_USER_HOME" PATH="$DTK_USER_HOME/.pixi/bin:$PATH" "$@"
}
run_as_repo_owner() {
    sudo -u "$REPO_USER" env HOME="$REPO_USER_HOME" "$@"
}
set_project_root() {
    PROJECT_ROOT="$1"
    if [ -n "${SUDO_USER:-}" ]; then
        DTK_USER="$SUDO_USER"
    else
        DTK_USER="$(stat -c %U "$PROJECT_ROOT" 2>/dev/null || whoami)"
    fi
    DTK_USER_HOME=$(eval echo "~$DTK_USER")
    REPO_USER="$(stat -c %U "$PROJECT_ROOT" 2>/dev/null || true)"
    [ -n "$REPO_USER" ] || REPO_USER="$DTK_USER"
    REPO_USER_HOME=$(eval echo "~$REPO_USER")
    COMPOSE="docker compose -f $PROJECT_ROOT/docker-compose.yml -f $PROJECT_ROOT/docker-compose.pi.yml"
}
set_project_root "$SELF_ROOT"

# Durable state (state_write, state_remove, state_sync, state_publish), as
# update.sh writes it.
# ---- verbatim from scripts/update.sh:339-426 (this release) ----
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
# ---- end of the verbatim copy ----

# ---- verbatim from scripts/update.sh:520-540 (this release) ----
# Is the unit serving? The service active AND the backend answering /health.
# is-active alone is not enough: a backend that refuses to start (a schema
# not at head, assert_schema_at_head in backend app/main.py) exits and is
# started again under Restart=on-failure, and the unit reads as active for
# part of every attempt. ExecStartPost (check-stack-health.sh) keeps the unit
# "activating" until the containers are up, so is-active covers the db and
# frontend; /health covers the backend, which answers only once its startup
# checks have passed.
backend_healthy() {
    systemctl is-active --quiet dtk 2>/dev/null || return 1
    curl -fsS --max-time 5 http://127.0.0.1:8000/health 2>/dev/null | grep -q '"status": *"ok"'
}

# Immutable image id of the running frontend container; empty on any error.
frontend_image_id() {
    local cid
    cid="$($COMPOSE ps -q frontend 2>/dev/null | head -n 1)" || return 1
    [ -n "$cid" ] || return 1
    docker container inspect --format '{{.Image}}' "$cid" 2>/dev/null
}

# ---- end of the verbatim copy ----

# ---- verbatim from scripts/update.sh:1390-1429 (this release) ----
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
# ---- end of the verbatim copy ----

# ---- verbatim from scripts/update.sh:1654-1693 (this release) ----
# Is the new backend fully stopped? The unit inactive or failed with no main
# process, and no uvicorn left for it (stop.sh, the unit's ExecStop, finds the
# backend by "uvicorn app.main:app" and SIGTERMs it, then SIGKILLs it after
# 2s). The bracket keeps pgrep from matching a command line that merely
# contains the pattern.
backend_fully_stopped() {
    local state pid
    state="$(systemctl show dtk -p ActiveState --value 2>/dev/null)"
    case "$state" in inactive|failed) ;; *) return 1 ;; esac
    pid="$(systemctl show dtk -p MainPID --value 2>/dev/null)"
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

# The drop-in that keeps dtk from starting while the flag exists. Written
# idempotently, root's, with a daemon-reload only when it changed.
ensure_unresolved_dropin() {
    local want
    want="$(printf '%s\n' \
        "# Written by scripts/update.sh. While $UNRESOLVED_FLAG exists an update" \
        "# was left unresolved (see $UNRESOLVED_FILE) and dtk must not start." \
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
# ---- end of the verbatim copy ----

# Identities, the record directory's checks and the exchange: the bridge
# release's own code, with which it wrote the crossing record's identities
# and made the first exchange.
# ---- verbatim from 0f4b969:scripts/update.sh:841-963 ----
# crossing_physical <dir>: <dir>'s path with every symlink resolved.
crossing_physical() {
    ( cd "$1" 2>/dev/null && pwd -P ) || true
}

# crossing_id <path>: "<filesystem UUID>:<st_ino>:<generation>" when <path>
# is a real
# directory (lstat: a symlink is not one) on a filesystem with a UUID; empty
# otherwise, with a non-zero status (and nothing printed) for one mounted on its own (findmnt's mount point is
# not its parent's), or one whose inode generation cannot be read. The
# generation (FS_IOC_GETVERSION, which ext4 keeps per inode and changes when
# an inode number is used again) tells a directory from another that was
# later given the same inode number. (Test only: CROSS_GEN_READER=fake, set
# by the suite, reads generations from FAKE_GENERATIONS, and fails for the
# path FAKE_GEN_FAIL names.) Not st_dev: a device's number can change across a
# reboot (a USB disk found as sdb instead of sda); its filesystem's UUID and
# an inode's number do not.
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

# crossing_sync: flush the filesystems to disk (`sync -f` is GNU-only), so
# that nothing the record goes on to say has happened is lost to a power
# cut. Its status is checked at every call.
crossing_sync() {
    python3 -c 'import os; os.sync()' || { echo "✗ Could not flush the filesystems to disk."; return 1; }
}

# The record's directory and file, checked with lstat: a real directory
# owned by the user this script runs as, mode 0700; a regular file of that
# owner, mode 0600. crossing_record_dir_ok makes the directory, 0700, when
# it is missing.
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
# ---- end of the verbatim copy ----

# ---- verbatim from 0f4b969:scripts/update.sh:1554-1590 ----
# crossing_exchange <a> <b>: exchange two directories in one rename(2), so
# that at every instant each path names a complete directory: Linux
# renameat2(RENAME_EXCHANGE) through libc (or the raw system call where libc
# has no wrapper); renamex_np(RENAME_SWAP) on macOS, for the test suite. Its
# exit status is not evidence either way: crossing_after_exchange reads the
# directories. (Test only: KILL_AT=cross-exchange-helper kills it with
# SIGKILL just after a successful exchange.)
crossing_exchange() {
    KILL_AT="$KILL_AT" python3 -c '
import ctypes, os, signal, sys
a, b = os.fsencode(sys.argv[1]), os.fsencode(sys.argv[2])
libc = ctypes.CDLL(None, use_errno=True)
if sys.platform.startswith("linux"):
    AT_FDCWD, RENAME_EXCHANGE = -100, 2
    if hasattr(libc, "renameat2"):
        f = libc.renameat2
        f.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
        r = f(AT_FDCWD, a, AT_FDCWD, b, RENAME_EXCHANGE)
    else:
        nr = {"aarch64": 276, "x86_64": 316, "armv7l": 382, "armv6l": 382}.get(os.uname().machine)
        if nr is None:
            sys.exit("renameat2: no system call number for " + os.uname().machine)
        f = libc.syscall
        f.argtypes = [ctypes.c_long, ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
        r = f(nr, AT_FDCWD, a, AT_FDCWD, b, RENAME_EXCHANGE)
elif sys.platform == "darwin":
    f = libc.renamex_np
    f.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
    r = f(a, b, 2)
else:
    sys.exit("no atomic exchange of directories on " + sys.platform)
if r != 0:
    sys.exit("exchange failed: " + os.strerror(ctypes.get_errno()))
if os.environ.get("KILL_AT") == "cross-exchange-helper":
    os.kill(os.getpid(), signal.SIGKILL)
' "$1" "$2"
}
# ---- end of the verbatim copy ----

# The bridge's clean-checkout checks. They read PROJECT_ROOT; the old
# checkout's are run with it set to that checkout, in a subshell
# (old_checkout_clean).
# ---- verbatim from 0f4b969:scripts/update.sh:661-732 ----
# gitlinks_match_head <repo-dir> [checked-out]: 0 when every submodule's
# entry in the index equals the gitlink in HEAD's tree and, with
# "checked-out", the commit checked out in the submodule equals it too
# (recursively); 1 when one differs; 2 when something could not be read.
# `git submodule status` is no substitute: it compares the submodule with the
# index, so a gitlink staged to another commit, with the submodule on that
# commit, reads as on its pin. `diff --cached --ignore-submodules=all` does
# not see a staged gitlink at all.
gitlinks_match_head() {
    local dir="$1" mode="${2:-}" tree line sha path idx cur rc
    tree="$(run_as_repo_owner git -C "$dir" ls-tree -r HEAD 2>/dev/null)" || return 2
    while IFS= read -r line; do
        [ "${line%% *}" = 160000 ] || continue
        sha="$(printf '%s' "${line%%$'\t'*}" | awk '{print $3}')"
        path="${line#*$'\t'}"
        idx="$(run_as_repo_owner git -C "$dir" ls-files -s -- "$path" 2>/dev/null | awk '{print $2}')" || return 2
        [ "$idx" = "$sha" ] || return 1
        if [ "$mode" = checked-out ]; then
            [ -e "$dir/$path/.git" ] || return 1
            cur="$(run_as_repo_owner git -C "$dir/$path" rev-parse HEAD 2>/dev/null)" || return 2
            [ "$cur" = "$sha" ] || return 1
            rc=0
            gitlinks_match_head "$dir/$path" checked-out || rc=$?
            [ "$rc" -eq 0 ] || return "$rc"
        fi
    done <<< "$tree"
    return 0
}

# flagged_index_entries: print "<tag> <path>" for every index entry marked
# assume-unchanged (a lowercase tag in `git ls-files -v`) or skip-worktree
# (S), in the superproject and in every submodule, recursively; submodule
# paths are given from the superproject. Exit 2 when a listing failed. git
# does not report changes to such an entry, so tracked_files_modified cannot
# see them; rollback-update.sh refuses the same flags in its own preflight.
flagged_index_entries() {
    local super subs
    super="$(run_as_repo_owner git -C "$PROJECT_ROOT" ls-files -v 2>/dev/null)" || return 2
    # git's output is held first, so a failed listing fails the foreach
    # rather than the sed that prefixes the paths; nothing is written.
    subs="$(run_as_repo_owner git -C "$PROJECT_ROOT" submodule foreach --quiet --recursive \
        'out="$(git ls-files -v)" || exit 1; printf "%s\n" "$out" | sed "s|^\(.\) |\1 $displaypath/|"' 2>/dev/null)" || return 2
    printf '%s\n%s\n' "$super" "$subs" | grep '^[a-zS] '
    return 0
}

# Tracked files modified anywhere in the checkout? 0 clean, 1 modified,
# anything else a read that failed (treated as modified). Superproject files
# with submodules ignored, then each submodule's own files: a submodule that is
# merely on a different commit is what an interrupted update leaves, and the
# restore moves it; a modified file inside it is someone's work, and the
# restore will not discard it. The same refusal rollback-update.sh makes.
tracked_files_modified() {
    local rc=0 subs sub
    # Working tree against HEAD, then the index against HEAD: `diff HEAD`
    # alone misses a change that is staged and then undone in the file.
    run_as_repo_owner git -C "$PROJECT_ROOT" diff HEAD --quiet --ignore-submodules=all 2>/dev/null || rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    run_as_repo_owner git -C "$PROJECT_ROOT" diff --cached HEAD --quiet --ignore-submodules=all 2>/dev/null || rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    # A gitlink staged to a commit other than HEAD's is a staged change as
    # well, which the line above does not see.
    gitlinks_match_head "$PROJECT_ROOT" || return $?
    subs="$(run_as_repo_owner git -C "$PROJECT_ROOT" submodule foreach --quiet --recursive 'printf "%s\n" "$displaypath"' 2>/dev/null)" || return 2
    for sub in $subs; do
        run_as_repo_owner git -C "$PROJECT_ROOT/$sub" diff HEAD --quiet 2>/dev/null || rc=$?
        [ "$rc" -eq 0 ] || return "$rc"
        run_as_repo_owner git -C "$PROJECT_ROOT/$sub" diff --cached HEAD --quiet 2>/dev/null || rc=$?
        [ "$rc" -eq 0 ] || return "$rc"
    done
    return 0
}
# ---- end of the verbatim copy ----

# old_checkout_clean <dir>: the old checkout at <dir> is the code that will
# run: every submodule initialised and on the commit the superproject pins
# (no gitlink staged to another), no entry marked assume-unchanged or
# skip-worktree, no tracked file modified or staged. Non-zero, the reason in
# CLEAN_ERR, otherwise; a check that cannot be read counts as failed.
CLEAN_ERR=""
old_checkout_clean() {
    local dir="$1" rc=0 flagged
    ( PROJECT_ROOT="$dir"; gitlinks_match_head "$dir" checked-out ) || rc=$?
    if [ "$rc" -eq 1 ]; then
        CLEAN_ERR="a submodule of $dir is not initialised or not on the commit its superproject pins, or a gitlink is staged to another (git -C $dir submodule status)"
        return 1
    elif [ "$rc" -ne 0 ]; then
        CLEAN_ERR="the submodules of $dir and their pins could not be read"
        return 1
    fi
    if ! flagged="$( PROJECT_ROOT="$dir"; flagged_index_entries )"; then
        CLEAN_ERR="the index of $dir could not be read"
        return 1
    fi
    if [ -n "$flagged" ]; then
        CLEAN_ERR="$dir has index entries marked assume-unchanged or skip-worktree: $(printf '%s' "$flagged" | tr '\n' ' ')"
        return 1
    fi
    ( PROJECT_ROOT="$dir"; tracked_files_modified ) || rc=$?
    if [ "$rc" -ne 0 ]; then
        CLEAN_ERR="$dir has modified or staged tracked files, or they could not be read (git -C $dir status)"
        return 1
    fi
}
# old_dir: where the old checkout is now, by the record's identities.
old_dir() {
    if crossing_id_is "$A_ROOT" "$A_PREID"; then echo "$A_ROOT"; else echo "$A_PRE"; fi
}
refuse_unless_clean() {
    local d
    d="$(old_dir)"
    old_checkout_clean "$d" \
        || refuse "✗ The checkout before the merge, at $d, is not the code that would run:" \
            "  $CLEAN_ERR."
}

# The database settings are the old checkout's backend's own: its settings
# module (app.core.config, the Settings class the service builds) run with
# its own pixi environment, in its backend directory, with the environment
# the service has (dtk.service sets PATH, and HOME is the user's), reading
# <env file> where the service reads ../.env, and the other files it reads
# as they are. SETTINGS_PY prints the four values as JSON, with the
# projects root and the data directory (for the stem guard); settings_json
# <checkout> <env file> prints that JSON, or fails, the reason printed, when
# the environment cannot run it; db_resolve <checkout> <env file> prints
# "<name> <user> <host> <port>" from it, or fails when a value is empty or
# holds whitespace (the record cannot hold either).
# PROBE_FIELDS: the settings the probe returns, as "<output key>:<Settings
# field>" pairs. SETTINGS_PY prints exactly these keys, and db_literal_check
# checks exactly these fields, so the two cannot name different settings.
PROBE_FIELDS="name:DATABASE_NAME user:DATABASE_USER host:DATABASE_HOST port:DATABASE_PORT projects_root:PROJECTS_ROOT data_dir:DATA_DIR"
SETTINGS_PY='
import json, sys
sys.path.insert(0, ".")
from app.core.config import ENV_FILES, Settings
s = Settings(_env_file=(sys.argv[1],) + tuple(ENV_FILES[1:]))
pairs = [p.split(":", 1) for p in sys.argv[2].split()]
print(json.dumps({key: getattr(s, field) for key, field in pairs}))
'
settings_json() {
    local c="$1" env="$2" py out
    py="$c/backend/.pixi/envs/default/bin/python"
    if [ ! -x "$py" ]; then
        echo "the old checkout's environment has no python ($py)"
        return 1
    fi
    # The paths go to sh as arguments, never to env: env would take a path
    # holding "=" for a variable.
    # The old checkout's Python writes no bytecode here: -B and PYTHONDONTWRITEBYTECODE=1.
    if ! out="$( run_as_user env -i HOME="$DTK_USER_HOME" PYTHONDONTWRITEBYTECODE=1 \
            PATH="$DTK_USER_HOME/.pixi/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
            /bin/sh -c 'cd "$1" && exec "$2" -B -c "$3" "$4" "$5"' sh "$c/backend" "$py" "$SETTINGS_PY" "$env" "$PROBE_FIELDS" 2>&1 )"; then
        echo "the old checkout's settings module could not be run: $(printf '%s' "$out" | tail -n 1)"
        return 1
    fi
    printf '%s\n' "$out" | tail -n 1
}
db_resolve() {
    local out
    out="$(settings_json "$1" "$2")" || { echo "$out"; return 1; }
    printf '%s' "$out" | python3 -c '
import json, re, sys
try:
    v = json.loads(sys.stdin.read())
    vals = [str(v[k]) for k in ("name", "user", "host", "port")]
except Exception as e:
    sys.exit("the old checkout'"'"'s settings printed no four values: %s" % e)
for x in vals:
    if x == "" or re.search(r"\s", x):
        sys.exit("a database setting is empty or holds whitespace: %r" % x)
print(" ".join(vals))'
}
# Literal values only. The probe runs under env -i, and the service has
# variables of its own (USER, set by systemd, for one), so a value that
# python-dotenv would interpolate (${...}) can resolve otherwise in the
# service than in the probe. db_literal_check <checkout> <env file> fails,
# the name and the file printed, when any file the backend reads (the .env
# the service will read, then ENV_FILES[1:]) binds one of the probe's
# settings, under any name the settings reader takes for it, to a value
# holding a "$", a newline or a carriage return. The bindings are read whole,
# by the old checkout's own python-dotenv in its pixi environment (the
# environment the probe runs in), with dotenv_values(path, interpolate=False):
# a quoted value over several lines is one value, as the backend reads it.
# A name matches without regard to case, as the settings reader matches it.
# The names come from the old checkout's app/core/config.py, read as written
# with ast (not imported: importing builds Settings, which such a value can
# break before the check could name it), for each field PROBE_FIELDS lists,
# by the naming rule of that module: a field declared with
# validation_alias=_names("X") is read as NEW_PREFIX+X and OLD_PREFIX+X (the
# module's own constants, CAPTUA_ and DTK_), one with
# validation_alias=AliasChoices("A", "B") as A and B, one with no alias
# under its own name; a field it cannot find, or an alias in any other form,
# fails the check, and so does an environment that cannot run python-dotenv.
LITERAL_NAMES_PY='
import ast, re, sys
cfg, env, fields = sys.argv[1], sys.argv[2], [p.split(":", 1)[1] for p in sys.argv[3].split()]
def fail(msg):
    sys.exit("the names the old checkout%ss backend reads cannot be read from %s: %s" % (chr(39), cfg, msg))
try:
    tree = ast.parse(open(cfg, encoding="utf-8").read())
except (OSError, SyntaxError) as e:
    fail(e)
consts, env_files, klass = {}, None, None
for node in tree.body:
    if isinstance(node, ast.Assign) and len(node.targets) == 1 and isinstance(node.targets[0], ast.Name):
        name = node.targets[0].id
        if name in ("NEW_PREFIX", "OLD_PREFIX", "ENV_FILES"):
            try:
                consts[name] = ast.literal_eval(node.value)
            except ValueError:
                fail("%s is not a literal" % name)
    elif isinstance(node, ast.ClassDef) and node.name == "Settings":
        klass = node
env_files = consts.get("ENV_FILES")
if not isinstance(env_files, (tuple, list)) or not all(isinstance(x, str) for x in env_files):
    fail("no ENV_FILES of literal paths")
if klass is None:
    fail("no class Settings")
decl = {}
for node in klass.body:
    if isinstance(node, ast.AnnAssign) and isinstance(node.target, ast.Name):
        decl[node.target.id] = node.value
    elif isinstance(node, ast.Assign) and len(node.targets) == 1 and isinstance(node.targets[0], ast.Name):
        decl[node.targets[0].id] = node.value
names = []
for field in fields:
    if field not in decl:
        fail("no field %s in Settings" % field)
    value, alias = decl[field], None
    if isinstance(value, ast.Call):
        for kw in value.keywords:
            if kw.arg in ("validation_alias", "alias"):
                alias = kw.value
    if alias is None:
        names.append(field)
    elif isinstance(alias, ast.Call) and isinstance(alias.func, ast.Name) and alias.func.id == "_names" \
            and len(alias.args) == 1 and isinstance(alias.args[0], ast.Constant) and isinstance(alias.args[0].value, str):
        if not isinstance(consts.get("NEW_PREFIX"), str) or not isinstance(consts.get("OLD_PREFIX"), str):
            fail("_names without literal NEW_PREFIX and OLD_PREFIX")
        names += [consts["NEW_PREFIX"] + alias.args[0].value, consts["OLD_PREFIX"] + alias.args[0].value]
    elif isinstance(alias, ast.Call) and isinstance(alias.func, ast.Name) and alias.func.id == "AliasChoices" \
            and alias.args and all(isinstance(a, ast.Constant) and isinstance(a.value, str) for a in alias.args):
        names += [a.value for a in alias.args]
    elif isinstance(alias, ast.Constant) and isinstance(alias.value, str):
        names.append(alias.value)
    else:
        fail("the alias of %s is in a form this check does not read" % field)
import json
print(json.dumps({"names": names, "files": [env] + list(env_files[1:])}))
'
LITERAL_VALUES_PY='
import json, sys
from dotenv import dotenv_values
spec = json.loads(sys.argv[1])
names = {n.lower() for n in spec["names"]}
for f in spec["files"]:
    try:
        open(f, "rb").close()
    except OSError:
        continue
    for key, value in dotenv_values(f, interpolate=False).items():
        if key.lower() in names and value is not None and ("$" in value or "\n" in value or "\r" in value):
            sys.exit("%s in %s is bound to %r, which holds a $, a newline or a carriage return: the settings the old version runs with must be literal values on one line" % (key, f, value))
'
db_literal_check() {
    local c="$1" env="$2" spec py out
    spec="$(python3 -c "$LITERAL_NAMES_PY" "$c/backend/app/core/config.py" "$env" "$PROBE_FIELDS" 2>&1)" \
        || { echo "$spec"; return 1; }
    py="$c/backend/.pixi/envs/default/bin/python"
    if [ ! -x "$py" ]; then
        echo "the old checkout's environment has no python ($py) to read its env files with"
        return 1
    fi
    # The paths go to sh as arguments, never to env (see settings_json).
    # The old checkout's Python writes no bytecode here: -B and PYTHONDONTWRITEBYTECODE=1.
    if ! out="$( run_as_user env -i HOME="$DTK_USER_HOME" PYTHONDONTWRITEBYTECODE=1 \
            PATH="$DTK_USER_HOME/.pixi/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
            /bin/sh -c 'cd "$1" && exec "$2" -B -c "$3" "$4"' sh "$c/backend" "$py" "$LITERAL_VALUES_PY" "$spec" 2>&1 )"; then
        echo "$(printf '%s' "$out" | tail -n 1)"
        return 1
    fi
}

# stem_settings <checkout> <env file>: PROJECTS_ROOT and CAPTUA_DATA_DIR, for
# the stem guard, as that checkout's backend resolves them; non-zero when
# they cannot be read.
stem_settings() {
    local out
    out="$(settings_json "$1" "$2")" || return 1
    PROJECTS_ROOT="$(printf '%s' "$out" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("projects_root") or "")')" || return 1
    CAPTUA_DATA_DIR="$(printf '%s' "$out" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("data_dir") or "/var/lib/dtk")')" || return 1
    unset DTK_DATA_DIR
}
use_recorded_db() {
    DATABASE_NAME="$A_DBNAME"; DATABASE_USER="$A_DBUSER"
}
# db_published_port <checkout> <env file>: the host port that checkout's
# Compose configuration, with that .env, publishes for the db container's
# 5432 on the loopback address; empty when it cannot be read.
db_published_port() {
    docker compose -f "$1/docker-compose.yml" -f "$1/docker-compose.pi.yml" --env-file "$2" \
            config --format json 2>/dev/null | python3 -c '
import json, sys
try:
    ports = json.load(sys.stdin)["services"]["db"].get("ports") or []
except Exception:
    sys.exit(0)
for p in ports:
    if isinstance(p, dict) and str(p.get("target")) == "5432" and p.get("host_ip", "") in ("127.0.0.1", "", "0.0.0.0") \
            and str(p.get("published", "")).isdigit():
        print(p["published"])
        break' 2>/dev/null || true
}
# db_env_check <what>: the old checkout's backend, with the .env now at the
# root, resolves the recorded database, and the old checkout's Compose
# configuration publishes the recorded port; non-zero, with a message,
# otherwise.
db_env_check() {
    local now old pub lit
    old="$(old_dir)"
    if ! lit="$(db_literal_check "$old" "$A_ROOT/.env" 2>&1)"; then
        echo "✗ $lit. Not $1."
        return 1
    fi
    now="$(db_resolve "$old" "$A_ROOT/.env" 2>&1)" || true
    if [ "$now" != "$A_DBNAME $A_DBUSER $A_DBHOST $A_DBPORT" ]; then
        echo "✗ The old checkout's backend, with the .env at $A_ROOT, resolves the database,"
        echo "  user, host and port '$now'; the rollback restores and checks"
        echo "  '$A_DBNAME $A_DBUSER $A_DBHOST $A_DBPORT'. Not $1 on another database."
        return 1
    fi
    pub="$(db_published_port "$old" "$A_ROOT/.env")"
    if [ "$pub" != "$A_DBPORT" ]; then
        echo "✗ The old checkout's Compose configuration publishes the db container on"
        echo "  ${pub:-a port that cannot be read}, not on $A_DBPORT, the port the backend uses. Not $1."
        return 1
    fi
}


# The crossing record's parser, as the crossed install reads the record.
# ---- verbatim from scripts/update.sh:757-814 (this release) ----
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
# ---- end of the verbatim copy ----

# ---------------------------------------------------------------------------
# This script's record. A body is valid when its first line is exactly
# "captua-rollback-across-merge 1" and every other line is "<field>
# <value>", each of FIELDS exactly once and in that order, with at most one
# final newline:
#   step      stopping restoring exchanging reinstalling starting done
#   rule      crossing (the only rule this release has)
#   crossing  the crossing record's step at the first run
#   root      the checkout root's physical path; pre and post are
#             <root>.pre-merge and <root>.post-merge
#   rootid    the merged checkout's identity (UUID:inode:generation)
#   preid     the old checkout's identity
#   old       the old checkout's HEAD; merged, the merged checkout's
#   dump      the dump restored (absolute, bound to crossed-merge), or none
#   digest    the sha256 of the dump's SQL (dump_digest), or none with none
#   image     the old frontend image's id (sha256:<64 hex>)
#   flag      crossing (the crossing set the start flag) or rollback
#   dbname, dbuser, dbhost, dbport
#             the database the old version runs with, as the old checkout's
#             backend resolves it (db_resolve) with the merged checkout's
#             .env,
#             the one carry_env puts in place, read once, at the first run;
#             every restore, digest and resume uses them, and the .env at
#             the root is checked against them at every entry to restoring
#             and starting
#   envkeep   where carry_env keeps the old checkout's .env
#             (backups/env-before-rollback-<stamp>)
#   check <body>   0 when <body> is valid
#   fields <path>  <path>'s body, read and found valid, printed as it is
# ---------------------------------------------------------------------------
ACR_PY='
import re, sys
FIELDS = ["step", "rule", "crossing", "root", "rootid", "pre", "post", "preid",
          "old", "merged", "dump", "digest", "image", "flag",
          "dbname", "dbuser", "dbhost", "dbport", "envkeep"]
STEPS = {"stopping", "restoring", "exchanging", "reinstalling", "starting", "done"}
ID = re.compile(r"[^:\s]+:[0-9]+:[0-9]+\Z")
SHA = re.compile(r"[0-9a-f]{40,64}\Z")
def parse(text):
    if text.endswith("\n"):
        text = text[:-1]
    lines = text.split("\n")
    if lines[0] != "captua-rollback-across-merge 1":
        raise ValueError("its first line is not captua-rollback-across-merge 1")
    if len(lines) != len(FIELDS) + 1:
        raise ValueError("it has %d fields, not %d" % (len(lines) - 1, len(FIELDS)))
    v = {}
    for key, line in zip(FIELDS, lines[1:]):
        k, sep, value = line.partition(" ")
        if k != key or not sep or not value or "\r" in value or " " in value:
            raise ValueError("the line %r is not the field %s with a value" % (line, key))
        v[key] = value
    if v["step"] not in STEPS:
        raise ValueError("the step %r is not one this script knows" % v["step"])
    if v["rule"] != "crossing":
        raise ValueError("its rule is not crossing")
    if v["crossing"] not in ("crossed", "installing", "migrating", "starting"):
        raise ValueError("its crossing step is not one this script runs on")
    if not v["root"].startswith("/") or v["pre"] != v["root"] + ".pre-merge" or v["post"] != v["root"] + ".post-merge":
        raise ValueError("its pre or post path is not the root'"'"'s")
    if not ID.match(v["rootid"]) or not ID.match(v["preid"]):
        raise ValueError("an identity is not a UUID:inode:generation")
    if not SHA.match(v["old"]) or not SHA.match(v["merged"]):
        raise ValueError("a commit is not a full id")
    if (v["dump"] == "none") != (v["digest"] == "none"):
        raise ValueError("its dump and digest do not go together")
    if v["dump"] != "none" and (not v["dump"].startswith("/") or not re.fullmatch(r"[0-9a-f]{64}", v["digest"])):
        raise ValueError("its dump is not an absolute path with a sha256 digest")
    if not re.fullmatch(r"sha256:[0-9a-f]{64}", v["image"]):
        raise ValueError("its image is not a full image id")
    if v["flag"] not in ("crossing", "rollback"):
        raise ValueError("its flag is not crossing or rollback")
    if v["dbhost"] not in ("localhost", "127.0.0.1"):
        raise ValueError("its database host is not local")
    if not re.fullmatch(r"[0-9]{1,5}", v["dbport"]):
        raise ValueError("its database port is not a number")
    if not v["envkeep"].startswith("/") or not re.fullmatch(r"env-before-rollback-[0-9]{8}-[0-9]{6}", v["envkeep"].rsplit("/", 1)[-1]):
        raise ValueError("its .env backup is not an absolute env-before-rollback-<stamp> path")
    return v
try:
    if sys.argv[1] == "check":
        parse(sys.argv[2])
    elif sys.argv[1] == "fields":
        with open(sys.argv[2], encoding="utf-8") as f:
            body = f.read()
        parse(body)
        sys.stdout.write(body)
    else:
        sys.exit("unknown operation")
except (OSError, ValueError, UnicodeError) as e:
    sys.exit(str(e))
'
A_STEP=""; A_RULE=""; A_CROSSING=""; A_ROOT=""; A_ROOTID=""; A_PRE=""; A_POST=""
A_PREID=""; A_OLD=""; A_MERGED=""; A_DUMP=""; A_DIGEST=""; A_IMAGE=""; A_FLAG=""
A_DBNAME=""; A_DBUSER=""; A_DBHOST=""; A_DBPORT=""; A_ENVKEEP=""
RECORD_WRITTEN=0
RUN_OK=0

# acr_record_ok: ACR_RECORD and its directory pass the crossing record's
# checks (CROSS_PY_CHECK, from the bridge).
acr_record_ok() {
    python3 -c "$CROSS_PY_CHECK"'
dir_ok(os.path.dirname(sys.argv[1]), False)
file_ok(sys.argv[1])' "$ACR_RECORD"
}

# acr_read: the record from disk, checked and parsed, into the A_* values.
# Non-zero, with the reason in ACR_ERR, when it cannot be read so.
ACR_ERR=""
acr_read() {
    local body k v
    if ! ACR_ERR="$(acr_record_ok 2>&1)"; then
        return 1
    fi
    if ! body="$(python3 -c "$ACR_PY" fields "$ACR_RECORD" 2>&1)"; then
        ACR_ERR="$body"; return 1
    fi
    while IFS=' ' read -r k v; do
        case "$k" in
            step) A_STEP="$v" ;; rule) A_RULE="$v" ;; crossing) A_CROSSING="$v" ;;
            root) A_ROOT="$v" ;; rootid) A_ROOTID="$v" ;; pre) A_PRE="$v" ;; post) A_POST="$v" ;;
            preid) A_PREID="$v" ;; old) A_OLD="$v" ;; merged) A_MERGED="$v" ;; dump) A_DUMP="$v" ;;
            digest) A_DIGEST="$v" ;; image) A_IMAGE="$v" ;; flag) A_FLAG="$v" ;;
            dbname) A_DBNAME="$v" ;; dbuser) A_DBUSER="$v" ;; dbhost) A_DBHOST="$v" ;; dbport) A_DBPORT="$v" ;;
            envkeep) A_ENVKEEP="$v" ;;
        esac
    done <<< "$body"
}

# acr_disk_step: the step the record on disk names, absent when there is
# no record, unreadable when it cannot be read.
acr_disk_step() {
    local out
    if crossing_absent "$ACR_RECORD"; then echo absent; return 0; fi
    if out="$(python3 -c "$CROSS_PY_CHECK"'
dir_ok(os.path.dirname(sys.argv[1]), False)
file_ok(sys.argv[1])' "$ACR_RECORD" 2>/dev/null && python3 -c "$ACR_PY" fields "$ACR_RECORD" 2>/dev/null)"; then
        printf '%s\n' "$out" | sed -n 's/^step //p'
    else
        echo unreadable
    fi
}

# set_phase <step>: the record at <step>, durably, built from the A_*
# values and checked before it is written (and its directory made, 0700,
# when it is missing). Non-zero with nothing written when any of that
# fails, so the step it guards does not begin.
set_phase() {
    local step="$1" body out log
    body="$(printf 'captua-rollback-across-merge 1\nstep %s\nrule %s\ncrossing %s\nroot %s\nrootid %s\npre %s\npost %s\npreid %s\nold %s\nmerged %s\ndump %s\ndigest %s\nimage %s\nflag %s\ndbname %s\ndbuser %s\ndbhost %s\ndbport %s\nenvkeep %s\n' \
        "$step" "$A_RULE" "$A_CROSSING" "$A_ROOT" "$A_ROOTID" "$A_PRE" "$A_POST" "$A_PREID" \
        "$A_OLD" "$A_MERGED" "$A_DUMP" "$A_DIGEST" "$A_IMAGE" "$A_FLAG" \
        "$A_DBNAME" "$A_DBUSER" "$A_DBHOST" "$A_DBPORT" "$A_ENVKEEP")"$'\n'
    if ! out="$(python3 -c "$ACR_PY" check "$body" 2>&1)"; then
        echo "✗ The record built for phase $step is not valid ($out); nothing is written."
        return 1
    fi
    if ! out="$(python3 -c "$CROSS_PY_CHECK"'
dir_ok(os.path.dirname(sys.argv[1]), True)
if os.path.lexists(sys.argv[1]):
    file_ok(sys.argv[1])' "$ACR_RECORD" 2>&1)"; then
        echo "✗ The record cannot be written: $out"
        return 1
    fi
    if ! state_write 600 "$ACR_RECORD" "$body"; then
        echo "✗ Could not write $ACR_RECORD at phase $step."
        return 1
    fi
    RECORD_WRITTEN=1
    A_STEP="$step"
    log="$(captua_env TEST_DURABLE_LOG)"
    [ -z "$log" ] || printf 'phase %s\n' "$step" >> "$log"
    fail_point "$step"
    if [ "$KILL_AT" = "term:$step" ]; then
        kill -TERM $$
    fi
    return 0
}

fail_point() {
    if [ "$FAIL_AT" = "$1" ]; then
        echo "✗ Test only: failing at $1 (DTK_ACROSS_FAIL_AT)."
        exit 1
    fi
}

# refuse <line>...: print the lines and end the run, changing nothing.
refuse() {
    local line
    for line in "$@"; do echo "$line"; done
    echo "  Nothing has been changed."
    exit 1
}

# across_cmd: this script where it is now, with the options that carry a
# decision.
# The merged checkout is found by its identity: at the root until the
# exchange, at <root>.pre-merge until the rename, at <root>.post-merge after.
across_cmd() {
    local s="$SCRIPT_DIR/rollback-across-merge.sh" d
    if [ -n "$A_ROOTID" ]; then
        for d in "$A_POST" "$A_ROOT" "$A_PRE"; do
            if crossing_id_is "$d" "$A_ROOTID"; then
                s="$d/scripts/rollback-across-merge.sh"
                break
            fi
        done
    fi
    printf 'sudo %s%s' "$s" "$([ "$ACCEPT_LOST_STEMS" -eq 1 ] && echo ' --accept-lost-stems')"
}

# gitlinks_at <dir> <commit>: frontend and backend are gitlinks (160000)
# in <commit>'s tree, read from <dir>'s repository.
gitlinks_at() {
    local tree
    tree="$(run_as_repo_owner git --git-dir="$1/.git" ls-tree "$2" -- frontend backend 2>/dev/null)" || return 1
    [ "$(printf '%s\n' "$tree" | awk '$1 == "160000" && $2 == "commit" { print $4 }' | sort | tr '\n' ' ')" = "backend frontend " ]
}
# folders_at <dir> <commit>: frontend and backend are trees in <commit>.
folders_at() {
    local tree
    tree="$(run_as_repo_owner git --git-dir="$1/.git" ls-tree "$2" -- frontend backend 2>/dev/null)" || return 1
    [ "$(printf '%s\n' "$tree" | awk '$1 == "040000" && $2 == "tree" { print $4 }' | sort | tr '\n' ' ')" = "backend frontend " ]
}

# DIGEST_PY: two digests of a dump's SQL. Reads a file (gzip) or standard
# input (plain).
#   dump <path>   <path> is a regular file (not a symlink) in the backups
#                 directory, named pre-update-<stamp>[-stopped].for-crossed-merge.sql.gz,
#                 of at least 100 bytes, a whole gzip stream; its digest:
#                 the sha256 of its SQL with what differs between two dumps
#                 of the same database left out, comment lines (pg_dump's
#                 header) and the \restrict and \unrestrict lines, whose key
#                 newer pg_dump draws afresh on every run. It says the file
#                 is unchanged.
#   data <path>   <path> checked as for dump; its data digest: the sha256 of
#                 every COPY block (its "COPY ... FROM stdin;" line through
#                 "\.") and every "SELECT pg_catalog.setval(" line, in file
#                 order. It says what the database holds, and is the same for
#                 a dump and a plain pg_dump of the database it was loaded
#                 into: a reload writes some schema definitions back in
#                 another, equivalent form (a CHECK over ANY(ARRAY[...])), so
#                 the schema is not compared, and a plain pg_dump writes the
#                 tables in the dump's order (a data-only one may not).
#                 It accounts for every table, or refuses: the COPY headers
#                 it recognises must be as many as the lines that begin
#                 "CREATE TABLE ", every setval line must end with ");", and
#                 a large object (lo_create, lo_open, lowrite), a function or
#                 procedure, or a carriage return byte refuses, naming the
#                 rule. The check covers dumps of Captua's own schema, which
#                 its migrations create with fixed names and no functions or
#                 large objects; anything else is refused, not skipped.
#   stdin         the digest of standard input, as for dump
#   data-stdin    the data digest of standard input, as for data
DIGEST_PY='
import gzip, hashlib, os, re, stat, sys, zlib
SKIP = re.compile(rb"^(--|\\(un)?restrict\b)")
def digest(f):
    h = hashlib.sha256()
    for line in f:
        if not SKIP.match(line):
            h.update(line)
    return h.hexdigest()
class Refused(Exception):
    pass
UNCOVERED = re.compile(rb"lo_create\(|lo_open\(|lowrite\(")
ROUTINE = re.compile(rb"^CREATE (OR REPLACE )?(FUNCTION|PROCEDURE) ")
def data_digest(f):
    h = hashlib.sha256()
    in_copy = False
    tables = headers = 0
    for line in f:
        if b"\r" in line:
            raise Refused("it holds a carriage return byte, which the check does not cover")
        if UNCOVERED.search(line):
            raise Refused("it holds a large object (lo_create, lo_open or lowrite), which the check does not cover")
        if ROUTINE.match(line):
            raise Refused("it defines a function or procedure, which the check does not cover")
        if line.startswith(b"CREATE TABLE "):
            tables += 1
        if in_copy:
            h.update(line)
            if line == b"\\.\n":
                in_copy = False
        elif line.startswith(b"COPY ") and line.endswith(b" FROM stdin;\n"):
            h.update(line)
            in_copy = True
            headers += 1
        elif line.startswith(b"SELECT pg_catalog.setval("):
            if not line.endswith(b");\n"):
                raise Refused("a setval line does not end with \x29; on its line, which the check does not cover")
            h.update(line)
    if in_copy:
        raise ValueError("a COPY block is not closed")
    if headers != tables:
        raise Refused("%d lines begin CREATE TABLE and %d COPY headers are recognised: not every table is accounted for" % (tables, headers))
    return h.hexdigest()
try:
    if sys.argv[1] in ("dump", "data"):
        p, backups = sys.argv[2], sys.argv[3]
        st = os.lstat(p)
        if not stat.S_ISREG(st.st_mode):
            sys.exit("%s is not a regular file" % p)
        if os.path.dirname(p) != backups or not re.fullmatch(r"pre-update-[0-9]{8}-[0-9]{6}(-stopped)?\.for-crossed-merge\.sql\.gz", os.path.basename(p)):
            sys.exit("%s is not a backup bound to crossed-merge in %s" % (p, backups))
        if st.st_size < 100:
            sys.exit("%s holds %d bytes: an empty backup" % (p, st.st_size))
        with gzip.open(p, "rb") as f:
            print(digest(f) if sys.argv[1] == "dump" else data_digest(f))
    elif sys.argv[1] == "stdin":
        print(digest(sys.stdin.buffer))
    elif sys.argv[1] == "data-stdin":
        print(data_digest(sys.stdin.buffer))
    else:
        sys.exit("unknown operation")
except Refused as e:
    sys.exit("%s is refused: %s" % (sys.argv[2] if sys.argv[1] == "data" else "the database\x27s dump", e))
except (OSError, EOFError, zlib.error, gzip.BadGzipFile, ValueError) as e:
    sys.exit("%s cannot be read whole: %s" % (sys.argv[2] if sys.argv[1] in ("dump", "data") else "standard input", e))
'
# dump_digest <dump>: verified, its digest on stdout; the reason otherwise.
dump_digest() {
    python3 -c "$DIGEST_PY" dump "$1" "$BACKUP_DIR" 2>&1
}
# dump_data_digest <dump>: verified as for dump_digest, its data digest on
# stdout; the reason otherwise.
dump_data_digest() {
    python3 -c "$DIGEST_PY" data "$1" "$BACKUP_DIR" 2>&1
}
# db_ready: the db container up and answering (the maintenance database).
db_ready() {
    local i
    $COMPOSE up -d db >/dev/null 2>&1 || return 1
    for i in $(seq 1 30); do
        $COMPOSE exec -T db pg_isready -U "$DATABASE_USER" -d postgres >/dev/null 2>&1 && return 0
        sleep 2
    done
    return 1
}
# db_data_digest: the data digest of a fresh pg_dump of the database, taken
# with the command the unit's dumps are taken with (update.sh's take_dump);
# when the extractor refuses, its reason on stdout and non-zero.
db_data_digest() {
    ( set -o pipefail
      $COMPOSE exec -T db pg_dump -U "$DATABASE_USER" -d "$DATABASE_NAME" | python3 -c "$DIGEST_PY" data-stdin 2>&1 )
}
# db_restore_check <dump> [<digest>]: 0 when the database holds the dump's
# data (its data digest is the dump's, DIGEST_PY data), and the dump still
# has <digest> (dump_digest, the record's) when one is given; otherwise 1,
# with both data digests, or the reason one could not be read, on stdout.
db_restore_check() {
    local now want file
    if [ -n "${2:-}" ] && { ! file="$(dump_digest "$1")" || [ "$file" != "$2" ]; }; then
        echo "the dump is not as it was: $1 ($file, recorded $2)"
        return 1
    fi
    if ! want="$(dump_data_digest "$1")"; then
        echo "the dump's data cannot be checked: $want"
        return 1
    fi
    if ! now="$(db_data_digest 2>/dev/null)"; then
        echo "the database's data cannot be checked: ${now:-pg_dump failed}"
        return 1
    fi
    if [ "$now" != "$want" ]; then
        echo "the database's data digest is $now, the dump's $want"
        return 1
    fi
}


# image_wellformed <id>: a full image id.
image_wellformed() {
    printf '%s\n' "$1" | grep -Eqx 'sha256:[0-9a-f]{64}'
}

# dirs_state: where the two checkouts are, by identity and HEAD:
#   before     the merged checkout at <root>, the old one at .pre-merge,
#              no .post-merge
#   exchanged  the old one at <root>, the merged one at .pre-merge, no
#              .post-merge
#   renamed    the old one at <root>, no .pre-merge, the merged one at
#              .post-merge
#   other      anything else
dirs_state() {
    if crossing_id_is "$A_ROOT" "$A_ROOTID" && [ "$(crossing_head "$A_ROOT")" = "$A_MERGED" ] \
            && crossing_id_is "$A_PRE" "$A_PREID" && [ "$(crossing_head "$A_PRE")" = "$A_OLD" ] \
            && crossing_absent "$A_POST"; then
        echo before
    elif crossing_id_is "$A_ROOT" "$A_PREID" && [ "$(crossing_head "$A_ROOT")" = "$A_OLD" ] \
            && crossing_id_is "$A_PRE" "$A_ROOTID" && [ "$(crossing_head "$A_PRE")" = "$A_MERGED" ] \
            && crossing_absent "$A_POST"; then
        echo exchanged
    elif crossing_id_is "$A_ROOT" "$A_PREID" && [ "$(crossing_head "$A_ROOT")" = "$A_OLD" ] \
            && crossing_absent "$A_PRE" \
            && crossing_id_is "$A_POST" "$A_ROOTID" && [ "$(crossing_head "$A_POST")" = "$A_MERGED" ]; then
        echo renamed
    else
        echo other
    fi
}
# dirs_expected <step>: the dirs_state values a record at <step> allows.
dirs_expected() {
    case "$1" in
        stopping|restoring) echo "before" ;;
        exchanging) echo "before exchanged renamed" ;;
        reinstalling|starting|done) echo "renamed" ;;
    esac
}
dirs_refuse_unless() {  # dirs_refuse_unless <step>
    local st
    st="$(dirs_state)"
    case " $(dirs_expected "$1") " in
        *" $st "*) return 0 ;;
    esac
    refuse "✗ The checkouts are not where the rollback record ($ACR_RECORD, phase: $1)" \
        "  says they are: $A_ROOT, $A_PRE and $A_POST, by identity and HEAD (the merged" \
        "  checkout $A_ROOTID at $A_MERGED, the old one $A_PREID at $A_OLD)." \
        "  See: ls -la $(dirname "$A_ROOT")"
}

# stop_and_guard: the service stopped and the start flag set (with its
# drop-in), as every stop from restoring on leaves the unit. Prints one line
# for each; never fails.
stop_and_guard() {
    systemctl stop dtk 2>/dev/null
    if wait_backend_stopped; then
        $COMPOSE down --remove-orphans >/dev/null 2>&1
        echo "    • dtk service: STOPPED, with no backend process left running"
    else
        echo "    • dtk service: asked to stop, but the backend was still running after 60s (systemctl status dtk)"
    fi
    if crossing_absent "$UNRESOLVED_FLAG"; then
        if state_write 600 "$UNRESOLVED_FLAG" "" 2>/dev/null && ensure_unresolved_dropin >/dev/null 2>&1; then
            echo "    • start flag: set again ($UNRESOLVED_FLAG)"
        else
            echo "    • ⚠ Could not set the start flag $UNRESOLVED_FLAG again: dtk is NOT kept from starting on a reboot"
        fi
    else
        echo "    • start flag: $UNRESOLVED_FLAG, kept"
    fi
}

# ways_out <phase>: the refusal for a record at restoring, exchanging,
# reinstalling or starting.
ways_out() {
    echo "  The rollback record ($ACR_RECORD) is at phase: $1."
    if [ "$A_DUMP" = none ]; then
        echo "  No database restore is part of this rollback (the crossed install never"
        echo "  migrated); the database is as the crossing left it."
    else
        echo "  The database is to be the dump bound to crossed-merge, the database of"
        echo "  $A_OLD before the crossing:"
        echo "      $A_DUMP"
    fi
    echo "  The ways out:"
    echo "    • check the database and go on from this phase:"
    echo "          $(across_cmd) --resume-after-restore"
    if [ "$A_DUMP" != none ]; then
        echo "      It refuses unless the database is the dump's. If it is not (a load that"
        echo "      failed, or data saved since), restore that backup by hand first (the"
        echo "      database only), then run it."
    fi
}

# on_exit: the end of a run that did not succeed, decided by the record on
# disk (see the rule at the top).
on_exit() {
    local rc=$? step
    trap '' HUP INT TERM PIPE
    [ "$RUN_OK" -eq 1 ] && return 0
    [ "$RECORD_WRITTEN" -eq 1 ] || exit "$rc"
    set +e
    step="$(acr_disk_step)"
    echo ""
    case "$step" in
        absent)
            echo "✗ The rollback ended after its record was removed. The unit runs $A_OLD."
            exit "$rc" ;;
        done)
            echo "✗ The rollback ended after $A_OLD was started, answered /health and was"
            echo "  recorded in $LAST_DEPLOYED_SHA_FILE. It is left running. The rollback"
            echo "  record ($ACR_RECORD) is at done: run this again to finish:"
            echo "      $(across_cmd)"
            exit "$rc" ;;
    esac
    echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
    echo "  ROLLBACK ACROSS THE MERGE STOPPED (phase: $step)"
    echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
    echo ""
    echo "  State of the unit:"
    stop_and_guard
    case "$step" in
        stopping)
            echo "    • database and code: not changed"
            echo ""
            echo "  The next run starts again from stopping; run this again:"
            echo "      $(across_cmd)" ;;
        restoring|exchanging|reinstalling|starting)
            echo "    • code: $([ "$(dirs_state)" = before ] && echo "the merged checkout at $A_ROOT" || echo "the old checkout ($A_OLD) at $A_ROOT, the merged one beside it")"
            echo ""
            ways_out "$step" ;;
        *)
            echo "  ⚠ The rollback record cannot be read ($ACR_RECORD); see: sudo cat $ACR_RECORD" ;;
    esac
    echo ""
    exit "$rc"
}

# ---------------------------------------------------------------------------
# Rule checks for a first run. Each sets the A_* values or refuses.
# ---------------------------------------------------------------------------
# rule_crossing: rule 1.
rule_crossing() {
    local out body k v c_step c_root c_rootid c_new c_newid c_pre c_old c_target c_flag c_dump root
    if ! out="$(crossing_record_ok 2>&1)"; then
        refuse "✗ The crossing record cannot be used: $out"
    fi
    body="$(cat "$CROSS_RECORD" 2>/dev/null)" || refuse "✗ The crossing record $CROSS_RECORD cannot be read."
    if ! out="$(python3 -c "$CROSS_PY_BODY" check "$body" 2>&1)"; then
        refuse "✗ $CROSS_RECORD is a crossing record this script cannot use: $out." \
            "  See: sudo cat $CROSS_RECORD"
    fi
    while IFS=' ' read -r k v; do
        case "$k" in
            step) c_step="$v" ;; root) c_root="$v" ;; rootid) c_rootid="$v" ;; new) c_new="$v" ;;
            newid) c_newid="$v" ;; pre) c_pre="$v" ;; old) c_old="$v" ;; target) c_target="$v" ;;
            flag) c_flag="$v" ;; dump) c_dump="$v" ;;
        esac
    done <<< "$body"
    case "$c_step" in
        crossed|installing|migrating|starting) ;;
        checkpointed)
            refuse "✗ The crossing record is at step: checkpointed: the crossed install answered" \
                "  /health and recorded itself as deployed, so the crossing is complete." \
                "  There is no rollback across the merge after a completed crossing in this release." \
                "  Problems on the merged layout are fixed forward, with an update." ;;
        *)
            refuse "✗ The crossing record is at step: $c_step, a step of the bridge's crossing, not" \
                "  of a crossed install. The bridge's update.sh, in the previous checkout," \
                "  settles it:" \
                "      sudo ${c_pre:-$SELF_ROOT.pre-merge}/scripts/update.sh" ;;
    esac
    root="$(crossing_physical "$SELF_ROOT")"
    if [ "$c_root" != "$root" ] || [ -L "$SELF_ROOT" ]; then
        refuse "✗ The crossing record names the root $c_root; this script runs from $root (step: $c_step)."
    fi
    crossing_id_is "$c_root" "$c_newid" \
        || refuse "✗ $c_root is not the new checkout the crossing made: its identity is" \
            "  $(crossing_id "$c_root" || echo unreadable), the record says $c_newid (step: $c_step)."
    [ "$(crossing_head "$c_root")" = "$c_target" ] \
        || refuse "✗ $c_root is not at the crossing's target $c_target (HEAD is $(crossing_head "$c_root" | grep . || echo unreadable))."
    crossing_absent "$c_new" || refuse "✗ $c_new exists, and a completed crossing leaves none (step: $c_step)."
    crossing_id_is "$c_pre" "$c_rootid" \
        || refuse "✗ $c_pre is not the previous checkout the crossing kept: it is missing, not a" \
            "  real directory, or its identity is not $c_rootid (step: $c_step)."
    [ "$(crossing_head "$c_pre")" = "$c_old" ] \
        || refuse "✗ $c_pre is not at the previous commit $c_old (HEAD is $(crossing_head "$c_pre" | grep . || echo unreadable))."
    [ "$c_flag" = crossing ] && ! crossing_absent "$UNRESOLVED_FLAG" \
        || refuse "✗ The start flag the crossing set ($UNRESOLVED_FLAG) is missing (step: $c_step)."
    A_RULE=crossing; A_CROSSING="$c_step"; A_ROOT="$c_root"; A_ROOTID="$c_newid"
    A_PRE="$c_pre"; A_POST="$c_root.post-merge"; A_PREID="$c_rootid"
    A_OLD="$c_old"; A_MERGED="$c_target"; A_FLAG=crossing
    case "$c_step" in
        crossed|installing) A_DUMP=none ;;
        *)
            [ -n "${c_dump:-}" ] || refuse "✗ The crossing record is at step: $c_step and names no dump."
            A_DUMP="$c_dump" ;;
    esac
    # The old image: last-deployed-frontend is the old commit's until the
    # crossed install's checkpoint, which rule 1 never follows.
    local sha img
    sha="$(sed -n 's/^sha: //p' "$LAST_DEPLOYED_FRONTEND_FILE" 2>/dev/null | head -n 1)"
    img="$(sed -n 's/^image: //p' "$LAST_DEPLOYED_FRONTEND_FILE" 2>/dev/null | head -n 1)"
    if [ "$sha" != "$A_OLD" ] || ! image_wellformed "$img"; then
        refuse "✗ The old frontend image cannot be named: $LAST_DEPLOYED_FRONTEND_FILE does" \
            "  not name $A_OLD with a full image id (it reads sha '${sha:-none}', image '${img:-none}')."
    fi
    A_IMAGE="$img"
}


# finish_done: the record at done: the crossing record this rollback undid
# (its newid is the merged checkout's identity), the sentinel when it reads
# crossed-merge, then this record, each removed durably, in that order.
finish_done() {
    local out c_newid
    if ! crossing_absent "$CROSS_RECORD"; then
        c_newid="$(sed -n 's/^newid //p' "$CROSS_RECORD" 2>/dev/null | head -n 1)"
        if [ "$c_newid" = "$A_ROOTID" ]; then
            if ! out="$(crossing_record_ok 2>&1)" || ! state_remove "$CROSS_RECORD"; then
                echo "✗ Could not remove the crossing record $CROSS_RECORD ${out:+($out)}. The unit"
                echo "  runs $A_OLD; run this again:"
                echo "      $(across_cmd)"
                exit 1
            fi
        fi
    fi
    fail_point uncrossed
    if [ "$(tr -d '[:space:]' < "$SHA_FILE" 2>/dev/null)" = crossed-merge ]; then
        if ! state_remove "$SHA_FILE"; then
            echo "✗ Could not remove $SHA_FILE (it reads crossed-merge). The unit runs $A_OLD;"
            echo "  run this again:"
            echo "      $(across_cmd)"
            exit 1
        fi
    fi
    fail_point cleared
    if ! state_remove "$ACR_RECORD"; then
        echo "✗ Could not remove $ACR_RECORD. The unit runs $A_OLD; run this again:"
        echo "      $(across_cmd)"
        exit 1
    fi
    RUN_OK=1
    echo ""
    echo "  ✓ Rolled back across the merge. The unit runs $A_OLD at $A_ROOT, with the"
    echo "    database $([ "$A_DUMP" = none ] && echo "as the crossing left it" || echo "of $A_DUMP")."
    echo "    The merged checkout is kept at $A_POST."
    exit 0
}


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
#       old commit; last-deployed-SHA that commit; dtk healthy; and no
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
ACROSS_RECORD="/etc/dtk/rollback-across-merge"
ACROSS_CROSS_RECORD="/etc/dtk/crossing"
ACROSS_DEPLOYED_FILE="/var/lib/dtk/backups/last-deployed-SHA"
ACROSS_SENTINEL_FILE="/var/lib/dtk/backups/pre-update-SHA"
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

# The stem guard, run on DUMP_FILE before anything is stopped.
run_stem_guard() {
# ---- verbatim from scripts/rollback-update.sh:1321-1615 (this release) ----
STEMS_AT_RISK_FILE="$BACKUP_DIR/rollback-stems-at-risk"
STORAGE_OVERRIDE_FILE="$STATE_DIR/storage-override.json"

# The projects roots to look under, one per line, no duplicates.
stem_roots() {
    local override="" default
    if [ -f "$STORAGE_OVERRIDE_FILE" ]; then
        if command -v python3 >/dev/null 2>&1; then
            override="$(python3 -c 'import json,sys
try:
    v = json.load(open(sys.argv[1], encoding="utf-8")).get("projects_root") or ""
except Exception:
    v = ""
print(v)' "$STORAGE_OVERRIDE_FILE" 2>/dev/null)"
        else
            override="$(sed -n 's/.*"projects_root"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$STORAGE_OVERRIDE_FILE" 2>/dev/null | head -n 1)"
        fi
    fi
    if [ -n "${PROJECTS_ROOT:-}" ]; then
        default="$PROJECTS_ROOT"
    else
        default="$(backend_path "$(captua_env DATA_DIR /var/lib/dtk)")/projects"
    fi
    [ -z "$override" ] || override="$(backend_path "$override")"
    printf '%s\n%s\n' "$override" "$(backend_path "$default")" | awk 'NF && !seen[$0]++'
}

# backend_path <path>: the path as the backend resolves it. Its settings
# become Path objects resolved against its working directory, which is
# <project>/backend (start.sh cds there): an absolute path as it is, a
# relative one under that directory. Not the project root, where this script
# runs. check_dump_images resolves image paths the same way.
backend_path() {
    case "$1" in
        /*) printf '%s' "$1" ;;
        *)  printf '%s' "$PROJECT_ROOT/backend/$1" ;;
    esac
}

# read_dump_catalogue <dir>: stream the dump once and write, in <dir>,
#   collections  <id>\t<name>\t<stem>          (stem as in the dump, \N for none)
#   records      <id>\t<collection_id>
#   images       <record_id>\t<file_path>      (masters not freed to offsite)
# Exit 0 when the dump has COPY blocks for record_images (with record_id and
# file_path) and records (with id and collection_id); 1 otherwise. COPY text
# escapes a backslash as \\; that is undone in paths and names.
read_dump_catalogue() {
    gunzip -c "$DUMP_FILE" 2>/dev/null | awk -F'\t' -v dir="$1" '
        function cols(line, prefix,    c, n, i) {
            c = line; sub(prefix, "", c); sub(/\) FROM stdin;$/, "", c)
            n = split(c, names, /, /)
            delete col
            for (i = 1; i <= n; i++) col[names[i]] = i
        }
        function unesc(v) { gsub(/\\\\/, "\\", v); return v }
        /^COPY public\.collections \(/ {
            cols($0, "^COPY public\\.collections \\(")
            if (("id" in col) && ("name" in col)) { block = "c"; cid = col["id"]; cname = col["name"]; cstem = ("filename_stem" in col) ? col["filename_stem"] : 0 }
            next
        }
        /^COPY public\.record_images \(/ {
            cols($0, "^COPY public\\.record_images \\(")
            if (("record_id" in col) && ("file_path" in col)) { block = "i"; irec = col["record_id"]; ipath = col["file_path"]; ifreed = ("master_freed_at" in col) ? col["master_freed_at"] : 0; got_i = 1 }
            next
        }
        /^COPY public\.records \(/ {
            cols($0, "^COPY public\\.records \\(")
            if (("id" in col) && ("collection_id" in col)) { block = "r"; rid = col["id"]; rcol = col["collection_id"]; got_r = 1 }
            next
        }
        block != "" && $0 == "\\." { block = ""; next }
        block == "c" { print $cid "\t" unesc($cname) "\t" (cstem ? $cstem : "\\N") > (dir "/collections"); next }
        block == "i" { if (!ifreed || $ifreed == "\\N") print $irec "\t" unesc($ipath) > (dir "/images"); next }
        block == "r" { print $rid "\t" $rcol > (dir "/records"); next }
        END { exit (got_i && got_r) ? 0 : 1 }'
}

# check_dump_images <dir>: look for each image of <dir>/images on disk, as
# the backend resolves its path, and write <dir>/missing_by_volume:
#   <volume id or ->\t<name>\t<stem or ->\t<missing>\t<total>\t<first missing path>
# for each volume with at least one image missing.
check_dump_images() {
    local d="$1" rec path full
    : > "$d/checked"
    while IFS="$(printf '\t')" read -r rec path; do
        case "$path" in
            /*) full="$path" ;;
            *)  full="$PROJECT_ROOT/backend/$path" ;;
        esac
        if [ -e "$full" ]; then
            printf '%s\t1\t\n' "$rec"
        else
            printf '%s\t0\t%s\n' "$rec" "$full"
        fi
    done < "$d/images" > "$d/checked"
    : >> "$d/collections"; : >> "$d/records"
    awk -F'\t' '
        FILENAME ~ /\/collections$/ { name[$1] = $2; stem[$1] = $3; next }
        FILENAME ~ /\/records$/     { vol[$1] = $2; next }
        {
            v = ($1 in vol) ? vol[$1] : "\\N"
            if (v == "") v = "\\N"
            total[v]++
            if ($2 == "0") { missing[v]++; if (!(v in example)) example[v] = $3 }
        }
        END {
            for (v in missing) {
                if (v == "\\N") { id = "-"; n = "(no volume)"; st = "-" }
                else { id = v; n = (v in name) ? name[v] : "(not in the backup)"; st = (v in stem && stem[v] != "\\N") ? stem[v] : "-" }
                print id "\t" n "\t" st "\t" missing[v] "\t" total[v] "\t" example[v]
            }
        }' "$d/collections" "$d/records" "$d/checked" | sort -t"$(printf '\t')" -k1,1n > "$d/missing_by_volume"
}

STEM_DB_STARTED=0
stem_guard_db_down() {
    if [ "$STEM_DB_STARTED" -eq 1 ]; then
        $COMPOSE stop db >/dev/null 2>&1 || true
    fi
}
stem_guard_refuse_unanswered() {
    echo "✗ Could not check the current database for volumes with a stem directory"
    echo "  ($1). A check that cannot answer is not a clean result, so the"
    echo "  rollback is refused with nothing changed. Make the database reachable"
    echo "  (sudo systemctl start dtk, or start its container alone) and run this"
    echo "  again."
    stem_guard_db_down
    exit 1
}

echo "→ Checking for volumes the restore would cut off from their files..."
if ! RUNNING_DB="$($COMPOSE ps --services --status running 2>/dev/null)"; then
    stem_guard_refuse_unanswered "docker compose ps failed"
fi
if ! printf '%s\n' "$RUNNING_DB" | grep -qx db; then
    # Only the db container, as update.sh does for its backup; stopped again
    # below if the rollback is refused.
    STEM_DB_STARTED=1
    # Until the rollback is confirmed and step 2 takes over the containers,
    # every exit stops it again: a refusal, a declined confirmation, no
    # terminal, a failed read. Cleared before step 2; no other EXIT trap
    # is set in this script.
    trap 'stem_guard_db_down' EXIT
    $COMPOSE up -d --no-recreate db >/dev/null 2>&1 || stem_guard_refuse_unanswered "the db container could not be started"
fi
# The server is asked through the maintenance database, postgres: a restore
# interrupted between its DROP and its CREATE leaves no application database
# to connect to, and that is the state the retry this script prints exists to
# repair.
for i in $(seq 1 30); do
    if $COMPOSE exec -T db pg_isready -U "$DATABASE_USER" -d postgres >/dev/null 2>&1; then
        break
    fi
    [ "$i" -lt 30 ] || stem_guard_refuse_unanswered "the database did not become ready in 60s"
    sleep 2
done
if ! DB_EXISTS="$($COMPOSE exec -T db psql -U "$DATABASE_USER" -d postgres -At \
        -c "SELECT 1 FROM pg_database WHERE datname = '$DATABASE_NAME'" 2>/dev/null)"; then
    stem_guard_refuse_unanswered "the query failed"
fi
HAS_COLLECTIONS=""
HAS_STEM_COLUMN=""
if [ -n "$DB_EXISTS" ]; then
    if ! HAS_COLLECTIONS="$($COMPOSE exec -T db psql -U "$DATABASE_USER" -d "$DATABASE_NAME" -At \
            -c "SELECT to_regclass('public.collections')" 2>/dev/null)"; then
        stem_guard_refuse_unanswered "the query failed"
    fi
    # A schema from before the stem migration has the table without the
    # column; then no volume has a stem in the current database.
    if [ -n "$HAS_COLLECTIONS" ] && ! HAS_STEM_COLUMN="$($COMPOSE exec -T db psql -U "$DATABASE_USER" -d "$DATABASE_NAME" -At \
            -c "SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'collections' AND column_name = 'filename_stem'" 2>/dev/null)"; then
        stem_guard_refuse_unanswered "the query failed"
    fi
fi
STEMS_AT_RISK=""
DUMP_CHECKED=1
STEM_WORK="$(umask 077; mktemp -d "${TMPDIR:-/tmp}/dtk-stem-guard.XXXXXX")" \
    || stem_guard_refuse_unanswered "no temporary directory for reading the backup"
# The backup's own images, against the disk.
if read_dump_catalogue "$STEM_WORK"; then
    : >> "$STEM_WORK/images"
    check_dump_images "$STEM_WORK"
    while IFS="$(printf '\t')" read -r vid vname vstem vmiss vtotal vex; do
        [ -n "$vid" ] || continue
        STEMS_AT_RISK="${STEMS_AT_RISK}$(printf '%s\t%s\t%s\t%s\t%s\t%s' "$vid" "$vname" "$vstem" "$vmiss" "$vtotal" "$vex")"$'\n'
    done < "$STEM_WORK/missing_by_volume"
else
    DUMP_CHECKED=0
fi
# The current database: volumes with a stem directory that the backup does
# not have (or, when the backup could not be read, every one of them).
if [ -z "$DB_EXISTS" ]; then
    # Dropped and not created again: a restore interrupted after its DROP.
    echo "  The database $DATABASE_NAME does not exist: an interrupted restore removed it."
    echo "  It holds no volume, so none can lose its files."
elif [ -z "$HAS_COLLECTIONS" ]; then
    # Dropped, or never created: a restore that failed part-way leaves this.
    echo "  The current database has no volumes table, so no volume can lose its files."
elif [ -z "$HAS_STEM_COLUMN" ]; then
    echo "  The current database predates file name stems, so no volume in it has a"
    echo "  stem directory to lose; the backup's own images are still checked."
else
    if ! STEMMED="$($COMPOSE exec -T db psql -U "$DATABASE_USER" -d "$DATABASE_NAME" -At -F "$(printf '\t')" \
            -c "SELECT id, translate(name, E'\t\n\r', '   '), filename_stem FROM collections WHERE filename_stem IS NOT NULL ORDER BY id" 2>/dev/null)"; then
        rm -rf "$STEM_WORK"
        stem_guard_refuse_unanswered "the query failed"
    fi
    if [ -n "$STEMMED" ]; then
        ROOTS="$(stem_roots)"
        while IFS="$(printf '\t')" read -r vid vname vstem; do
            [ -n "$vid" ] || continue
            vdir=""
            while IFS= read -r root; do
                [ -n "$root" ] || continue
                if [ -d "$root/$vstem" ]; then vdir="$root/$vstem"; break; fi
            done <<< "$ROOTS"
            [ -n "$vdir" ] || continue
            if [ "$DUMP_CHECKED" -eq 1 ]; then
                if cut -f1 "$STEM_WORK/collections" 2>/dev/null | grep -qxF "$vid"; then
                    continue
                fi
                STEMS_AT_RISK="${STEMS_AT_RISK}$(printf '%s\t%s\t%s\tnot-in-backup\t-\t%s' "$vid" "$vname" "$vstem" "$vdir")"$'\n'
            else
                STEMS_AT_RISK="${STEMS_AT_RISK}$(printf '%s\t%s\t%s\tunknown\t-\t%s' "$vid" "$vname" "$vstem" "$vdir")"$'\n'
            fi
        done <<< "$STEMMED"
    fi
fi
rm -rf "$STEM_WORK"

if [ -n "$STEMS_AT_RISK" ]; then
    if ! ( umask 077
           {
               echo "# rollback-update.sh, $(date +%Y-%m-%dT%H:%M:%S%z): volumes whose images, as the"
               echo "# backup being restored records them, are not on disk now, or that the backup"
               echo "# does not have."
               echo "# dump: $DUMP_FILE"
               if [ "$ACCEPT_LOST_STEMS" -eq 1 ]; then
                   echo "# accepted: yes (--accept-lost-stems)"
               else
                   echo "# accepted: no"
               fi
               if [ "$DUMP_CHECKED" -eq 1 ]; then
                   echo "# dump-check: per image"
               else
                   echo "# dump-check: not possible; every volume with a stem directory is listed"
               fi
               printf 'id\tname\tfilename_stem\timages_missing\timages_total\texample\n'
               printf '%s' "$STEMS_AT_RISK"
           } > "$STEMS_AT_RISK_FILE.tmp" ) || ! mv -f "$STEMS_AT_RISK_FILE.tmp" "$STEMS_AT_RISK_FILE"; then
        rm -f "$STEMS_AT_RISK_FILE.tmp" 2>/dev/null || true
        echo "✗ Could not write the list of volumes at risk to $STEMS_AT_RISK_FILE."
        echo "  Aborting with nothing changed — the database is untouched."
        stem_guard_db_down
        exit 1
    fi
    if [ "$ACCEPT_LOST_STEMS" -ne 1 ]; then
        echo "✗ Restoring this backup may cut volumes off from their files:"
        while IFS="$(printf '\t')" read -r vid vname vstem vmiss vtotal vex; do
            [ -n "$vid" ] || continue
            case "$vmiss" in
                not-in-backup) echo "    id $vid  \"$vname\"  stem $vstem: not in the backup; its files are in $vex" ;;
                unknown)       echo "    id $vid  \"$vname\"  stem $vstem: its files are in $vex" ;;
                *)  if [ "$vid" = "-" ]; then
                        echo "    no volume: $vmiss of $vtotal images not on disk, e.g. $vex"
                    else
                        echo "    id $vid  \"$vname\"  stem $vstem: $vmiss of $vtotal images not on disk, e.g. $vex"
                    fi ;;
            esac
        done <<< "$STEMS_AT_RISK"
        echo "  After the rollback the catalogue would be as it is in the backup"
        echo "  $DUMP_FILE."
        echo "  Its records would point at image files that are not where it says,"
        echo "  for instance because they were moved into the volume's stem directory"
        echo "  after the backup was taken; and a volume the backup does not have would"
        echo "  be gone from the catalogue, its files left in its directory. Masters"
        echo "  freed to offsite storage are not counted."
        if [ "$DUMP_CHECKED" -ne 1 ]; then
            echo "  The backup's images could not be read, so every volume with a stem"
            echo "  directory is listed; some of them may be safe."
        fi
        echo "  The list is in $STEMS_AT_RISK_FILE."
        echo "  Nothing has been changed. To roll back anyway, accepting this, run the"
        echo "  same command again with --accept-lost-stems."
        stem_guard_db_down
        exit 1
    fi
    echo "  --accept-lost-stems: rolling back anyway. The volumes at risk are listed"
    echo "  in $STEMS_AT_RISK_FILE."
    # A retry of an interrupted run is the same decision.
    RESUME_CMD="$RESUME_CMD --accept-lost-stems"
else
    echo "  None."
fi
echo ""
# ---- end of the verbatim copy ----
}

# carry_env: the merged checkout's .env, at <post>/.env, copied over the
# old checkout's, with the old file's owner and mode, through a temporary
# file renamed over it; the old one kept first, 0600, at the record's
# envkeep. Both durable. Nothing when they are the same or the merged
# checkout has none.
carry_env() {
    python3 -c '
import os, sys, time
src, dst, kept = sys.argv[1:4]
def fsync_dir(p):
    fd = os.open(p, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)
def write(path, data, mode, owner=None):
    tmp = path + ".tmp"
    if os.path.lexists(tmp):
        os.unlink(tmp)
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, mode)
    try:
        os.fchmod(fd, mode)
        if owner:
            os.fchown(fd, *owner)
        while data:
            data = data[os.write(fd, data):]
        os.fsync(fd)
    finally:
        os.close(fd)
    os.rename(tmp, path)
    fsync_dir(os.path.dirname(path))
if not os.path.lexists(src):
    print("  The merged checkout has no .env; the old checkout keeps its own.")
    sys.exit(0)
with open(src, "rb") as f:
    new = f.read()
st = os.lstat(dst)
if not os.path.isfile(dst) or os.path.islink(dst):
    sys.exit("%s is not a regular file" % dst)
with open(dst, "rb") as f:
    old = f.read()
if old == new:
    print("  .env: the same in both checkouts.")
    sys.exit(0)
# A keep this rollback wrote in an earlier run (cut off before the copy
# below) already holds the old .env: it is not written again.
if not os.path.lexists(kept):
    write(kept, old, 0o600)
write(dst, new, st.st_mode & 0o7777, (st.st_uid, st.st_gid))
print("  .env: the merged checkout'"'"'s, copied over the old one (kept as %s)." % kept)
' "$A_POST/.env" "$A_ROOT/.env" "$A_ENVKEEP"
}

# ---------------------------------------------------------------------------
# The phases.
# ---------------------------------------------------------------------------
phase_stopping() {
    set_phase stopping || exit 1
    echo "→ Stopping dtk, with the start flag set..."
    if crossing_absent "$UNRESOLVED_FLAG"; then
        state_write 600 "$UNRESOLVED_FLAG" "" || { echo "✗ Could not set the start flag $UNRESOLVED_FLAG."; exit 1; }
    fi
    ensure_unresolved_dropin || { echo "✗ Could not install the start guard ($UNRESOLVED_DROPIN)."; exit 1; }
    systemctl stop dtk 2>/dev/null || true
    $COMPOSE down --remove-orphans
    if ! wait_backend_stopped; then
        echo "✗ The backend did not stop (systemctl status dtk; pgrep -af uvicorn)."
        exit 1
    fi
}

phase_restoring() {
    local now
    db_env_check "restoring" || exit 1
    set_phase restoring || exit 1
    if [ "$A_DUMP" = none ]; then
        echo "→ No database restore: the crossed install never migrated."
        return 0
    fi
    echo "→ Restoring the database from $A_DUMP..."
    db_ready || { echo "✗ The database did not become ready."; exit 1; }
    $COMPOSE exec -T db psql -U "$DATABASE_USER" -d postgres -v ON_ERROR_STOP=1 \
        -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '$DATABASE_NAME' AND pid <> pg_backend_pid();" \
        >/dev/null
    $COMPOSE exec -T db psql -U "$DATABASE_USER" -d postgres -v ON_ERROR_STOP=1 \
        -c "DROP DATABASE IF EXISTS \"$DATABASE_NAME\";" \
        -c "CREATE DATABASE \"$DATABASE_NAME\" OWNER \"$DATABASE_USER\";" \
        >/dev/null
    if ! ( set -o pipefail; gunzip -c "$A_DUMP" | $COMPOSE exec -T db psql -U "$DATABASE_USER" -d "$DATABASE_NAME" -v ON_ERROR_STOP=1 >/dev/null ); then
        echo "✗ Restore FAILED while loading the dump; the database may be partial."
        exit 1
    fi
    if ! now="$(db_restore_check "$A_DUMP" "$A_DIGEST")"; then
        echo "✗ After the load the database is not the dump's: $now."
        exit 1
    fi
    $COMPOSE down --remove-orphans
    echo "  ✓ The database is the dump's."
}

phase_exchanging() {
    local st
    set_phase exchanging || exit 1
    st="$(dirs_state)"
    if [ "$st" = before ]; then
        echo "→ Exchanging $A_ROOT and $A_PRE..."
        crossing_sync || exit 1
        crossing_exchange "$A_ROOT" "$A_PRE" || true
        st="$(dirs_state)"
        [ "$st" = exchanged ] || { echo "✗ After the exchange, $A_ROOT and $A_PRE are not exchanged."; exit 1; }
        crossing_sync || exit 1
    fi
    fail_point exchanged
    if [ "$st" = exchanged ]; then
        run_as_repo_owner mv -- "$A_PRE" "$A_POST" || { echo "✗ Could not rename $A_PRE to $A_POST."; exit 1; }
        st="$(dirs_state)"
        crossing_sync || exit 1
    fi
    [ "$st" = renamed ] || { echo "✗ The checkouts are not as the exchange leaves them."; exit 1; }
    echo "  ✓ The old checkout ($A_OLD) is at $A_ROOT; the merged one at $A_POST."
}

phase_reinstalling() {
    local name now
    set_phase reinstalling || exit 1
    echo "→ Putting back what the old layout needs..."
    carry_env || { echo "✗ Could not copy the merged checkout's .env into $A_ROOT."; exit 1; }
    db_env_check "going on" || exit 1
    "$A_ROOT/scripts/install-system-helper.sh" || { echo "✗ The old checkout's install-system-helper.sh failed."; exit 1; }
    "$A_ROOT/scripts/install-network-permissions.sh" || { echo "✗ The old checkout's install-network-permissions.sh failed."; exit 1; }
    ensure_unresolved_dropin || { echo "✗ Could not install the start guard ($UNRESOLVED_DROPIN)."; exit 1; }
    name="$(frontend_image_name)"
    [ -n "$name" ] || { echo "✗ Compose does not name the frontend image."; exit 1; }
    docker tag "$A_IMAGE" "$name" || { echo "✗ docker tag $A_IMAGE $name failed."; exit 1; }
    now="$(docker image inspect --format '{{.Id}}' "$name" 2>/dev/null || true)"
    [ "$now" = "$A_IMAGE" ] || { echo "✗ $name is ${now:-nothing}, not $A_IMAGE, after the tag."; exit 1; }
    echo "  ✓ $name is $A_IMAGE again; the helper and its drop-in are the old checkout's."
}

phase_starting() {
    local img
    db_env_check "starting the old version" || exit 1
    set_phase starting || exit 1
    state_remove "$UNRESOLVED_FLAG" || { echo "✗ Could not remove $UNRESOLVED_FLAG."; exit 1; }
    echo "→ Starting $A_OLD..."
    systemctl start dtk
    echo "  Waiting up to ${HEALTH_TIMEOUT}s for the backend to answer /health..."
    wait_for_health "$HEALTH_TIMEOUT" || { echo "✗ The backend of $A_OLD did not answer /health."; exit 1; }
    img="$(frontend_image_id || true)"
    [ "$img" = "$A_IMAGE" ] || { echo "✗ The frontend serving is ${img:-unreadable}, not $A_IMAGE."; exit 1; }
    state_write 644 "$LAST_DEPLOYED_FRONTEND_FILE" "sha: $A_OLD"$'\n'"image: $A_IMAGE"$'\n' \
        || { echo "✗ Could not write $LAST_DEPLOYED_FRONTEND_FILE."; exit 1; }
    state_write 644 "$LAST_DEPLOYED_SHA_FILE" "$A_OLD"$'\n' \
        || { echo "✗ Could not write $LAST_DEPLOYED_SHA_FILE."; exit 1; }
    set_phase done || exit 1
}

run_from() {  # run_from <phase>: that phase and every one after it
    case "$1" in
        stopping)     phase_stopping; phase_restoring; phase_exchanging; phase_reinstalling; phase_starting ;;
        restoring)    phase_restoring; phase_exchanging; phase_reinstalling; phase_starting ;;
        exchanging)   phase_exchanging; phase_reinstalling; phase_starting ;;
        reinstalling) phase_reinstalling; phase_starting ;;
        starting)     phase_starting ;;
    esac
    finish_done
}


# ---------------------------------------------------------------------------
# Main.
# ---------------------------------------------------------------------------
echo "=========================================="
echo " Captua — roll back across the merge"
echo "=========================================="
echo ""

# A record at done: what done left is finished by across_done_settle. In
# its state (a), the old checkout running, that is the end of this run; in
# (b), a new crossing kept the checkout it restored, and this run goes on as
# if there were no record.
if ! crossing_absent "$ACR_RECORD" && [ "$(acr_disk_step)" = done ]; then
    if ! acr_read; then
        refuse "✗ The rollback record $ACR_RECORD cannot be used: $ACR_ERR"
    fi
    set_project_root "$A_ROOT"
    if across_done_settle && [ "$ACROSS_DONE_STATE" = a ]; then
        echo "  ✓ Rolled back across the merge. The unit runs $A_OLD at $A_ROOT; the merged"
        echo "    checkout is kept at $A_POST."
        exit 0
    fi
    if [ "$ACROSS_DONE_STATE" != b ]; then
        refuse "✗ The rollback record $ACR_RECORD is at done, but the old checkout ($A_OLD)" \
            "  is neither running at $A_ROOT nor kept by a new crossing at $A_PRE:" \
            "  ${ACROSS_DONE_ERR:-the unit is in neither state that finishes it}." \
            "  See: sudo cat $ACR_RECORD"
    fi
    A_STEP=""; A_RULE=""; A_CROSSING=""; A_ROOT=""; A_ROOTID=""; A_PRE=""; A_POST=""
    A_PREID=""; A_OLD=""; A_MERGED=""; A_DUMP=""; A_DIGEST=""; A_IMAGE=""; A_FLAG=""
    A_DBNAME=""; A_DBUSER=""; A_DBHOST=""; A_DBPORT=""; A_ENVKEEP=""
    set_project_root "$SELF_ROOT"
fi

if ! crossing_absent "$ACR_RECORD"; then
    # A run before this one left its record: it is the authority.
    if ! acr_read; then
        refuse "✗ The rollback record $ACR_RECORD cannot be used: $ACR_ERR" \
            "  See: sudo cat $ACR_RECORD"
    fi
    set_project_root "$A_ROOT"
    use_recorded_db
    case "$A_STEP" in
        stopping)
            dirs_refuse_unless stopping
            crossing_absent "$A_ENVKEEP" || refuse "✗ $A_ENVKEEP exists; the rollback keeps the old .env there."
            refuse_unless_clean
            if [ "$A_DUMP" != none ]; then
                if ! digest="$(dump_digest "$A_DUMP")" || [ "$digest" != "$A_DIGEST" ]; then
                    refuse "✗ The dump the rollback record names is not as it was: $A_DUMP ($digest)."
                fi
            fi
            docker image inspect "$A_IMAGE" >/dev/null 2>&1 \
                || refuse "✗ The old frontend image $A_IMAGE is no longer on this unit."
            if [ "$A_DUMP" != none ]; then
                stem_settings "$A_PRE" "$A_ROOT/.env" \
                    || refuse "✗ The old checkout's settings (its projects root) cannot be read."
                DUMP_FILE="$A_DUMP"; RESUME_CMD="$(across_cmd)"
                run_stem_guard
            fi
            trap on_exit EXIT
            trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
            RECORD_WRITTEN=1
            echo "→ The rollback record is at stopping: starting again from there."
            run_from stopping ;;
    esac
    # restoring, exchanging, reinstalling, starting
    dirs_refuse_unless "$A_STEP"
    if [ "$RESUME" -eq 1 ]; then
        refuse_unless_clean
    fi
    if [ "$RESUME" -ne 1 ]; then
        echo "✗ A rollback across the merge stopped part-way, so this run will not start"
        echo "  another."
        ways_out "$A_STEP"
        echo "  Nothing has been changed."
        exit 1
    fi
    trap on_exit EXIT
    trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
    RECORD_WRITTEN=1
    echo "→ Resuming at phase $A_STEP. Checking the service is stopped and the start flag set..."
    if ! backend_fully_stopped; then
        systemctl stop dtk 2>/dev/null || true
        wait_backend_stopped || { echo "✗ The backend did not stop."; exit 1; }
    fi
    if crossing_absent "$UNRESOLVED_FLAG"; then
        state_write 600 "$UNRESOLVED_FLAG" "" || { echo "✗ Could not set the start flag."; exit 1; }
    fi
    ensure_unresolved_dropin || exit 1
    if [ "$A_DUMP" != none ]; then
        echo "→ Checking that the database is the dump's ($A_DUMP)..."
        db_ready || { echo "✗ The database did not become ready."; exit 1; }
        if ! now="$(db_restore_check "$A_DUMP" "$A_DIGEST")"; then
            $COMPOSE down --remove-orphans >/dev/null 2>&1 || true
            # Nothing was changed by this run: the record stays as it was.
            RECORD_WRITTEN=0
            echo "✗ The database is not the dump's ($now), so the rollback"
            echo "  does not go on."
            ways_out "$A_STEP"
            echo "  Nothing has been changed."
            exit 1
        fi
        $COMPOSE down --remove-orphans
        echo "  ✓ It is."
    fi
    case "$A_STEP" in
        restoring) run_from exchanging ;;
        *) run_from "$A_STEP" ;;
    esac
fi

if [ "$RESUME" -eq 1 ]; then
    refuse "✗ There is no rollback record ($ACR_RECORD): nothing to resume."
fi

case "$SELF_ROOT" in
    *.post-merge)
        refuse "✗ This script runs from $SELF_ROOT, the merged checkout a rollback kept, and" \
            "  there is no rollback record to finish." ;;
esac

if [ -e "$UNRESOLVED_FILE" ] || [ -L "$UNRESOLVED_FILE" ]; then
    refuse "✗ $UNRESOLVED_FILE exists: an ordinary update or rollback was left" \
        "  unresolved. Resolve it first (sudo $SELF_ROOT/scripts/rollback-update.sh)."
fi
if crossing_absent "$CROSS_RECORD"; then
    refuse "✗ There is no crossing record: the crossed install has completed (or this unit" \
        "  never crossed to the merged layout)." \
        "  There is no rollback across the merge after a completed crossing in this release." \
        "  Problems on the merged layout are fixed forward, with an update."
fi
rule_crossing
set_project_root "$A_ROOT"
# The database the old version will run with: what the old checkout's
# backend resolves with the merged checkout's .env, which carry_env puts in
# place, read once, here.
DB_LITERAL="$(db_literal_check "$A_PRE" "$A_ROOT/.env" 2>&1)" \
    || refuse "✗ $DB_LITERAL."
DB_SETTINGS="$(db_resolve "$A_PRE" "$A_ROOT/.env" 2>&1)" \
    || refuse "✗ The database settings the old version would run with cannot be read: $DB_SETTINGS."
read -r A_DBNAME A_DBUSER A_DBHOST A_DBPORT <<< "$DB_SETTINGS"
# Only the standard database setup (see the top): the backend's endpoint is
# then the db container this script restores and checks.
STANDARD_DB="Only the standard database setup is rolled back: DATABASE_HOST localhost or 127.0.0.1, and DATABASE_PORT the port the old checkout's Compose configuration publishes for the db container."
case "$A_DBHOST" in
    localhost|127.0.0.1) ;;
    *) refuse "✗ With the merged .env the old version's backend connects to DATABASE_HOST=$A_DBHOST" \
           "  (unset, its default is db), not to the db container's published port." "  $STANDARD_DB" ;;
esac
DB_PUBLISHED="$(db_published_port "$A_PRE" "$A_ROOT/.env")"
[ -n "$DB_PUBLISHED" ] \
    || refuse "✗ The db container's published port in the old checkout's Compose configuration" \
        "  cannot be read (docker compose config)." "  $STANDARD_DB"
if [ "$A_DBPORT" != "$DB_PUBLISHED" ]; then
    refuse "✗ With the merged .env the old version's backend uses DATABASE_PORT=$A_DBPORT, and the old" \
        "  checkout's Compose configuration publishes the db container on $DB_PUBLISHED." "  $STANDARD_DB"
fi
use_recorded_db
A_ENVKEEP="$BACKUP_DIR/env-before-rollback-$(date +%Y%m%d-%H%M%S)"
# Every path the run creates is absent now.
crossing_absent "$A_POST" \
    || refuse "✗ $A_POST exists: the merged checkout would be kept there, and a rollback" \
        "  across the merge kept one there before. Move it aside, then run this again."
crossing_absent "$A_ENVKEEP" || refuse "✗ $A_ENVKEEP exists; the rollback keeps the old .env there."
refuse_unless_clean
if [ "$A_DUMP" = none ]; then
    A_DIGEST=none
else
    A_DIGEST="$(dump_digest "$A_DUMP")" \
        || refuse "✗ The backup to restore does not verify: $A_DIGEST"
fi
if [ "$(docker image inspect --format '{{.Id}}' "$A_IMAGE" 2>/dev/null)" != "$A_IMAGE" ]; then
    refuse "✗ The old frontend image $A_IMAGE is not on this unit. Building it again" \
        "  from the old checkout runs npm and may need the network, which this script" \
        "  does not do."
fi

if [ "$A_DUMP" != none ]; then
    stem_settings "$A_PRE" "$A_ROOT/.env" \
        || refuse "✗ The old checkout's settings (its projects root) cannot be read."
    DUMP_FILE="$A_DUMP"
    RESUME_CMD="$(across_cmd)"
    run_stem_guard
fi

echo "This will:"
echo "  • stop dtk;"
if [ "$A_DUMP" = none ]; then
    echo "  • leave the database as it is (the crossed install never migrated it);"
else
    echo "  • RESTORE the database from:"
    echo "      $A_DUMP"
    echo "    ⚠  This DISCARDS anything saved since the crossing."
fi
echo "  • put the checkout from before the merge ($A_OLD) back at $A_ROOT, and keep"
echo "    the merged one ($A_MERGED) at $A_POST;"
echo "  • put back its helper and its frontend image ($A_IMAGE), and start it."
echo ""
if [ "$ASSUME_YES" -ne 1 ]; then
    if [ ! -t 0 ]; then
        refuse "✗ No terminal to confirm on, and --yes was not given."
    fi
    printf "Type 'yes' to roll back across the merge: "
    read -r answer
    [ "$answer" = yes ] || refuse "✗ Not confirmed."
fi

trap on_exit EXIT
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
run_from stopping
