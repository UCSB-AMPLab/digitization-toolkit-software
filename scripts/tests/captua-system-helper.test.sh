#!/bin/bash
# Tests for scripts/captua-system-helper: argument handling for the verbs that
# take no arguments (poweroff, reboot, restart-backend), the update-page verbs
# (update-page-start, update-page-stop), the name rule of prepare-projects,
# set-timezone and the usage text.
#
#   bash scripts/tests/captua-system-helper.test.sh
#
# The helper sets its own PATH (/usr/sbin:/usr/bin:/sbin:/bin) so that a
# caller cannot redirect the tools it runs. A stub on the caller's PATH would
# therefore never be reached, so each case runs a COPY of the helper whose
# PATH line puts a directory of stubs first. Everything else in the copy is
# the helper as shipped. The stub systemctl records its arguments and runs
# nothing. The mount and umount verbs are not covered here. For
# prepare-projects the copy's mounts root is in the test's temporary directory,
# and the copy runs $PREP_HOOK, when set, right after the verb's mkdir, so a
# case can change the drive at that moment. The shipped helper has no hook.
#
# For the update-page verbs the copy's fixed paths (the marker update.sh and
# rollback-update.sh write, the uid it must belong to, the unresolved-deployment
# flag, the installed page, its runtime copy, python3) point into the test's
# temporary directory too. The marker's owner is the uid running the test, as
# root is on a unit; a second copy expects another uid, for a marker that
# belongs to someone else. Further stubs: systemd-run records its arguments;
# ss reports port 80 bound when asked to, and can hold the helper where it
# calls it (after the early checks) until the test releases it; flock is a
# small Python stand-in for util-linux flock(1) over the real flock(2), so
# two helper processes exclude each other as they do on a unit. The lock
# wait is shortened to 1 s in the copies.
#
# For set-timezone the copy's zoneinfo root (ZONEINFO_ROOT) is a directory in
# the work directory, and a timedatectl stub records its arguments, prints a
# given list for list-timezones, and can make set-timezone fail.
#
# Version: 0.3.1

set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HELPER="$(dirname "$HERE")/captua-system-helper"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/captua-system-helper-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

PASS=0
FAIL=0
CASE=""
ok()   { PASS=$((PASS + 1)); }
bad()  { FAIL=$((FAIL + 1)); echo "FAIL [$CASE] $1"; }

STUBS="$WORK/stubs"
mkdir -p "$STUBS"
cat > "$STUBS/systemctl" <<'STUB'
#!/bin/sh
# Records its arguments; FAKE_SYSTEMCTL_STATUS=<n> makes it exit with n.
# `is-active [--quiet] <unit>` answers 0 for a unit named in FAKE_ACTIVE
# (space-separated) and 3 for any other.
# A unit's state is the content of $FAKE_STATE_DIR/<unit> when that file
# exists ("error" makes the call fail with no output), else "active" for a
# unit named in FAKE_ACTIVE, else "inactive".
printf '%s\n' "$*" >> "$SYSTEMCTL_LOG"
if [ "$1" = is-active ]; then
    shift
    quiet=0
    [ "$1" = --quiet ] && { quiet=1; shift; }
    if [ -n "${FAKE_STATE_DIR:-}" ] && [ -f "$FAKE_STATE_DIR/$1" ]; then
        state="$(cat "$FAKE_STATE_DIR/$1")"
    else
        state=inactive
        case " ${FAKE_ACTIVE:-} " in *" $1 "*) state=active ;; esac
    fi
    [ "$state" = error ] && exit 1
    [ "$quiet" = 1 ] || echo "$state"
    [ "$state" = active ] || [ "$state" = reloading ]
    exit $?
fi
exit "${FAKE_SYSTEMCTL_STATUS:-0}"
STUB
cat > "$STUBS/systemd-run" <<'STUB'
#!/bin/sh
# Records its arguments; FAKE_SYSTEMD_RUN_STATUS=<n> makes it exit with n.
printf '%s\n' "$*" >> "$SYSTEMD_RUN_LOG"
exit "${FAKE_SYSTEMD_RUN_STATUS:-0}"
STUB
cat > "$STUBS/ss" <<'STUB'
#!/bin/sh
# Lists a listener on port 80 when FAKE_PORT80_BOUND=1, none otherwise.
# With FAKE_SS_HOLD=<dir>, it first creates <dir>/reached and waits (10 s at
# most) for <dir>/release.
if [ -n "${FAKE_SS_HOLD:-}" ]; then
    : > "$FAKE_SS_HOLD/reached"
    i=0
    while [ ! -e "$FAKE_SS_HOLD/release" ] && [ "$i" -lt 200 ]; do sleep 0.05; i=$((i + 1)); done
fi
[ "${FAKE_PORT80_BOUND:-0}" = 1 ] && echo "LISTEN 0 511 0.0.0.0:80 0.0.0.0:*"
exit 0
STUB
cat > "$STUBS/flock" <<'STUB'
#!/usr/bin/python3 -I
# flock(1) over flock(2): `flock [-n] [-w SECONDS] FD` and
# `flock [-n] [-w SECONDS] FILE CMD...`. Exit 1 when the lock is not had.
import fcntl, os, subprocess, sys, time
args = sys.argv[1:]
wait = None
while args and args[0].startswith("-"):
    a = args.pop(0)
    if a in ("-n", "--nonblock"):
        wait = 0.0
    elif a in ("-w", "--timeout"):
        wait = float(args.pop(0))
    else:
        sys.exit(64)
target = args.pop(0)
fd = int(target) if (target.isdigit() and not args) else os.open(target, os.O_RDONLY | os.O_CREAT, 0o644)
deadline = None if wait is None else time.monotonic() + wait
while True:
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        break
    except BlockingIOError:
        if deadline is not None and time.monotonic() >= deadline:
            sys.exit(1)
        time.sleep(0.02)
sys.exit(subprocess.call(args) if args else 0)
STUB
cat > "$STUBS/stat" <<'STUB'
#!/bin/sh
# The real stat, unless FAKE_STAT_TRANSLATED=1: then its file types come out
# translated, as under a Spanish locale with coreutils' messages installed.
if [ "${FAKE_STAT_TRANSLATED:-0}" = 1 ]; then
    /usr/bin/stat "$@" | sed -e 's/^directory/directorio/' -e 's/^symbolic link/enlace simbólico/'
    exit 0
fi
exec /usr/bin/stat "$@"
STUB
cat > "$STUBS/timedatectl" <<'STUB'
#!/bin/sh
# Records its arguments. `list-timezones` prints $FAKE_TZ_LIST (a file);
# FAKE_TIMEDATECTL_STATUS=<n> makes `set-timezone` fail with n and a message.
printf '%s\n' "$*" >> "$TIMEDATECTL_LOG"
case "$1" in
    list-timezones) cat "$FAKE_TZ_LIST"; exit "${FAKE_LIST_STATUS:-0}" ;;
    set-timezone)
        if [ "${FAKE_TIMEDATECTL_STATUS:-0}" -ne 0 ]; then
            echo "Failed to set time zone: Access denied" >&2
            exit "$FAKE_TIMEDATECTL_STATUS"
        fi
        exit 0 ;;
esac
exit 0
STUB
chmod +x "$STUBS"/*

# The update page's fixed paths, inside the work directory.
T_MARKER="$WORK/run/captua-update-page.wanted"
T_FLAG="$WORK/etc/captua/unresolved-deployment"
T_SRC="$WORK/share/captua-update-page"
T_RUN="$WORK/run/captua-update-page"
T_LOCK="$WORK/run/captua-update-page.lock"
# prepare-projects works under the mounts root, also inside the work
# directory, with no symlink on the way to it (the helper canonicalizes).
T_MOUNTS="$(cd "$WORK" && pwd -P)/mounts"
# set-timezone's zoneinfo root.
T_ZONEINFO="$WORK/zoneinfo"
mkdir -p "$WORK/run" "$WORK/etc/captua" "$T_SRC"
cp "$(dirname "$HERE")/update-page/index.html" "$(dirname "$HERE")/update-page/serve.py" "$T_SRC/"

make_copy() {   # make_copy <dest> <python3 path> <marker owner uid>
    sed -e "s#^PATH=/usr/sbin:/usr/bin:/sbin:/bin\$#PATH=$STUBS:/usr/sbin:/usr/bin:/sbin:/bin#" \
        -e "s#^readonly UPDATE_PAGE_MARKER=.*#readonly UPDATE_PAGE_MARKER=\"$T_MARKER\"#" \
        -e "s#^readonly UPDATE_PAGE_MARKER_UID=.*#readonly UPDATE_PAGE_MARKER_UID=\"$3\"#" \
        -e "s#^readonly UNRESOLVED_FLAG=.*#readonly UNRESOLVED_FLAG=\"$T_FLAG\"#" \
        -e "s#^readonly UPDATE_PAGE_SRC=.*#readonly UPDATE_PAGE_SRC=\"$T_SRC\"#" \
        -e "s#^readonly UPDATE_PAGE_RUN=.*#readonly UPDATE_PAGE_RUN=\"$T_RUN\"#" \
        -e "s#^readonly UPDATE_PAGE_PYTHON=.*#readonly UPDATE_PAGE_PYTHON=\"$2\"#" \
        -e "s#^readonly UPDATE_PAGE_LOCK=.*#readonly UPDATE_PAGE_LOCK=\"$T_LOCK\"#" \
        -e "s#^readonly UPDATE_PAGE_LOCK_WAIT=.*#readonly UPDATE_PAGE_LOCK_WAIT=1#" \
        -e "s#^readonly ZONEINFO_ROOT=.*#readonly ZONEINFO_ROOT=\"$T_ZONEINFO\"#" \
        -e "s#^readonly MOUNTS_ROOT=.*#readonly MOUNTS_ROOT=\"$T_MOUNTS\"#" \
        -e "/^[[:space:]]*mkdir \(-p -- \"\$canon\"\|-- \"\$PROJECTS_DIR_NEW\"\)/a\\
[ -z \"\${PREP_HOOK:-}\" ] || \"\$PREP_HOOK\"" \
        "$HELPER" > "$1"
    chmod +x "$1"
}
ME="$(id -u)"
COPY="$WORK/captua-system-helper"
make_copy "$COPY" /usr/bin/python3 "$ME"
NOPY_COPY="$WORK/captua-system-helper-nopython"
make_copy "$NOPY_COPY" "$WORK/no-such-python3" "$ME"
OTHER_COPY="$WORK/captua-system-helper-otheruid"
make_copy "$OTHER_COPY" /usr/bin/python3 "$((ME + 1))"
if grep -q "^readonly MOUNTS_ROOT=\"$T_MOUNTS\"\$" "$COPY"; then ok; else
    echo "FAIL [setup] the helper's MOUNTS_ROOT line was not found; prepare-projects would work under the real mounts root"
    exit 1
fi
if [ "$(grep -c '^\[ -z "\${PREP_HOOK:-}" \] || "\$PREP_HOOK"$' "$COPY")" = 1 ]; then ok; else
    echo "FAIL [setup] the PREP_HOOK line was not placed once after prepare-projects' mkdir"
    exit 1
fi
if grep -q "^PATH=$STUBS:" "$COPY"; then ok; else
    echo "FAIL [setup] the helper's PATH line was not found; the cases below would call the real systemctl"
    exit 1
fi
# Every fixed path of the update page must have been redirected. A helper
# that has the verbs but kept a real path would touch /run or /etc, so the
# update-page cases are then not run at all.
PAGE_CASES=1
setup_bad() {
    FAIL=$((FAIL + 1)); echo "FAIL [setup] $1"
    if grep -q 'update-page-start)' "$HELPER"; then PAGE_CASES=0; fi
}
for name in UPDATE_PAGE_MARKER UNRESOLVED_FLAG UPDATE_PAGE_SRC UPDATE_PAGE_RUN UPDATE_PAGE_PYTHON UPDATE_PAGE_LOCK; do
    # python3 stays the real one in COPY; NOPY_COPY shows the line was found.
    if grep -q "^readonly $name=\"$WORK" "$NOPY_COPY"; then ok; else
        setup_bad "the helper has no line 'readonly $name=...' to redirect"
    fi
done
if grep -q "^readonly UPDATE_PAGE_MARKER_UID=\"$ME\"\$" "$COPY"; then ok; else
    setup_bad "the helper has no line 'readonly UPDATE_PAGE_MARKER_UID=...' to redirect"
fi
# The set-timezone cases run only when the zoneinfo root was redirected, so
# that a missed line never has the cases read the real /usr/share/zoneinfo.
TZ_CASES=1
if grep -q "^readonly ZONEINFO_ROOT=\"$WORK" "$COPY"; then ok; else
    FAIL=$((FAIL + 1)); TZ_CASES=0
    echo "FAIL [setup] the helper has no line 'readonly ZONEINFO_ROOT=...' to redirect"
fi
if grep -q "^readonly UPDATE_PAGE_LOCK_WAIT=1\$" "$COPY"; then ok; else
    setup_bad "the helper has no line 'readonly UPDATE_PAGE_LOCK_WAIT=...' to shorten"
fi

SYSTEMCTL_LOG="$WORK/systemctl.log"
SYSTEMD_RUN_LOG="$WORK/systemd-run.log"
TIMEDATECTL_LOG="$WORK/timedatectl.log"
FAKE_TZ_LIST="$WORK/tz-list"
FAKE_STATE_DIR="$WORK/states"
mkdir -p "$FAKE_STATE_DIR"
OUT=""
STATUS=0
RUN_COPY="$COPY"
run() {   # run [VAR=value ...] -- [helper args...]
    local -a envs=()
    while [ $# -gt 0 ] && [ "$1" != "--" ]; do envs+=("$1"); shift; done
    [ "${1:-}" = "--" ] && shift
    rm -f "$SYSTEMCTL_LOG" "$SYSTEMD_RUN_LOG" "$TIMEDATECTL_LOG"
    OUT="$(env -i SYSTEMCTL_LOG="$SYSTEMCTL_LOG" SYSTEMD_RUN_LOG="$SYSTEMD_RUN_LOG" FAKE_STATE_DIR="$FAKE_STATE_DIR" \
        TIMEDATECTL_LOG="$TIMEDATECTL_LOG" FAKE_TZ_LIST="$FAKE_TZ_LIST" \
        ${envs[@]+"${envs[@]}"} /bin/bash "$RUN_COPY" "$@" 2>&1)"
    STATUS=$?
}
expect_status() { if [ "$STATUS" -eq "$1" ]; then ok; else bad "exit status $STATUS, wanted $1 (output: $OUT)"; fi; }
expect_out()    { case "$OUT" in *"$1"*) ok ;; *) bad "output lacks: $1 (output: $OUT)" ;; esac; }
expect_calls()  {   # expect_calls <exact systemctl argument line, or empty for none>
    local got=""
    [ -f "$SYSTEMCTL_LOG" ] && got="$(cat "$SYSTEMCTL_LOG")"
    if [ "$got" = "$1" ]; then ok; else bad "systemctl called with '$got', wanted '$1'"; fi
}

# ── restart-backend ─────────────────────────────────────────────────────────
case_() { CASE="$1"; }

case_ "restart-backend restarts captua without blocking, and nothing else"
run -- restart-backend
expect_status 0
expect_calls "--no-block restart captua"

case_ "restart-backend refuses an argument"
run -- restart-backend now
expect_status 1
expect_out "usage: restart-backend"
expect_calls ""

case_ "restart-backend refuses a unit name"
run -- restart-backend nginx
expect_status 1
expect_calls ""

case_ "restart-backend passes on systemctl's failure"
run FAKE_SYSTEMCTL_STATUS=5 -- restart-backend
expect_status 5
expect_calls "--no-block restart captua"

# ── The existing argument-less verbs keep their contract ────────────────────
case_ "reboot"
run -- reboot
expect_status 0
expect_calls "reboot"

case_ "reboot refuses an argument"
run -- reboot now
expect_status 1
expect_out "usage: reboot"
expect_calls ""

case_ "poweroff refuses an argument"
run -- poweroff now
expect_status 1
expect_calls ""

# ── Usage ───────────────────────────────────────────────────────────────────
case_ "--help lists restart-backend and exits 0"
run -- --help
expect_status 0
expect_out "restart-backend"
expect_out "usage: captua-system-helper <verb> [args...]"
expect_calls ""

case_ "no verb is a usage error"
run --
expect_status 1
expect_out "usage: captua-system-helper <verb> [args...]"

case_ "an unknown verb is refused"
run -- restart
expect_status 1
expect_out "unknown verb: restart"
expect_calls ""

# ── update-page-start / update-page-stop ───────────────────────────────────
expect_no_run()  { if [ ! -s "$SYSTEMD_RUN_LOG" ]; then ok; else bad "systemd-run was called: $(cat "$SYSTEMD_RUN_LOG")"; fi; }
expect_run_has() {   # expect_run_has <word> ...: each word is one argument of the systemd-run call
    local w got
    got=" $(cat "$SYSTEMD_RUN_LOG" 2>/dev/null) "
    [ -s "$SYSTEMD_RUN_LOG" ] || { bad "systemd-run was not called"; return; }
    for w in "$@"; do
        case "$got" in *" $w "*) ok ;; *) bad "systemd-run lacks '$w' (got:$got)" ;; esac
    done
}
expect_state()   {   # expect_state <updating|failed|none>
    local got="none"
    [ -f "$T_RUN/state.json" ] && got="$(cat "$T_RUN/state.json")"
    case "$1" in
        none) if [ "$got" = none ]; then ok; else bad "state.json exists: $got"; fi ;;
        *)    if [ "$got" = "{\"state\":\"$1\"}" ]; then ok; else bad "state.json is '$got', wanted state $1"; fi ;;
    esac
}
expect_page_copied() {
    if cmp -s "$T_SRC/index.html" "$T_RUN/index.html"; then ok; else bad "index.html was not copied into $T_RUN"; fi
}
reset_page() { rm -rf "$T_RUN" "$T_MARKER" "$WORK/elsewhere" "$FAKE_STATE_DIR"/*; rm -f "$T_FLAG"; }
wait_for() {   # wait_for <file> <tenths of a second>: true once it exists
    local i=0
    while [ ! -e "$1" ] && [ "$i" -lt "$2" ]; do sleep 0.1; i=$((i + 1)); done
    [ -e "$1" ]
}

if [ "$PAGE_CASES" -eq 1 ]; then

case_ "update-page-start with neither the marker nor the flag does nothing"
reset_page
run -- update-page-start
expect_status 0
expect_no_run
expect_state none
expect_calls ""
if [ "$OUT" = "" ]; then ok; else bad "printed '$OUT'; it must stay silent"; fi

case_ "update-page-start with the marker, owned as required, serves the page, state updating"
reset_page
: > "$T_MARKER"
run -- update-page-start
expect_status 0
expect_state updating
expect_page_copied
expect_run_has --unit=captua-update-page --collect --quiet \
    --property=DynamicUser=yes \
    --property=AmbientCapabilities=CAP_NET_BIND_SERVICE \
    --property=CapabilityBoundingSet=CAP_NET_BIND_SERVICE \
    --property=NoNewPrivileges=yes --property=ProtectSystem=strict \
    --property=ProtectHome=yes --property=PrivateDevices=yes \
    --property=MemoryMax=64M --property=TasksMax=48 \
    /usr/bin/python3 -I -B "$T_SRC/serve.py" --root "$T_RUN" --port 80

case_ "the page's unit has no tie to captua.service, no restart, and is not detached"
for w in Conflicts Before After BindsTo PartOf Requires Wants Restart --no-block; do
    case "$(cat "$SYSTEMD_RUN_LOG" 2>/dev/null)" in
        *"$w"*) bad "systemd-run has '$w'" ;;
        *) ok ;;
    esac
done

case_ "a marker owned by another user does nothing"
reset_page
: > "$T_MARKER"
RUN_COPY="$OTHER_COPY"
run -- update-page-start
RUN_COPY="$COPY"
expect_status 0
expect_no_run
expect_state none

case_ "a marker that is a symlink does nothing"
reset_page
mkdir -p "$WORK/elsewhere"; : > "$WORK/elsewhere/target"
ln -s "$WORK/elsewhere/target" "$T_MARKER"
run -- update-page-start
expect_status 0
expect_no_run
expect_state none

case_ "a marker that is a directory does nothing"
reset_page
mkdir -p "$T_MARKER"
run -- update-page-start
expect_status 0
expect_no_run
expect_state none

case_ "update-page-start with the unresolved flag serves the page, state failed"
reset_page
: > "$T_FLAG"
run -- update-page-start
expect_status 0
expect_state failed
expect_run_has --unit=captua-update-page

case_ "the unresolved flag wins over the marker: state failed"
reset_page
: > "$T_FLAG"
: > "$T_MARKER"
run -- update-page-start
expect_state failed

case_ "update-page-start starts the page only while captua is inactive or failed"
for st in inactive failed; do
    reset_page; : > "$T_MARKER"; echo "$st" > "$FAKE_STATE_DIR/captua.service"
    run -- update-page-start
    if [ -s "$SYSTEMD_RUN_LOG" ]; then ok; else bad "captua $st: the page was not started"; fi
done
for st in activating active deactivating reloading error; do
    reset_page; : > "$T_MARKER"; echo "$st" > "$FAKE_STATE_DIR/captua.service"
    run -- update-page-start
    expect_status 0
    if [ ! -s "$SYSTEMD_RUN_LOG" ]; then ok; else bad "captua $st: the page was started"; fi
done

case_ "update-page-start that cannot have the lock does nothing; update-page-stop stops the page anyway"
reset_page
: > "$T_MARKER"
HOLD="$WORK/holder"; rm -rf "$HOLD"; mkdir -p "$HOLD"
PATH="$STUBS:$PATH" /bin/bash -c 'exec 8>"$1"; flock 8 || exit 1; : > "$2/locked"
    i=0; while [ ! -e "$2/release" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done' \
    _ "$T_LOCK" "$HOLD" &
HOLDER=$!
if wait_for "$HOLD/locked" 50; then ok; else bad "the holder did not take the lock"; fi
run -- update-page-start
expect_status 0
expect_no_run
expect_state none
run -- update-page-stop
expect_status 0
expect_calls "stop captua-update-page.service"
: > "$HOLD/release"; wait "$HOLDER" 2>/dev/null

case_ "a start held after its checks, a stop and a start of captua meanwhile: the page is not started"
reset_page
: > "$T_MARKER"
HOLD="$WORK/hold"; rm -rf "$HOLD"; mkdir -p "$HOLD"
rm -f "$SYSTEMCTL_LOG" "$SYSTEMD_RUN_LOG"
env -i SYSTEMCTL_LOG="$SYSTEMCTL_LOG" SYSTEMD_RUN_LOG="$SYSTEMD_RUN_LOG" FAKE_STATE_DIR="$FAKE_STATE_DIR" \
    FAKE_SS_HOLD="$HOLD" /bin/bash "$COPY" update-page-start > "$WORK/start.out" 2>&1 &
START_PID=$!
if wait_for "$HOLD/reached" 50; then ok; else bad "the start never reached its port check"; fi
# The updater's stop, then systemd's start of captua: activating while its
# ExecStartPre's stop waits for the lock the held start has.
env -i SYSTEMCTL_LOG="$SYSTEMCTL_LOG" SYSTEMD_RUN_LOG="$SYSTEMD_RUN_LOG" FAKE_STATE_DIR="$FAKE_STATE_DIR" \
    /bin/bash "$COPY" update-page-stop > "$WORK/stop.out" 2>&1 &
STOP_PID=$!
echo activating > "$FAKE_STATE_DIR/captua.service"
sleep 0.3
if grep -qx 'stop captua-update-page.service' "$SYSTEMCTL_LOG" 2>/dev/null; then
    bad "the stop ran while the start held the lock"
else ok; fi
: > "$HOLD/release"
wait "$START_PID"; START_RC=$?
wait "$STOP_PID"; STOP_RC=$?
if [ "$START_RC" -eq 0 ] && [ "$STOP_RC" -eq 0 ]; then ok; else bad "start $START_RC, stop $STOP_RC"; fi
expect_no_run
if grep -qx 'stop captua-update-page.service' "$SYSTEMCTL_LOG"; then ok; else bad "the stop never ran: $(cat "$SYSTEMCTL_LOG")"; fi
if [ ! -e "$T_RUN" ]; then ok; else bad "the runtime copy remains"; fi

case_ "update-page-start when the page is already up rewrites the state and starts nothing"
reset_page
: > "$T_MARKER"
run -- update-page-start
expect_state updating
: > "$T_FLAG"
run FAKE_ACTIVE=captua-update-page.service -- update-page-start
expect_status 0
expect_no_run
expect_state failed

case_ "update-page-start while captua is running starts nothing"
reset_page
: > "$T_FLAG"
run FAKE_ACTIVE=captua.service -- update-page-start
expect_status 0
expect_no_run
expect_state none

case_ "update-page-start without python3 exits 0 with a log line"
reset_page
: > "$T_FLAG"
RUN_COPY="$NOPY_COPY"
run -- update-page-start
RUN_COPY="$COPY"
expect_status 0
expect_no_run
expect_out "python3"

case_ "update-page-start with port 80 already bound exits 0 with a log line"
reset_page
: > "$T_FLAG"
run FAKE_PORT80_BOUND=1 -- update-page-start
expect_status 0
expect_no_run
expect_out "port 80"

case_ "update-page-start without the installed page exits 0 with a log line"
reset_page
: > "$T_FLAG"
mv "$T_SRC" "$T_SRC.away"
run -- update-page-start
mv "$T_SRC.away" "$T_SRC"
expect_status 0
expect_no_run
expect_out "$T_SRC"

case_ "update-page-start refuses a symlinked page"
reset_page
: > "$T_FLAG"
mv "$T_SRC/index.html" "$WORK/index.real"
ln -s "$WORK/index.real" "$T_SRC/index.html"
run -- update-page-start
rm -f "$T_SRC/index.html"; mv "$WORK/index.real" "$T_SRC/index.html"
expect_status 0
expect_no_run

case_ "update-page-start exits 0 when systemd-run fails"
reset_page
: > "$T_FLAG"
run FAKE_SYSTEMD_RUN_STATUS=1 -- update-page-start
expect_status 0
expect_out "systemd-run"

case_ "update-page-stop when nothing runs exits 0"
reset_page
run FAKE_SYSTEMCTL_STATUS=5 -- update-page-stop
expect_status 0
expect_calls "stop captua-update-page.service"

case_ "update-page-stop stops the unit and removes the runtime copy"
reset_page
mkdir -p "$T_RUN"; : > "$T_RUN/index.html"
run -- update-page-stop
expect_status 0
expect_calls "stop captua-update-page.service"
if [ ! -e "$T_RUN" ]; then ok; else bad "$T_RUN was not removed"; fi

fi   # PAGE_CASES

case_ "update-page-start refuses an argument"
run -- update-page-start now
expect_status 1
expect_out "usage: update-page-start"
expect_no_run

case_ "update-page-stop refuses an argument"
run -- update-page-stop captua
expect_status 1
expect_out "usage: update-page-stop"
expect_calls ""

case_ "--help lists the update-page verbs"
run -- --help
expect_out "update-page-start"
expect_out "update-page-stop"

# ── prepare-projects ───────────────────────────────────────────────────────
# A drive's projects folder is named captua-projects or dtk-projects, never
# both. A drive with neither gets captua-projects; dtk-projects is accepted
# only where it exists. The copy's mounts root is $T_MOUNTS. The owner passed
# as sudo passes it is the uid running the test with a secondary group of
# its (ALT_GID), while every fixture is made with the primary group, so a
# handover shows as the group changing to ALT_GID, and a chown that should
# not have happened changes the recorded tree.
ME_GID="$(id -g)"
ALT_GID="$(id -G | tr ' ' '\n' | grep -vx "$ME_GID" | head -n 1)"
if [ -z "$ALT_GID" ]; then
    echo "FAIL [setup] the user running the tests has no secondary group; prepare-projects cases need one"
    exit 1
fi
DRIVE="$T_MOUNTS/sda1"
OUTSIDE="$WORK/outside"
VICTIM="$OUTSIDE/victim"
fresh_drive() { rm -rf "$T_MOUNTS" "$OUTSIDE"; mkdir -p "$DRIVE" "$OUTSIDE"; : > "$VICTIM"; }
tree_of() {
    (cd "$T_MOUNTS" && find . -exec stat -c '%n %u:%g %a %F' {} + | LC_ALL=C sort)
    (cd "$OUTSIDE" && find . -exec stat -c '%n %u:%g %a %F' {} + | LC_ALL=C sort)
}
prep() { run SUDO_UID="$ME" SUDO_GID="$ALT_GID" "${PREP_ENV[@]+"${PREP_ENV[@]}"}" -- prepare-projects "$@"; }
PREP_ENV=()
expect_dir()    { if [ -d "$1" ] && [ ! -L "$1" ]; then ok; else bad "no directory $1"; fi; }
expect_absent() { if [ ! -e "$1" ] && [ ! -L "$1" ]; then ok; else bad "$1 exists"; fi; }
expect_tree()   { local now; now="$(tree_of)"; if [ "$now" = "$1" ]; then ok; else bad "the tree changed: $now"; fi; }
expect_group()  {   # expect_group <path> <gid>, without following a symlink
    local g; g="$(stat -c %g -- "$1" 2>/dev/null)"
    if [ "$g" = "$2" ]; then ok; else bad "$1 has group '$g', wanted $2"; fi
}
HOOK="$WORK/prep-hook"

case_ "prepare-projects creates captua-projects on a drive with neither folder"
fresh_drive
prep "$DRIVE/captua-projects"
expect_status 0
expect_dir "$DRIVE/captua-projects"
expect_group "$DRIVE/captua-projects" "$ALT_GID"
expect_absent "$DRIVE/dtk-projects"

case_ "prepare-projects accepts an existing captua-projects"
fresh_drive; mkdir "$DRIVE/captua-projects"
prep "$DRIVE/captua-projects"
expect_status 0
expect_dir "$DRIVE/captua-projects"
expect_group "$DRIVE/captua-projects" "$ALT_GID"
expect_absent "$DRIVE/dtk-projects"

case_ "prepare-projects accepts an existing dtk-projects"
fresh_drive; mkdir "$DRIVE/dtk-projects"
prep "$DRIVE/dtk-projects"
expect_status 0
expect_dir "$DRIVE/dtk-projects"
expect_group "$DRIVE/dtk-projects" "$ALT_GID"
expect_absent "$DRIVE/captua-projects"

case_ "prepare-projects does not create dtk-projects on a drive with neither folder"
fresh_drive; BEFORE="$(tree_of)"
prep "$DRIVE/dtk-projects"
expect_status 1
expect_out "captua-projects"
expect_tree "$BEFORE"

case_ "prepare-projects does not create captua-projects beside a dtk-projects"
fresh_drive; mkdir "$DRIVE/dtk-projects"; BEFORE="$(tree_of)"
prep "$DRIVE/captua-projects"
expect_status 1
expect_out "dtk-projects"
expect_tree "$BEFORE"

for name in captua-projects dtk-projects; do
  case_ "prepare-projects $name refuses a drive that has both folders, and changes nothing"
  fresh_drive; mkdir "$DRIVE/captua-projects" "$DRIVE/dtk-projects"; BEFORE="$(tree_of)"
  prep "$DRIVE/$name"
  expect_status 1
  expect_out "both captua-projects and dtk-projects"
  expect_tree "$BEFORE"
done

case_ "prepare-projects refuses any other name"
fresh_drive; BEFORE="$(tree_of)"
prep "$DRIVE/projects"
expect_status 1
expect_out "projects dir must be named captua-projects or dtk-projects"
expect_tree "$BEFORE"

for name in captua-projects dtk-projects; do
  case_ "prepare-projects refuses a $name that is a symlink out of the mounts root"
  fresh_drive; ln -s "$OUTSIDE" "$DRIVE/$name"; BEFORE="$(tree_of)"
  prep "$DRIVE/$name"
  expect_status 1
  expect_out "not under"
  expect_tree "$BEFORE"

  case_ "prepare-projects refuses a $name that is a symlink to another directory on the drive"
  fresh_drive; mkdir "$DRIVE/other"; ln -s "$DRIVE/other" "$DRIVE/$name"; BEFORE="$(tree_of)"
  prep "$DRIVE/$name"
  expect_status 1
  expect_out "projects dir must be named"
  expect_tree "$BEFORE"
done

case_ "prepare-projects refuses a dtk-projects that is a symlink to the drive's captua-projects"
fresh_drive; mkdir "$DRIVE/captua-projects"; ln -s "$DRIVE/captua-projects" "$DRIVE/dtk-projects"; BEFORE="$(tree_of)"
prep "$DRIVE/dtk-projects"
expect_status 1
expect_out "both captua-projects and dtk-projects"
expect_tree "$BEFORE"

case_ "prepare-projects refuses when captua-projects is replaced by a symlink right after its mkdir, and chowns nothing"
fresh_drive
printf '#!/bin/sh\nrmdir "%s" && ln -s "%s" "%s"\n' "$DRIVE/captua-projects" "$VICTIM" "$DRIVE/captua-projects" > "$HOOK"; chmod +x "$HOOK"
PREP_ENV=(PREP_HOOK="$HOOK")
prep "$DRIVE/captua-projects"
PREP_ENV=()
expect_status 1
expect_group "$VICTIM" "$ME_GID"
if [ -L "$DRIVE/captua-projects" ]; then ok; else bad "the replacement symlink was not left in place"; fi
expect_group "$DRIVE/captua-projects" "$ME_GID"

case_ "prepare-projects removes its new captua-projects and refuses when dtk-projects appears right after the mkdir"
fresh_drive
printf '#!/bin/sh\nmkdir "%s"\n' "$DRIVE/dtk-projects" > "$HOOK"; chmod +x "$HOOK"
PREP_ENV=(PREP_HOOK="$HOOK")
prep "$DRIVE/captua-projects"
PREP_ENV=()
expect_status 1
expect_out "both captua-projects and dtk-projects"
expect_absent "$DRIVE/captua-projects"
expect_dir "$DRIVE/dtk-projects"
expect_group "$DRIVE/dtk-projects" "$ME_GID"

# Nothing in the helper depends on translated text: its own LC_ALL=C comes
# first, and the folder checks read no translated output even without it.
case_ "the helper's first command sets LC_ALL=C"
FIRST="$(grep -vE '^[[:space:]]*(#|$)' "$HELPER" | head -n 1)"
if [ "$FIRST" = "export LC_ALL=C" ]; then ok; else bad "first command is '$FIRST'"; fi

case_ "prepare-projects creates captua-projects when stat's file types are translated"
fresh_drive
PREP_ENV=(FAKE_STAT_TRANSLATED=1)
prep "$DRIVE/captua-projects"
PREP_ENV=()
expect_status 0
expect_dir "$DRIVE/captua-projects"
expect_group "$DRIVE/captua-projects" "$ALT_GID"

case_ "prepare-projects hands over an existing dtk-projects when stat's file types are translated"
fresh_drive; mkdir "$DRIVE/dtk-projects"
PREP_ENV=(FAKE_STAT_TRANSLATED=1)
prep "$DRIVE/dtk-projects"
PREP_ENV=()
expect_status 0
expect_group "$DRIVE/dtk-projects" "$ALT_GID"

case_ "prepare-projects still refuses a symlink swapped in after its mkdir when stat's file types are translated"
fresh_drive
printf '#!/bin/sh\nrmdir "%s" && ln -s "%s" "%s"\n' "$DRIVE/captua-projects" "$VICTIM" "$DRIVE/captua-projects" > "$HOOK"; chmod +x "$HOOK"
PREP_ENV=(PREP_HOOK="$HOOK" FAKE_STAT_TRANSLATED=1)
prep "$DRIVE/captua-projects"
PREP_ENV=()
expect_status 1
expect_group "$VICTIM" "$ME_GID"

case_ "--help names both projects folders"
run -- --help
expect_out "prepare-projects"
expect_out "captua-projects"

# ── set-timezone ────────────────────────────────────────────────────────────
# A fake zoneinfo root: two zones that timedatectl lists, a file it does not
# list, a directory, and a symlink that leaves the root. A symlink inside the
# root (as Debian's zoneinfo has) is accepted.
mkdir -p "$T_ZONEINFO/America" "$T_ZONEINFO/Etc" "$WORK/outside"
: > "$T_ZONEINFO/America/Bogota"
: > "$T_ZONEINFO/Etc/UTC"
: > "$T_ZONEINFO/Unlisted"
# A zone file whose name is only a substring of a listed zone (America/Bogota).
: > "$T_ZONEINFO/Bogota"
: > "$WORK/outside/zone"
ln -s "$WORK/outside/zone" "$T_ZONEINFO/America/Escape"
ln -s "$T_ZONEINFO/Etc/UTC" "$T_ZONEINFO/UTC"
printf '%s\n' America/Bogota America/Escape Etc/UTC UTC America > "$FAKE_TZ_LIST"
expect_tz_calls() {   # expect_tz_calls <exact timedatectl argument lines, or empty for none>
    local got=""
    [ -f "$TIMEDATECTL_LOG" ] && got="$(cat "$TIMEDATECTL_LOG")"
    if [ "$got" = "$1" ]; then ok; else bad "timedatectl called with '$got', wanted '$1'"; fi
}
expect_no_set() {
    if grep -q '^set-timezone' "$TIMEDATECTL_LOG" 2>/dev/null; then
        bad "timedatectl set-timezone was called: $(cat "$TIMEDATECTL_LOG")"
    else ok; fi
}

if [ "$TZ_CASES" -eq 1 ]; then

case_ "set-timezone sets a listed zone"
run -- set-timezone America/Bogota
expect_status 0
expect_tz_calls "list-timezones
set-timezone America/Bogota"

case_ "set-timezone accepts a zone that is a symlink inside the root"
run -- set-timezone UTC
expect_status 0
expect_tz_calls "list-timezones
set-timezone UTC"

case_ "set-timezone with no argument is refused"
run -- set-timezone
expect_status 1
expect_out "usage: set-timezone <zone>"
expect_tz_calls ""

case_ "set-timezone with two arguments is refused"
run -- set-timezone America/Bogota Etc/UTC
expect_status 1
expect_out "usage: set-timezone <zone>"
expect_tz_calls ""

for z in 'America/Bogota;id' 'America Bogota' '/America/Bogota' 'America/' 'America//Bogota' \
         'Am$erica' '' "$(printf 'America/Bogota\nEtc/UTC')"; do
    case_ "set-timezone refuses bad characters: '$z'"
    run -- set-timezone "$z"
    expect_status 1
    expect_no_set
done

for z in '..' '../etc/passwd' 'America/../Etc/UTC' 'America/..'; do
    case_ "set-timezone refuses a .. component: '$z'"
    run -- set-timezone "$z"
    expect_status 1
    expect_no_set
done

case_ "set-timezone refuses a symlink that leaves the zoneinfo root"
run -- set-timezone America/Escape
expect_status 1
expect_out "America/Escape"
expect_no_set

case_ "set-timezone refuses a directory"
run -- set-timezone America
expect_status 1
expect_no_set

case_ "set-timezone refuses a name that has no file"
run -- set-timezone Mars/Olympus
expect_status 1
expect_no_set

case_ "set-timezone refuses a zone that timedatectl does not list"
run -- set-timezone Unlisted
expect_status 1
expect_out "Unlisted"
expect_no_set

case_ "set-timezone matches the list exactly, not as a substring"
run -- set-timezone Bogota
expect_status 1
expect_out "Bogota"
expect_no_set

case_ "set-timezone refuses when list-timezones fails"
run FAKE_LIST_STATUS=1 -- set-timezone America/Bogota
expect_status 1
expect_no_set

case_ "set-timezone passes on timedatectl's failure and its message"
run FAKE_TIMEDATECTL_STATUS=4 -- set-timezone America/Bogota
expect_status 4
expect_out "Failed to set time zone"

fi   # TZ_CASES

case_ "--help lists set-timezone"
run -- --help
expect_out "set-timezone <zone>"

# ── Who installs the helper ────────────────────────────────────────────────
# setup.sh and install-service.sh install it on a new unit. update.sh
# reinstalls it, so a unit already in the field receives new verbs.
SCRIPTS="$(dirname "$HERE")"
CALL_RE='^[[:space:]]*"\$SCRIPT_DIR/install-system-helper\.sh"$'
for f in setup.sh install-service.sh update.sh; do
  case_ "$f calls install-system-helper.sh, bare"
  if grep -E "$CALL_RE" "$SCRIPTS/$f" >/dev/null 2>&1; then
    ok
  else
    bad "$f has no bare, uncommented call to install-system-helper.sh"
  fi
done

case_ "update.sh reinstalls the helper before it stops the service"
CALL_LINE="$(grep -nE "$CALL_RE" "$SCRIPTS/update.sh" | head -n 1 | cut -d: -f1)"
STOP_LINE="$(grep -nE '^[[:space:]]*SERVICE_STOPPED=1' "$SCRIPTS/update.sh" | head -n 1 | cut -d: -f1)"
if [ -n "$CALL_LINE" ] && [ -n "$STOP_LINE" ] && [ "$CALL_LINE" -lt "$STOP_LINE" ]; then
  ok
else
  bad "update.sh call line '$CALL_LINE' is not before the first SERVICE_STOPPED=1 '$STOP_LINE'"
fi

echo ""
echo "captua-system-helper tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
