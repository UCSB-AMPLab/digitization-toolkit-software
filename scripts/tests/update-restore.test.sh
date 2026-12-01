#!/bin/bash
# Tests for what scripts/update.sh does when an update fails: it must put the
# previous version back (code, frontend image, pixi environment, and the
# database if a migration began), start that version, and say the unit is
# online only when the backend answers /health.
#
#   bash scripts/tests/update-restore.test.sh
#
# update.sh is run whole, against a real git checkout built in a temporary
# directory: one repository with backend/ and frontend/ as folders, a
# deployed commit A and a newer commit B on the remote. The script under test is
# committed into that fixture with /var/lib/captua pointed at a temporary state
# directory. Everything else it calls is a fake, first on PATH:
#
#   sudo       drops `-u <user>` and runs the command as the current user;
#              a command named pixi goes to the fake below.
#   systemctl  keeps the captua unit's state in a file. `start captua` records the
#              VERSION file of the checkout it started (A or B), brings the
#              db up and recreates the frontend container from the current tag.
#   docker     keeps tags, the frontend container's image and whether db is
#              running in files. `compose build frontend` points the tag at a
#              new image id; `exec ... psql` saves what it is fed.
#   pixi       records each call with the lock it saw; `run db-upgrade` marks
#              the database migrated.
#   curl       answers /health when the unit is active and the version
#              started is one the case calls healthy.
#   chown, sleep, ss   do nothing (ss reports the db port listening).
#   sync       records the call as "fake sync".
#   captua-system-helper  (the update page's verbs) records each call; systemctl
#              also logs "page-marker present" after any call made while
#              update.sh's or rollback-update.sh's update-page marker exists,
#              and "nginx-page present" while nginx's copy of the page does.
#   install    GNU-style install -D, which macOS lacks.
#   pgrep      finds no backend process, unless a case says one is stuck.
#
# Each case states the failure it injects, through the fakes or through
# update.sh's test-only CAPTUA_UPDATE_FAIL_AT. FAKE_PRE, evaluated once the
# case's state directory is laid out, can put something in the way of a write
# (a directory at <file>.tmp, where the durable write creates its temporary
# file). With CAPTUA_TEST_DURABLE_LOG set to the case's log, each durable write
# is logged among the fakes' calls.
#
# Version: 0.4.0

set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(dirname "$HERE")"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/update-restore-test.XXXXXX")"
trap '[ -n "${KEEP_WORK:-}" ] || rm -rf "$WORK"' EXIT

PASS=0
FAIL=0
CASE=""
ok()   { PASS=$((PASS + 1)); echo "  ok    $CASE: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL  $CASE: $1"; }

OLD_IMG="sha256:$(printf 'a%.0s' $(seq 1 64))"
NEW_IMG="sha256:$(printf 'b%.0s' $(seq 1 64))"

# ── Git, isolated from the user's configuration ─────────────────────────────
export GIT_CONFIG_GLOBAL="$WORK/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
cat > "$GIT_CONFIG_GLOBAL" <<EOF
[user]
    name = Test
    email = test@example.invalid
[protocol "file"]
    allow = always
[init]
    defaultBranch = dev
[advice]
    detachedHead = false
EOF
g() { git "$@" >/dev/null 2>&1; }

# ── Fakes ───────────────────────────────────────────────────────────────────
FAKEBIN="$WORK/fakebin"
mkdir -p "$FAKEBIN"

cat > "$FAKEBIN/sudo" <<'EOF'
#!/bin/bash
[ "$1" = "-u" ] && shift 2
[ "$1" = "-n" ] && shift
vars=()
if [ "$1" = "env" ]; then
    shift
    while [[ "$1" == *=* ]]; do vars+=("$1"); shift; done
fi
cmd="$1"; shift
[ "$(basename "$cmd")" = pixi ] && cmd="$FAKEBIN/pixi"
exec env "${vars[@]}" "$cmd" "$@"
EOF

# pkill: records the call; no kiosk is running (exit 1), unless FAKE_KIOSK.
printf '#!/bin/sh\necho "pkill $*" >> "$CASE_DIR/log"\n[ -n "${FAKE_KIOSK:-}" ]\n' > "$FAKEBIN/pkill"
for f in chown sleep; do
    printf '#!/bin/sh\nexit 0\n' > "$FAKEBIN/$f"
done
printf '#!/bin/sh\necho "LISTEN 0 4096 127.0.0.1:5432 0.0.0.0:*"\n' > "$FAKEBIN/ss"
printf '#!/bin/sh\necho "fake sync" >> "$CASE_DIR/log"\n' > "$FAKEBIN/sync"
# flock -n <fd>, as util-linux has it (macOS has none): a BSD flock on the
# caller's inherited descriptor, which outlives this process because the
# caller keeps the descriptor open.
cat > "$FAKEBIN/flock" <<'EOF'
#!/usr/bin/perl
use Fcntl qw(:flock);
my $fd = $ARGV[-1];
open(my $fh, "+<&=", $fd) or exit 2;
exit(flock($fh, LOCK_EX | LOCK_NB) ? 0 : 1);
EOF
# GNU install -D <src> <dest> (step 0b's copy of a modified file); BSD install
# on macOS has no -D.
printf '#!/bin/sh\n[ "$1" = -D ] && shift\nmkdir -p "$(dirname "$2")" && cp "$1" "$2"\n' > "$FAKEBIN/install"

cat > "$FAKEBIN/systemctl" <<'EOF'
#!/bin/bash
echo "systemctl $*" >> "$CASE_DIR/log"
[ ! -e "$CAPTUA_TEST_STATE/captua-update-page.wanted" ] || echo "page-marker present" >> "$CASE_DIR/log"
[ ! -e "$CAPTUA_TEST_STATE/captua-nginx-page/index.html" ] || echo "nginx-page present" >> "$CASE_DIR/log"
S="$CASE_DIR/sys"
case "$1" in
    is-active) [ -f "$S/active" ] ;;
    show)
        case "$*" in
            *ActiveState*) if [ -f "$S/active" ]; then echo active; else echo inactive; fi ;;
            *MainPID*) if [ -f "$S/active" ]; then echo 4242; else echo 0; fi ;;
        esac
        exit 0 ;;
    stop)
        # The old version serves until here: a write it accepted after the
        # trial dump must survive a restore.
        if [ -f "$S/active" ] && [ -n "${FAKE_WRITE_BEFORE_STOP:-}" ] && [ ! -f "$S/wrote" ]; then
            echo "row written at $(date +%s) before the stop" >> "$CASE_DIR/db_rows"
            touch "$S/wrote"
        fi
        if [ -n "${FAKE_DIRTY_ON_STOP:-}" ] && [ ! -f "$CASE_DIR/dirtied" ]; then
            echo "hand edit" >> "$PROJECT_ROOT/README"; touch "$CASE_DIR/dirtied"
        fi
        rm -f "$S/active"; exit 0 ;;
    start)
        # The drop-in's ConditionPathExists=!<flag>: systemd skips the start.
        if [ -f "$CAPTUA_TEST_STATE/systemd/captua.service.d/unresolved.conf" ] \
           && [ -e "$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment" ]; then
            echo "condition failed: start skipped" >> "$CASE_DIR/log"
            exit 0
        fi
        echo "$(date +%s) Started captua.service - Digitization Toolkit." >> "$CASE_DIR/journal"
        cat "$PROJECT_ROOT/VERSION" >> "$S/started"
        touch "$S/active" "$CASE_DIR/docker/db_running"
        cp "$CASE_DIR/docker/tag_captua-frontend_latest" "$CASE_DIR/docker/frontend_container"
        exit 0 ;;
    *) exit 0 ;;
esac
EOF

cat > "$FAKEBIN/curl" <<'EOF'
#!/bin/bash
echo "curl $*" >> "$CASE_DIR/log"
# FAKE_KILL_ON_HEALTH: a power cut while update.sh waits for B's /health.
if [ -n "${FAKE_KILL_ON_HEALTH:-}" ] && grep -qx B "$CASE_DIR/sys/started" 2>/dev/null; then
    kill -KILL "$PPID"; exit 7
fi
S="$CASE_DIR/sys"
[ -f "$S/active" ] || exit 7
last="$(tail -n 1 "$S/started" 2>/dev/null)"
case " ${FAKE_HEALTHY_VERSIONS:-A B} " in
    *" $last "*) echo '{"status":"ok"}' ;;
    *) exit 22 ;;
esac
EOF

cat > "$FAKEBIN/pixi" <<'EOF'
#!/bin/bash
lock="$(cat pixi.lock 2>/dev/null)"
echo "pixi $* lock=$lock" >> "$CASE_DIR/log"
case "$1" in
    --version) echo "pixi 0.0.0" ;;
    install)
        [ -z "${FAKE_SLOW_INSTALL:-}" ] || perl -e 'select(undef,undef,undef,2)'
        if [ -n "${FAKE_PIXI_FAIL_LOCK:-}" ] && [ "$lock" = "$FAKE_PIXI_FAIL_LOCK" ]; then
            echo "pixi: cannot reach the registry" >&2; exit 1
        fi
        echo "$lock" > "$CASE_DIR/pixi_env"
        if [ -n "${FAKE_STAGE_ON_INSTALL:-}" ] && [ ! -f "$CASE_DIR/staged" ]; then
            echo "staged edit" >> "$PROJECT_ROOT/backend/pixi.lock"
            git -C "$PROJECT_ROOT" add backend/pixi.lock >/dev/null 2>&1
            touch "$CASE_DIR/staged"
        fi
        if [ -n "${FAKE_DIRTY_ON_PIXI_INSTALL:-}" ] && [ ! -f "$CASE_DIR/dirtied" ]; then
            echo "hand edit" >> "$PROJECT_ROOT/README"; touch "$CASE_DIR/dirtied"
        fi ;;
    run)
        if [ "$2" = alembic ] && [ "$3" = heads ]; then
            echo "${FAKE_ALEMBIC_HEAD:-rev-B} (head)"
        fi
        if [ "$2" = db-upgrade ]; then
            [ -z "${FAKE_KILL_ON_MIGRATE:-}" ] || { kill-update KILL "$PPID"; sleep 1; }
            echo migrated > "$CASE_DIR/db_state"
            [ -z "${FAKE_HUP_ON_MIGRATE:-}" ] || kill-update HUP "$PPID"
            if [ -n "${FAKE_BLOCK_GUARD_ON_MIGRATE:-}" ]; then
                # A file where the drop-in's directory goes: from here the
                # start guard cannot be installed.
                rm -rf "$CAPTUA_TEST_STATE/systemd/captua.service.d"; : > "$CAPTUA_TEST_STATE/systemd/captua.service.d"
            fi
            if [ -n "${FAKE_LOCK_INDEX_ON_MIGRATE:-}" ]; then
                touch "$PROJECT_ROOT/.git/index.lock"
            fi
            if [ -n "${FAKE_DIRTY_ON_MIGRATE:-}" ]; then
                echo "hand edit" >> "$PROJECT_ROOT/README"
            fi
            [ -z "${FAKE_MIGRATE_FAIL:-}" ] || { echo "alembic: boom" >&2; exit 1; }
        fi ;;
esac
exit 0
EOF

cat > "$FAKEBIN/docker" <<'EOF'
#!/bin/bash
D="$CASE_DIR/docker"
echo "docker $*" >> "$CASE_DIR/log"
norm() {  # name -> file key; ids pass through
    case "$1" in sha256:*) echo "$1"; return ;; esac
    local n="$1"
    case "${n##*/}" in *:*) ;; *) n="$n:latest" ;; esac
    echo "tag_$(echo "$n" | tr ':/' '__')"
}
resolve() {  # name or id -> id
    case "$1" in sha256:*) [ -f "$D/known_$1" ] && echo "$1"; return ;; esac
    cat "$D/$(norm "$1")" 2>/dev/null
}
if [ "$1" = compose ]; then
    shift
    while [ "$1" = "-f" ]; do shift 2; done
    sub="$1"; shift
    case "$sub" in
        config)
            # FAKE_NO_CONFIG_IMAGES: a Compose that gives no implicit name for
            # the build-only frontend; FAKE_NO_PROJECT_NAME: no name: line.
            if [ "${1:-}" = "--images" ]; then
                [ -n "${FAKE_NO_CONFIG_IMAGES:-}" ] || echo "captua-frontend"
            else
                [ -n "${FAKE_NO_PROJECT_NAME:-}" ] || echo "name: captua"
            fi ;;
        ps)
            case "$*" in
                *"--services --status running"*) [ -f "$D/db_running" ] && echo db; [ -f "$D/frontend_container" ] && echo frontend ;;
                *"-q frontend"*) [ -f "$D/frontend_container" ] && echo cid-frontend ;;
            esac
            exit 0 ;;
        build)
            [ -z "${FAKE_BUILD_FAIL:-}" ] || { echo "npm ERR! network" >&2; exit 1; }
            echo "$NEW_IMG" > "$D/tag_captua-frontend_latest"; touch "$D/known_$NEW_IMG" ;;
        up) touch "$D/db_running" ;;
        down) rm -f "$D/db_running" "$D/frontend_container" ;;
        stop) rm -f "$D/db_running" ;;
        exec)
            [ "$1" = "-T" ] && shift
            shift   # service
            case "$1" in
                pg_isready) [ -z "${FAKE_DB_UNREACHABLE:-}" ] || exit 2; exit 0 ;;
                pg_dump)
                    n=$(( $(cat "$CASE_DIR/dumps" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$CASE_DIR/dumps"
                    if [ -n "${FAKE_DUMP_FAIL_AT:-}" ] && [ "$n" = "$FAKE_DUMP_FAIL_AT" ]; then
                        echo "pg_dump: error" >&2; exit 1
                    fi
                    echo "-- dump $n of the database at schema A"
                    cat "$CASE_DIR/db_rows" 2>/dev/null
                    # The tables the stem guard reads, in pg_dump's order. Rows
                    # may name @STATE@ for the case's state directory.
                    rows() { [ -z "$1" ] || printf '%b\n' "$1" | sed "s#@STATE@#$CAPTUA_TEST_STATE#g"; }
                    printf 'COPY public.collections (id, name, description, filename_stem, created_at) FROM stdin;\n'
                    rows "${FAKE_DUMP_COLLECTIONS:-}"
                    printf '\\.\n'
                    if [ -z "${FAKE_DUMP_NO_IMAGES:-}" ]; then
                        if [ -n "${FAKE_DUMP_OLD_IMAGES_SCHEMA:-}" ]; then
                            printf 'COPY public.record_images (id, record_id, filename, file_path, format) FROM stdin;\n'
                        else
                            printf 'COPY public.record_images (id, record_id, filename, file_path, format, is_current, master_freed_at, master_freed_bytes) FROM stdin;\n'
                        fi
                        rows "${FAKE_DUMP_RECORD_IMAGES:-}"
                        printf '\\.\n'
                    fi
                    printf 'COPY public.records (id, title, collection_id, capture_mode) FROM stdin;\n'
                    rows "${FAKE_DUMP_RECORDS:-}"
                    printf '\\.\n'
                    seq 1 300 ;;
                psql)
                    case "$*" in *alembic_version*) echo "${FAKE_DB_REV:-rev-B}"; exit 0 ;; esac
                    case "$*" in
                        *"FROM pg_database WHERE datname"*)
                            [ -z "${FAKE_DB_UNREACHABLE:-}" ] || { echo "psql: could not connect" >&2; exit 2; }
                            [ -n "${FAKE_DB_ABSENT:-}" ] || echo 1
                            exit 0 ;;
                        *"information_schema.columns"*)
                            [ -z "${FAKE_DB_UNREACHABLE:-}" ] || { echo "psql: could not connect" >&2; exit 2; }
                            [ -n "${FAKE_NO_STEM_COLUMN:-}" ] || echo 1
                            exit 0 ;;
                        *to_regclass*)
                            [ -z "${FAKE_DB_UNREACHABLE:-}" ] || { echo "psql: could not connect" >&2; exit 2; }
                            [ -z "${FAKE_DB_ABSENT:-}" ] || { echo "psql: database does not exist" >&2; exit 2; }
                            [ -n "${FAKE_NO_COLLECTIONS_TABLE:-}" ] || echo "collections"
                            exit 0 ;;
                        *"filename_stem IS NOT NULL"*)
                            [ -z "${FAKE_DB_UNREACHABLE:-}" ] || { echo "psql: could not connect" >&2; exit 2; }
                            [ -z "${FAKE_NO_STEM_COLUMN:-}" ] || { echo "psql: column \"filename_stem\" does not exist" >&2; exit 1; }
                            [ -z "${FAKE_DB_ABSENT:-}" ] || { echo "psql: database does not exist" >&2; exit 2; }
                            [ -z "${FAKE_STEMMED:-}" ] || printf '%b\n' "$FAKE_STEMMED"
                            exit 0 ;;
                    esac
                    case "$*" in *"DROP DATABASE"*)
                        echo "psql DROP" >> "$CASE_DIR/log"
                        [ -z "${FAKE_KILL_ON_DROP:-}" ] || { kill-update KILL "$PPID"; sleep 1; } ;;
                    esac
                    if [ -t 0 ]; then :; else
                        input="$(cat)"
                        if [ -n "$input" ]; then
                            # The load runs in a subshell of update.sh.
                            [ -z "${FAKE_HUP_DURING_RESTORE:-}" ] || kill-update HUP "$(ps -o ppid= -p "$PPID" | tr -d ' ')"
                            [ -z "${FAKE_RESTORE_FAIL:-}" ] || exit 3
                            printf '%s\n' "$input" > "$CASE_DIR/restored.sql"
                            echo restored > "$CASE_DIR/db_state"
                        fi
                    fi ;;
            esac ;;
    esac
    exit 0
fi
case "$1" in
    tag)
        if [ -n "${FAKE_RETAG_FAIL:-}" ] && [ "$3" = captua-frontend ]; then exit 1; fi
        id="$(resolve "$2")"; [ -n "$id" ] || exit 1
        echo "$id" > "$D/$(norm "$3")" ;;
    image)
        case "$2" in
            inspect) id="$(resolve "${!#}")"; [ -n "$id" ] && echo "$id" || exit 1 ;;
            ls) for f in "$D"/tag_captua-frontend_*; do [ -e "$f" ] && echo "${f##*/tag_captua-frontend_}"; done ;;
            rm) rm -f "$D/$(norm "$3")" ;;
        esac ;;
    container)
        [ -f "$D/frontend_container" ] || exit 1
        case "$*" in
            *Config.Image*) [ -z "${FAKE_NO_CONTAINER_NAME:-}" ] || exit 1; echo "captua-frontend" ;;
            *) cat "$D/frontend_container" ;;
        esac ;;
    ps) exit 0 ;;
    network) exit 1 ;;
esac
exit 0
EOF
cat > "$FAKEBIN/journalctl" <<'EOF2'
#!/bin/sh
# Lines are "<epoch> <message>"; --since @<epoch> is honoured.
since=0
while [ $# -gt 0 ]; do
    case "$1" in --since) since="${2#@}"; shift ;; esac
    shift
done
awk -v s="$since" '$1 >= s' "$CASE_DIR/journal" 2>/dev/null
exit 0
EOF2
# kill-update <signal> <pid>: signal the running update.sh, which the
# caller names by its parent chain (pgrep is a fake).
cat > "$FAKEBIN/kill-update" <<'EOF2'
#!/bin/sh
kill "-$1" "$2" 2>/dev/null
EOF2
cat > "$FAKEBIN/pgrep" <<'EOF2'
#!/bin/sh
# FAKE_PGREP_STUCK: a backend survives every stop. FAKE_PGREP_STUCK_AFTER_B:
# only once B has been started. FAKE_PGREP_STUCK_AFTER_MIGRATE: once the
# database is migrated.
[ -n "${FAKE_PGREP_STUCK:-}" ] && { echo 4243; exit 0; }
if [ -n "${FAKE_PGREP_STUCK_AFTER_MIGRATE:-}" ] && grep -qx migrated "$CASE_DIR/db_state" 2>/dev/null; then
    echo 4243; exit 0
fi
if [ -n "${FAKE_PGREP_STUCK_AFTER_B:-}" ] && grep -qx B "$CASE_DIR/sys/started" 2>/dev/null; then
    echo 4243; exit 0
fi
exit 1
EOF2
# git: the real one; each fetch and merge is logged, so a case can count the
# pulls.
REAL_GIT="$(command -v git)"; export REAL_GIT
cat > "$FAKEBIN/git" <<'EOF2'
#!/bin/bash
a=("$@")
[ "${a[0]:-}" = -C ] && a=("${a[@]:2}")
case "${a[0]:-}" in
    fetch|merge) [ -z "${CASE_DIR:-}" ] || echo "git ${a[*]}" >> "$CASE_DIR/log" ;;
esac
exec "$REAL_GIT" "$@"
EOF2
chmod +x "$FAKEBIN"/*
export FAKEBIN OLD_IMG NEW_IMG

# ── Fixture: one repository, deployed A, remote at B ───────────────────────
UP="$WORK/up"
mkdir -p "$UP/super/backend" "$UP/super/frontend"
echo "lock-A" > "$UP/super/backend/pixi.lock"
echo "fe-A" > "$UP/super/frontend/app"

STATE_DIR_T="$WORK/STATE"   # stand-in for /var/lib/captua, per case (see run_case)
git init -q "$UP/super"
mkdir -p "$UP/super/scripts"
# /var/lib/captua, /etc/captua and /etc/systemd/system all point into the case's
# state directory.
TESTPATHS='s#/var/lib/captua#$CAPTUA_TEST_STATE#g; s#/etc/captua#$CAPTUA_TEST_STATE/etc-captua#g; s#/etc/systemd/system#$CAPTUA_TEST_STATE/systemd#g; s#/run/captua-update.lock#$CAPTUA_TEST_STATE/captua-update.lock#g; s#/run/dtk-update.lock#$CAPTUA_TEST_STATE/dtk-update.lock#g; s#/run/captua-update-page.wanted#$CAPTUA_TEST_STATE/captua-update-page.wanted#g; s#/run/captua-nginx-page#$CAPTUA_TEST_STATE/captua-nginx-page#g'
# The installed update page, which update.sh and rollback-update.sh copy for nginx.
mkdir -p "$WORK/page-src"; cp "$SCRIPTS/update-page/index.html" "$WORK/page-src/"
TESTPATHS="$TESTPATHS; s#/usr/local/share/captua-update-page#$WORK/page-src#g"
# The update page's helper: a fake that records each call.
TESTPATHS="$TESTPATHS; s#/usr/local/bin/captua-system-helper#$FAKEBIN/captua-system-helper#g"
printf '#!/bin/sh\necho "helper $*" >> "$CASE_DIR/log"\nexit 0\n' > "$FAKEBIN/captua-system-helper"
chmod +x "$FAKEBIN/captua-system-helper"
sed "$TESTPATHS" "$SCRIPTS/update.sh" > "$UP/super/scripts/update.sh"
sed "$TESTPATHS" "$SCRIPTS/captua-rename.sh" > "$UP/super/scripts/captua-rename.sh"
sed "$TESTPATHS" "$SCRIPTS/rollback-update.sh" > "$UP/super/scripts/rollback-update.sh"
cp "$SCRIPTS/captua-env.sh" "$UP/super/scripts/captua-env.sh"
# captua-names.sh with its new names through the same paths, and its old
# names (but the old update lock) under the case's state directory, where
# none exists, so the rename phase finds nothing to do.
sed "s/'/\"/g; /|\/run\/dtk-update.lock|/!s#^\(    \"[a-z-]*|\)/#\1@OLD@#; $TESTPATHS; s#@OLD@#\$CAPTUA_TEST_STATE/old-names/#" "$SCRIPTS/captua-names.sh" > "$UP/super/scripts/captua-names.sh"
printf '#!/bin/sh\nexit 0\n' > "$UP/super/scripts/provision-chdk-usb.sh"
printf '#!/bin/sh\nexit 0\n' > "$UP/super/scripts/provision-rclone.sh"
printf '#!/bin/sh\nexit 0\n' > "$UP/super/scripts/install-network-permissions.sh"
printf '#!/bin/sh\nexit 0\n' > "$UP/super/scripts/install-system-helper.sh"
printf '#!/bin/sh\nexit 0\n' > "$UP/super/scripts/provision-clock.sh"
# Records its calls. The switch writes what the real one writes inside the
# unit's reach: HOST_IP in the checkout's .env (when there is one) and the
# record in /etc/captua, both places a restore or rollback works in, so a
# restore that put either back would show.
# FAKE_SWITCH_FAIL: the switch exits 1, as it would not under --advisory.
cat > "$UP/super/scripts/provision-hostname.sh" <<'EOF'
#!/bin/sh
echo "provision-hostname $*" >> "$CASE_DIR/log"
case " $* " in
    *" --switch "*)
        [ -z "${FAKE_SWITCH_FAIL:-}" ] || exit 1
        if [ -f "$PROJECT_ROOT/.env" ]; then
            sed 's/^HOST_IP=.*/HOST_IP=captua.local/' "$PROJECT_ROOT/.env" > "$PROJECT_ROOT/.env.new" \
                && mv "$PROJECT_ROOT/.env.new" "$PROJECT_ROOT/.env"
        fi
        mkdir -p "$CAPTUA_TEST_STATE/etc-captua"
        printf 'state=done\nfrom=digitool\nto=captua\n' > "$CAPTUA_TEST_STATE/etc-captua/hostname-switch" ;;
esac
exit 0
EOF
chmod +x "$UP/super/scripts/"*.sh
echo "services: {}" > "$UP/super/docker-compose.yml"
echo "services: {}" > "$UP/super/docker-compose.pi.yml"
echo "readme" > "$UP/super/README"
echo "A" > "$UP/super/VERSION"
g -C "$UP/super" add -A; g -C "$UP/super" commit -m A
SHA_A="$(git -C "$UP/super" rev-parse HEAD)"

echo "lock-B" > "$UP/super/backend/pixi.lock"
echo "fe-B" > "$UP/super/frontend/app"
echo "B" > "$UP/super/VERSION"
g -C "$UP/super" add -A; g -C "$UP/super" commit -m B
SHA_B="$(git -C "$UP/super" rev-parse HEAD)"

# An older deployed version, A_OLD: A with an update.sh that predates the
# unresolved-deployment record (as 0.0.0-pre.3's does).
g -C "$UP/super" checkout -q -b old "$SHA_A"
printf '#!/bin/bash\necho "an update.sh from before the record"\n' > "$UP/super/scripts/update.sh"
g -C "$UP/super" commit -qam "A with an old update.sh"
SHA_A_OLD="$(git -C "$UP/super" rev-parse HEAD)"
g -C "$UP/super" checkout -q dev

# The hand-over to the new version's update.sh (NEH-337). Each remote branch
# below carries B and an update.sh with a step that A's update.sh lacks,
# inserted after step 4f; the step records what the script running it knows,
# and whether another process can take the update lock.
STEP_FILE="$WORK/new-step.sh"
cat > "$STEP_FILE" <<'EOF'
echo "new step ran: restore=$RESTORE_SHA yes=$ASSUME_YES pid=$$ lockpid=$(head -n 1 "$CAPTUA_LOCK_FILE") lock=$(perl -e 'use Fcntl qw(:flock); open(my $f, "+<", $ARGV[0]) or exit 2; exit(flock($f, LOCK_EX | LOCK_NB) ? 0 : 1)' "$CAPTUA_LOCK_FILE" && echo free || echo held)" >> "$CASE_DIR/log"
EOF
# branch_with <branch> <from> <filter...>: a commit on a new <branch> from
# <from>, whose update.sh is this release's with the step, passed through
# <filter> (a command reading stdin).
branch_with() {
    local b="$1" from="$2"; shift 2
    g -C "$UP/super" checkout -q -b "$b" "$from"
    awk -v f="$STEP_FILE" '{ print } /^"\$SCRIPT_DIR\/install-system-helper\.sh"$/ { while ((getline l < f) > 0) print l; close(f) }' "$SCRIPTS/update.sh" \
        | sed "$TESTPATHS" | "$@" > "$UP/super/scripts/update.sh"
    grep -q "new step ran" "$UP/super/scripts/update.sh" || { echo "fixture: could not insert the new step" >&2; exit 1; }
    g -C "$UP/super" commit -qam "$b"
    git -C "$UP/super" rev-parse HEAD
}
# step: the new update.sh takes the hand-over. nosupport: it does not declare
# support for it, as a release from before the hand-over.
SHA_STEP="$(branch_with step "$SHA_B" cat)" || exit 1
SHA_NOSUP="$(branch_with nosupport "$SHA_B" grep -vx '# captua-update-handover: 1')" || exit 1
# v2: the unit runs A2, whose update.sh hands over with marker version 2; the
# new update.sh declares support for 2 but understands only 1.
g -C "$UP/super" checkout -q -b v2base "$SHA_A"
sed "$TESTPATHS; s/^HANDOVER_VERSION=1\$/HANDOVER_VERSION=2/" "$SCRIPTS/update.sh" > "$UP/super/scripts/update.sh"
g -C "$UP/super" commit -qam "A2: hands over with version 2"
SHA_A2="$(git -C "$UP/super" rev-parse HEAD)"
g -C "$UP/super" checkout -q "$SHA_B" -- .
g -C "$UP/super" commit -qam "B on A2"
SHA_V2="$(branch_with v2 HEAD awk '{ print } NR == 1 { print "# captua-update-handover: 2" }')" || exit 1
g -C "$UP/super" checkout -q dev

# The unit: a clone on dev at A, tracking the remote's dev (at B).
TEMPLATE="$WORK/template"
git clone -q "$UP/super" "$TEMPLATE" 2>/dev/null
g -C "$TEMPLATE" reset --hard "$SHA_A"
if [ "$(git -C "$TEMPLATE" rev-parse HEAD)" != "$SHA_A" ] || [ ! -f "$TEMPLATE/backend/pixi.lock" ]; then
    echo "fixture: could not build the unit checkout"; exit 1
fi

# ── Running one case ────────────────────────────────────────────────────────
# setup_function <name>: the definition of <name> from scripts/setup.sh, which
# cannot be run whole here.
setup_function() {
    sed -n "/^$1() {\$/,/^}\$/p" "$SCRIPTS/setup.sh"
}
# run_case <name> [update.sh args...]; the case's fake settings are in the
# environment of the call. Leaves OUT (the script's output), RC, and the
# case directory in CASE_DIR.
run_case() {
    CASE="$1"; shift
    CASE_DIR="$WORK/cases/$(echo "$CASE" | tr ' /' '__')"
    mkdir -p "$CASE_DIR/sys" "$CASE_DIR/docker"
    export CASE_DIR
    PROJECT_ROOT="$CASE_DIR/captua"
    export PROJECT_ROOT
    cp -R "$TEMPLATE" "$PROJECT_ROOT"
    # FAKE_UNIT_AT: the unit runs that commit; FAKE_UPSTREAM: its branch
    # tracks that remote branch.
    [ -z "${FAKE_UNIT_AT:-}" ] || g -C "$PROJECT_ROOT" reset --hard "$FAKE_UNIT_AT"
    [ -z "${FAKE_UPSTREAM:-}" ] || g -C "$PROJECT_ROOT" branch --set-upstream-to="origin/$FAKE_UPSTREAM"
    [ -z "${FAKE_BREAK_ORIGIN:-}" ] || g -C "$PROJECT_ROOT" remote set-url origin "$WORK/nonexistent"
    [ -z "${FAKE_DOTENV:-}" ] || printf '%s\n' "$FAKE_DOTENV" > "$PROJECT_ROOT/.env"
    export CAPTUA_TEST_STATE="$CASE_DIR/state"
    mkdir -p "$CAPTUA_TEST_STATE/backups"
    echo "${FAKE_UNIT_AT:-$SHA_A}" > "$CAPTUA_TEST_STATE/backups/last-deployed-SHA"
    printf 'sha: %s\nimage: %s\n' "${FAKE_UNIT_AT:-$SHA_A}" "$OLD_IMG" > "$CAPTUA_TEST_STATE/backups/last-deployed-frontend"
    # The previous version is running: unit active, db up, frontend on the old image.
    touch "$CASE_DIR/sys/active" "$CASE_DIR/docker/db_running" "$CASE_DIR/docker/known_$OLD_IMG"
    echo "$OLD_IMG" > "$CASE_DIR/docker/tag_captua-frontend_latest"
    echo "$OLD_IMG" > "$CASE_DIR/docker/frontend_container"
    # FAKE_SETUP_RECORD: the frontend record as setup.sh writes it, through
    # setup.sh's own record_provisioned_frontend, from the image the tag names.
    if [ -n "${FAKE_SETUP_RECORD:-}" ]; then
        rm -f "$CAPTUA_TEST_STATE/backups/last-deployed-frontend"
        PATH="$FAKEBIN:$PATH" COMPOSE="docker compose -f $PROJECT_ROOT/docker-compose.yml -f $PROJECT_ROOT/docker-compose.pi.yml" \
            bash -c "$(setup_function record_provisioned_frontend)"'
                record_provisioned_frontend "$1" "$2"' _ "${FAKE_UNIT_AT:-$SHA_A}" "$CAPTUA_TEST_STATE/backups/last-deployed-frontend"
        cp "$CAPTUA_TEST_STATE/backups/last-deployed-frontend" "$CASE_DIR/setup-record" 2>/dev/null || : > "$CASE_DIR/setup-record"
    fi
    echo "A" > "$CASE_DIR/sys/started"
    echo "lock-A" > "$CASE_DIR/pixi_env"
    echo "schema-A" > "$CASE_DIR/db_state"
    [ -z "${FAKE_PRE:-}" ] || eval "$FAKE_PRE"
    OUT="$(PATH="$FAKEBIN:$PATH" SUDO_USER="$(whoami)" CAPTUA_UPDATE_HEALTH_TIMEOUT=0 \
        bash "$PROJECT_ROOT/scripts/update.sh" "$@" 2>&1 </dev/null)"
    RC=$?
    echo "$OUT" > "$CASE_DIR/out"
}

has()     { case "$OUT" in *"$1"*) ok "says: $1" ;; *) fail "does not say: $1 (output in $CASE_DIR/out)" ;; esac; }
hasnt()   { case "$OUT" in *"$1"*) fail "says: $1" ;; *) ok "does not say: $1" ;; esac; }
eq()      { if [ "$1" = "$2" ]; then ok "$3"; else fail "$3: got '$1', expected '$2'"; fi; }
logged()  { if grep -qF -- "$1" "$CASE_DIR/log" 2>/dev/null; then ok "ran: $1"; else fail "did not run: $1"; fi; }
unlogged(){ if grep -qF -- "$1" "$CASE_DIR/log" 2>/dev/null; then fail "ran: $1"; else ok "did not run: $1"; fi; }
head_is() { eq "$(git -C "$PROJECT_ROOT" rev-parse HEAD)" "$1" "checkout is on $2"; }
# backend_is <version>: backend/ holds that version's files.
backend_is() { eq "$(cat "$PROJECT_ROOT/backend/pixi.lock" 2>/dev/null)" "lock-$1" "backend/ is $1's"; }
tag_is()  { eq "$(cat "$CASE_DIR/docker/tag_captua-frontend_latest")" "$1" "captua-frontend points at $2"; }
db_is()   { eq "$(cat "$CASE_DIR/db_state")" "$1" "database is $1"; }
started() { eq "$(tr '\n' ' ' < "$CASE_DIR/sys/started")" "$1" "versions started: $1"; }
active()  { if [ -f "$CASE_DIR/sys/active" ]; then ok "captua is active"; else fail "captua is not active"; fi; }
inactive(){ if [ -f "$CASE_DIR/sys/active" ]; then fail "captua is active"; else ok "captua is not active"; fi; }
# run_again <script> [args...]: run another script in the current case's
# unit, with the same fakes; replaces OUT and RC.
run_again() {
    local script="$1"; shift
    : > "$CASE_DIR/log"
    OUT="$(PATH="$FAKEBIN:$PATH" SUDO_USER="$(whoami)" CAPTUA_UPDATE_HEALTH_TIMEOUT=0 \
        bash "$script" "$@" 2>&1 </dev/null)"
    RC=$?
    echo "$OUT" >> "$CASE_DIR/out"
}
MARKER_REL="backups/unresolved-deployment"
marker_has() { if grep -qxF -- "$1" "$CAPTUA_TEST_STATE/$MARKER_REL" 2>/dev/null; then ok "marker records: $1"; else fail "marker does not record: $1"; fi; }
no_marker() { if [ -e "$CAPTUA_TEST_STATE/$MARKER_REL" ]; then fail "an unresolved-deployment marker exists"; else ok "no unresolved-deployment marker"; fi; }
dump_name() { ls "$CAPTUA_TEST_STATE/backups"/pre-update-*.sql.gz 2>/dev/null | head -n 1; }
# line_of <text>: the first log line holding it.
line_of() { grep -n -F -- "$1" "$CASE_DIR/log" | head -n 1 | cut -d: -f1; }
before()  {  # before <a> <b>: a is logged, b is logged, a first
    local a b; a="$(line_of "$1")"; b="$(line_of "$2")"
    if [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]; then ok "'$1' before '$2'"; else fail "'$1' (line ${a:-none}) not before '$2' (line ${b:-none})"; fi
}

# page_checks <stopped|failed> [after-stop]: the update page across the run.
# The marker first appears at update.sh's (or the rollback's) stop of captua;
# the page is asked for after the stack is torn down; every start of captua
# after that is preceded, immediately, by update-page-stop; at the end the
# page is stopped, or (failed) its last call is update-page-start; and the
# marker is gone. With after-stop the run did not stop an active captua (its
# stop is a no-op), so only the order after the stop is checked.
page_checks() {
    local stop down first l prev last bad=0
    stop="$(line_of "systemctl stop captua")"
    if [ "${2:-}" != after-stop ]; then
        eq "$(line_of "page-marker present")" "$(( ${stop:-0} + 1 ))" "the page marker first exists at the stop of captua"
        eq "$(line_of "nginx-page present")" "$(( ${stop:-0} + 2 ))" "nginx's page first exists at the stop of captua"
    fi
    # nginx's page is still there at the last start, and gone at the end.
    if [ "$1" = stopped ]; then
        l="$(grep -n '^systemctl start captua' "$CASE_DIR/log" | tail -n 1 | cut -d: -f1)"
        eq "$(sed -n "$(( ${l:-0} + 1 ))p" "$CASE_DIR/log")" "nginx-page present" "nginx's page is there at the last start of captua"
    fi
    if [ -z "$(ls -A "$CAPTUA_TEST_STATE/captua-nginx-page" 2>/dev/null)" ]; then ok "nginx's page is gone at the end"; else fail "nginx's page remains"; fi
    down="$(awk -v s="${stop:-0}" 'NR > s && /compose .*down/ { print NR; exit }' "$CASE_DIR/log")"
    first="$(grep -n -x 'helper update-page-start' "$CASE_DIR/log" | head -n 1 | cut -d: -f1)"
    if [ -n "$stop" ] && [ -n "$down" ] && [ -n "$first" ] && [ "$first" -gt "$down" ]; then
        ok "the page is asked for after the stop and the teardown"
    else
        fail "page start at ${first:-none}, stop at ${stop:-none}, teardown at ${down:-none}"
    fi
    for l in $(grep -n '^systemctl start captua' "$CASE_DIR/log" | cut -d: -f1); do
        [ "$l" -gt "${stop:-0}" ] || continue
        prev="$(sed -n "$((l - 1))p" "$CASE_DIR/log")"
        [ "$prev" = "helper update-page-stop" ] || { bad=1; fail "start of captua at line $l follows '$prev', not update-page-stop"; }
    done
    [ "$bad" -eq 1 ] || ok "every start of captua follows update-page-stop"
    last="$(grep '^helper ' "$CASE_DIR/log" | tail -n 1)"
    case "$1" in
        stopped) eq "$last" "helper update-page-stop" "the page is stopped at the end" ;;
        failed)  eq "$last" "helper update-page-start" "the page is left up, in its failed state" ;;
    esac
    if [ -e "$CAPTUA_TEST_STATE/captua-update-page.wanted" ]; then fail "the page marker remains"; else ok "no page marker"; fi
}
no_page() {
    unlogged "helper update-page"
    unlogged "page-marker present"
}

echo "update.sh restore paths"

# ── Success path ────────────────────────────────────────────────────────────
FAKE_KIOSK=1 run_case "success" --yes
eq "$RC" 0 "exit status"
logged "pkill -u $(whoami) -x cage"
has "Relaunched the kiosk on the new version's address."
head_is "$SHA_B" B
backend_is B
tag_is "$NEW_IMG" "the new build"
db_is migrated
started "A B "
active
has "Update complete!"
has "Service running and the backend answers /health"
hasnt "UPDATE FAILED"
hasnt "Restored to the previous version"
no_marker
page_checks stopped
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_B" "last-deployed-SHA names B"
eq "$(sed -n 's/^image: //p' "$CAPTUA_TEST_STATE/backups/last-deployed-frontend")" "$NEW_IMG" "last-deployed-frontend names the new image"
eq "$(cat "$CASE_DIR/docker/tag_captua-frontend_pre-update-"* 2>/dev/null)" "$OLD_IMG" "the old image is kept under a pre-update tag"
eq "$(cat "$CASE_DIR/dumps")" 2 "two dumps taken: the trial and the one with the backend stopped"
eq "$(ls "$CAPTUA_TEST_STATE/backups"/pre-update-*.sql.gz | wc -l | tr -d ' ')" 1 "only the stopped-backend dump is kept"
eq "$(sed -n 's/^dump: //p' "$CAPTUA_TEST_STATE/backups/pre-update-ref")" "$(basename "$(dump_name)")" "pre-update-ref names it"
if gunzip -c "$(dump_name)" | grep -q "^-- dump 2 "; then ok "the kept dump is the second"; else fail "the kept dump is not the second"; fi

# ── Failure in the frontend build (before the stop) ─────────────────────────
FAKE_BUILD_FAIL=1 run_case "build fails" --yes
eq "$RC" 1 "exit status"
# A failure, or a backend crash and systemd's restart of it, before the
# deliberate stop shows no page.
no_page
head_is "$SHA_A" A
backend_is A
tag_is "$OLD_IMG" "the old image"
db_is schema-A
started "A "
active
unlogged "systemctl stop"
unlogged "systemctl start"
unlogged "pixi install"
unlogged "psql"
has "code: $SHA_A"
has "database: untouched"
has "still serving the previous"
hasnt "Nothing changed."
hasnt "back online"

# ── Failure after a successful build (before the stop) ──────────────────────
CAPTUA_UPDATE_FAIL_AT=build run_case "fail after build" --yes
eq "$RC" 1 "exit status"
head_is "$SHA_A" A
tag_is "$OLD_IMG" "the old image again"
logged "docker tag $OLD_IMG captua-frontend"
db_is schema-A
started "A "
active
unlogged "systemctl stop"
has "frontend image: captua-frontend is $OLD_IMG again"

# ── rollback-update.sh keeps the record unless code AND database came back ──
FAKE_HEALTHY_VERSIONS="A" run_case "rollback without a recorded commit" --yes
rm -f "$CAPTUA_TEST_STATE/backups/pre-update-SHA"
CASE="rollback without a recorded commit: the rollback"
run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 1 "exit status"
head_is "$SHA_B" "B (no commit to return to)"
db_is migrated
has "this rollback would return it to"
inactive
if [ -e "$CAPTUA_TEST_STATE/$MARKER_REL" ]; then ok "the record stays"; else fail "the record was removed"; fi

FAKE_HEALTHY_VERSIONS="A" run_case "rollback whose code move fails" --yes
printf '#!/bin/sh\nexit 1\n' > "$PROJECT_ROOT/.git/hooks/post-checkout"; chmod +x "$PROJECT_ROOT/.git/hooks/post-checkout"
CASE="rollback whose code move fails: the rollback"
run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 1 "exit status"
has "The code could not be moved"
db_is migrated
if [ -e "$CAPTUA_TEST_STATE/$MARKER_REL" ]; then ok "the record stays"; else fail "the record was removed"; fi

# ── Resolving forward after a started-then-failed update ────────────────────
FAKE_HEALTHY_VERSIONS="A" run_case "resolve forward" --yes
marker_has "kind: started-failed"
CASE="resolve forward: database not at head"
FAKE_ALEMBIC_HEAD=rev-C run_again "$PROJECT_ROOT/scripts/update.sh" --resolve-forward
eq "$RC" 1 "exit status"
has "Database revision: rev-B; backend head: rev-C"
has "not at the migration head"
if [ -e "$CAPTUA_TEST_STATE/$MARKER_REL" ]; then ok "the record stays"; else fail "the record was removed"; fi
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_A" "last-deployed-SHA still names A"
inactive

CASE="resolve forward: checkout not on the failed commit"
g -C "$PROJECT_ROOT" checkout -q "$SHA_A"
run_again "$PROJECT_ROOT/scripts/update.sh" --resolve-forward
eq "$RC" 1 "exit status"
has "not on the recorded version"
if [ -e "$CAPTUA_TEST_STATE/$MARKER_REL" ]; then ok "the record stays"; else fail "the record was removed"; fi
g -C "$PROJECT_ROOT" checkout -q dev

CASE="resolve forward: accepted"
FAKE_KIOSK=1 run_again "$PROJECT_ROOT/scripts/update.sh" --resolve-forward
eq "$RC" 0 "exit status"
before "helper update-page-stop" "systemctl start captua"
eq "$(sed -n "$(( $(line_of "systemctl start captua") - 1 ))p" "$CASE_DIR/log")" "helper update-page-stop" "the page is stopped right before the start"
has "Recorded $SHA_B as the deployed version"
has "online on $SHA_B"
before "systemctl start captua" "pkill -u $(whoami) -x cage"
has "Relaunched the kiosk on this version's address."
no_marker
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_B" "last-deployed-SHA names B"
eq "$(sed -n 's/^sha: //p' "$CAPTUA_TEST_STATE/backups/last-deployed-frontend")" "$SHA_B" "last-deployed-frontend names B"
eq "$(sed -n 's/^image: //p' "$CAPTUA_TEST_STATE/backups/last-deployed-frontend")" "$NEW_IMG" "last-deployed-frontend names B's running image"
head_is "$SHA_B" B
active
unlogged "DROP DATABASE"

CASE="resolve forward: a later failed update restores to B"
CAPTUA_UPDATE_FAIL_AT=build run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 1 "exit status"
head_is "$SHA_B" B
has "code: still on $SHA_B"
hasnt "code: $SHA_A"

CASE="resolve forward with nothing to resolve"
run_again "$PROJECT_ROOT/scripts/update.sh" --resolve-forward
eq "$RC" 2 "exit status"
has "there is no unresolved update"

# ── The automatic database restore fails: a restore-failed record ───────────
FAKE_MIGRATE_FAIL=1 FAKE_RESTORE_FAIL=1 run_case "restore-failed record" --yes
eq "$RC" 1 "exit status"
marker_has "kind: restore-failed"
marker_has "code-commit: $SHA_A"
marker_has "dump-to-restore: $(dump_name)"
has "update.sh refuses to run"
CASE="restore-failed record: update.sh refuses"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 1 "exit status"
has "restoring the database from its backup then"
has "--yes $(dump_name)"
hasnt "--resolve-forward"
unlogged "git"
CASE="restore-failed record: --resolve-forward refuses"
run_again "$PROJECT_ROOT/scripts/update.sh" --resolve-forward
eq "$RC" 1 "exit status"
has "cannot resolve this record (kind: restore-failed)"
if [ -e "$CAPTUA_TEST_STATE/$MARKER_REL" ]; then ok "the record stays"; else fail "the record was removed"; fi
CASE="restore-failed record: the rollback clears it"
FAKE_KIOSK=1 run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
logged "pkill -u $(whoami) -x cage"
has "Relaunched the kiosk on the restored version's address."
db_is restored
head_is "$SHA_A" A
no_marker
active

# ── The frontend image name, when Compose does not report it ────────────────
FAKE_NO_CONFIG_IMAGES=1 CAPTUA_UPDATE_FAIL_AT=build run_case "name from the running container" --yes
tag_is "$OLD_IMG" "the old image again"
logged "docker tag $OLD_IMG captua-frontend"
logged "--format {{.Config.Image}}"
hasnt "COULD NOT BE KEPT"

FAKE_NO_CONFIG_IMAGES=1 FAKE_NO_CONTAINER_NAME=1 CAPTUA_UPDATE_FAIL_AT=build run_case "name from the project" --yes
tag_is "$OLD_IMG" "the old image again"
has "kept as captua-frontend:pre-update-"
hasnt "COULD NOT BE KEPT"

FAKE_NO_CONFIG_IMAGES=1 FAKE_NO_CONTAINER_NAME=1 FAKE_NO_PROJECT_NAME=1 CAPTUA_UPDATE_FAIL_AT=build run_case "no name at all" --yes
eq "$RC" 1 "exit status"
head_is "$SHA_A" A
tag_is "$NEW_IMG" "the new build (could not be put back)"
has "THE FRONTEND IMAGE COULD NOT BE KEPT: Compose did not give its name"
has "frontend image: no image was recorded before the rebuild"

FAKE_HEALTHY_VERSIONS="A" run_case "rollback with no frontend name" --yes
CASE="rollback with no frontend name: the rollback"
FAKE_NO_CONFIG_IMAGES=1 FAKE_NO_CONTAINER_NAME=1 FAKE_NO_PROJECT_NAME=1 \
    run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
head_is "$SHA_A" A
has "THE FRONTEND IMAGE WAS NOT PUT BACK: Compose did not give the frontend image's name"
tag_is "$NEW_IMG" "the new build (not put back)"
no_marker

# ── An ordinary rollback: the environment the restored lock describes ───────
# A's backend/pixi.lock differs from B's, which the update installed: the
# rollback, run from the checkout as after any completed update, installs
# A's before it starts the unit, and says so (NEH-428).
run_case "rollback after an update" --yes
CASE="rollback after an update: the rollback"
run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
head_is "$SHA_A" A
logged "pixi install --locked lock=lock-A"
eq "$(cat "$CASE_DIR/pixi_env")" "lock-A" "pixi environment is A's again"
before "pixi install --locked lock=lock-A" "systemctl start captua"
has "Pixi env:  corresponds to the restored version (installed again for the restored backend/pixi.lock)"
hasnt "NOT CONFIRMED"

run_case "rollback after an update, offline" --yes
CASE="rollback after an update, offline: the rollback"
FAKE_PIXI_FAIL_LOCK=lock-A \
    run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
head_is "$SHA_A" A
logged "pixi install --locked lock=lock-A"
has "Pixi env:  does NOT correspond: the install for the restored backend/pixi.lock failed; it needs the network when packages are missing from pixi's cache."
# The checkout path as the script resolves it, which on macOS is under /private.
has "/backend && pixi install --locked"
has "      To fix: cd "
hasnt "NOT CONFIRMED"

# No record of the image that served A: one plain line, and no rebuild.
run_case "rollback with no image recorded" --yes
NO_IMG_STATE="$CAPTUA_TEST_STATE/backups/$(sed -n 's/^state: //p' "$CAPTUA_TEST_STATE/backups/pre-update-ref")"
sed -i.bak 's/^previously-deployed-frontend-image:.*/previously-deployed-frontend-image: /' "$NO_IMG_STATE"
rm -f "$NO_IMG_STATE.bak"
CASE="rollback with no image recorded: the rollback"
run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
has "Frontend:  no record of which image was serving when $SHA_A was deployed; the image was left as it is; $CAPTUA_TEST_STATE/backups/last-deployed-frontend removed, since the image that serves $SHA_A could not be confirmed."
hasnt "Frontend:  UNKNOWN"
hasnt "If in doubt"
unlogged "build frontend"

# A unit as setup.sh leaves it: last-deployed-SHA and the frontend record that
# setup.sh writes for the version it installed. The first rollback finds the
# image that served that version (NEH-448, NEH-453).
FAKE_SETUP_RECORD=1 run_case "rollback on a freshly installed unit" --yes
CASE="rollback on a freshly installed unit: setup.sh's record"
eq "$(cat "$CASE_DIR/setup-record")" "sha: $SHA_A"$'\n'"image: $OLD_IMG" "setup.sh records A and the image its tag names, in update.sh's format"
CASE="rollback on a freshly installed unit: the update's state record"
eq "$(sed -n 's/^previously-deployed-frontend-image: //p' "$CAPTUA_TEST_STATE/backups/$(sed -n 's/^state: //p' "$CAPTUA_TEST_STATE/backups/pre-update-ref")")" "$OLD_IMG" \
    "update.sh reads setup.sh's record as the image that served A"
CASE="rollback on a freshly installed unit: the rollback"
run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
head_is "$SHA_A" A
tag_is "$OLD_IMG" "the image that served A"
has "Frontend:  corresponds to the restored version (the running frontend image is the one recorded when $SHA_A was deployed)"
hasnt "Frontend:  no record"

# After update A→B and a rollback, last-deployed-frontend names A and the
# image that served A, in update.sh's format; the next update reads it as
# the image that served A (NEH-448).
run_case "rollback records the frontend of the version restored" --yes
CASE="rollback records the frontend of the version restored: the rollback"
run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
tag_is "$OLD_IMG" "the image that served A"
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-frontend")" "sha: $SHA_A"$'\n'"image: $OLD_IMG" "last-deployed-frontend names A and its image"
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_A" "last-deployed-SHA names A"
CASE="rollback records the frontend of the version restored: the next update"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 0 "exit status"
eq "$(sed -n 's/^previously-deployed-frontend-image: //p' "$CAPTUA_TEST_STATE/backups/$(sed -n 's/^state: //p' "$CAPTUA_TEST_STATE/backups/pre-update-ref")")" "$OLD_IMG" \
    "update.sh reads the rollback's record as the image that served A"

# The image cannot be put back: no record is kept, and the frontend line
# says so.
run_case "rollback whose image cannot be put back" --yes
CASE="rollback whose image cannot be put back: the rollback"
FAKE_RETAG_FAIL=1 run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
has "THE FRONTEND IMAGE WAS NOT PUT BACK"
if [ -e "$CAPTUA_TEST_STATE/backups/last-deployed-frontend" ]; then fail "a frontend record remains"; else ok "no frontend record"; fi
case "$OUT" in
    *"Frontend:  "*"last-deployed-frontend removed, since the image that serves $SHA_A could not be confirmed"*) ok "the frontend line says the record was removed" ;;
    *) fail "the frontend line does not say the record was removed (output in $CASE_DIR/out)" ;;
esac

# ── Failure after pixi reinstalled (before the stop) ────────────────────────
CAPTUA_UPDATE_FAIL_AT=pixi run_case "fail after pixi" --yes
eq "$RC" 1 "exit status"
head_is "$SHA_A" A
tag_is "$OLD_IMG" "the old image"
eq "$(cat "$CASE_DIR/pixi_env")" "lock-A" "pixi environment is A's again"
logged "pixi install --locked lock=lock-B"
logged "pixi install --locked lock=lock-A"
db_is schema-A
unlogged "systemctl stop"
has "pixi environment: reinstalled for the restored backend/pixi.lock"

# ── Failure right after the fast-forward ────────────────────────────────────
CAPTUA_UPDATE_FAIL_AT=fetched run_case "fail after fetch" --yes
eq "$RC" 1 "exit status"
head_is "$SHA_A" A
backend_is A
unlogged "build frontend"
unlogged "systemctl stop"
has "code: $SHA_A"
hasnt "Nothing changed."

# ── Failure in the migration ────────────────────────────────────────────────
FAKE_MIGRATE_FAIL=1 FAKE_WRITE_BEFORE_STOP=1 run_case "migration fails" --yes
eq "$RC" 1 "exit status"
page_checks stopped
head_is "$SHA_A" A
backend_is A
tag_is "$OLD_IMG" "the old image"
eq "$(cat "$CASE_DIR/pixi_env")" "lock-A" "pixi environment is A's again"
db_is restored
if grep -q "^-- dump 2 of the database at schema A" "$CASE_DIR/restored.sql" 2>/dev/null; then
    ok "the database was loaded from the dump taken with the backend stopped"
else
    fail "the database was not loaded from the dump taken with the backend stopped"
fi
if grep -q "before the stop" "$CASE_DIR/restored.sql" 2>/dev/null; then
    ok "a write accepted after the trial dump, before the stop, survives the restore"
else
    fail "a write accepted after the trial dump, before the stop, was lost"
fi
logged "DROP DATABASE IF EXISTS"
started "A A "
active
logged "curl -fsS --max-time 5 http://127.0.0.1:8000/health"
has "database: restored from this run's backup $(dump_name)"
has "back online on the previous version"
no_marker

# ── The new version starts but never answers /health ────────────────────────
# Once started it may have taken writes: nothing is restored, the unit stops.
started_failure_checks() {
    eq "$RC" 1 "exit status"
    head_is "$SHA_B" "B (not moved back)"
    tag_is "$NEW_IMG" "the new build (not moved back)"
    db_is migrated
    unlogged "DROP DATABASE"
    unlogged "pixi install --locked lock=lock-A"
    started "A B "
    inactive
    has "UPDATE FAILED after the new version was started"
    has "captua service: STOPPED, with no backend process left running"
    has "database: migrated for the new version, NOT restored"
    has "rollback-update.sh --project-root="
    has "--yes $(dump_name)"
    has "DISCARDS"
    has "writes the new version"
    hasnt "back online"
    eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_A" "last-deployed-SHA still names A"
    marker_has "failed-commit: $SHA_B"
    marker_has "restore-target: $SHA_A"
    marker_has "migrated-revision: rev-B"
    marker_has "dump: $(dump_name)"
    eq "$(stat -c %a "$CAPTUA_TEST_STATE/$MARKER_REL" 2>/dev/null || stat -f %Lp "$CAPTUA_TEST_STATE/$MARKER_REL")" 600 "marker is mode 600"
    has "update.sh refuses to run"
}
FAKE_HEALTHY_VERSIONS="A" run_case "health fails after start" --yes
started_failure_checks
page_checks failed
has "did not become healthy"

CASE="then update.sh again"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 1 "exit status"
has "An earlier update was left unresolved"
has "failed-commit: $SHA_B"
has "update.sh --resolve-forward"
hasnt "sudo rm"
has "rollback-update.sh --project-root="
head_is "$SHA_B" "B (untouched)"
unlogged "git"
unlogged "docker"
unlogged "systemctl"
db_is migrated

CASE="then a rollback that fails"
FAKE_RESTORE_FAIL=1 run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 1 "exit status"
if [ -e "$CAPTUA_TEST_STATE/$MARKER_REL" ]; then ok "the marker is kept"; else fail "the marker was removed by a failed rollback"; fi

CASE="then the rollback"
run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
head_is "$SHA_A" A
db_is restored
tag_is "$OLD_IMG" "the image recorded for A"
has "Frontend image put back"
has "removed; update.sh will run again"
no_marker
active
started "A B A "

CASE="then update.sh runs again"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 0 "exit status"
head_is "$SHA_B" B
no_marker

CAPTUA_UPDATE_FAIL_AT=started run_case "fails right after start" --yes
started_failure_checks

CAPTUA_UPDATE_FAIL_AT=served run_case "fails after serving" --yes
started_failure_checks
has "answered /health, and the update"

FAKE_HEALTHY_VERSIONS="A" FAKE_PGREP_STUCK_AFTER_B=1 run_case "backend does not stop" --yes
eq "$RC" 1 "exit status"
db_is migrated
unlogged "DROP DATABASE"
has "still running after"
has "--yes $(dump_name)"
hasnt "back online"

# ── Migration fails and the previous version does not come back healthy ─────
FAKE_MIGRATE_FAIL=1 FAKE_HEALTHY_VERSIONS="none" run_case "previous version unhealthy" --yes
eq "$RC" 1 "exit status"
head_is "$SHA_A" A
db_is restored
started "A A "
hasnt "back online"
has "The previous version did NOT come back up"
has "--yes $(dump_name)"

# ── The dump with the backend stopped fails: no migration, database untouched ─
FAKE_DUMP_FAIL_AT=2 run_case "stopped-backend dump fails" --yes
eq "$RC" 1 "exit status"
eq "$(ls "$CAPTUA_TEST_STATE/backups" | grep -c '\.sql\.gz$')" 1 "only the trial dump has a final name"
eq "$(ls "$CAPTUA_TEST_STATE/backups" | grep -c '\.partial$')" 0 "no partial dump is left"
head_is "$SHA_A" A
db_is schema-A
unlogged "DROP DATABASE"
unlogged "pixi run db-upgrade"
started "A A "
active
has "database: untouched"
has "back online on the previous version"

# ── Restore fails: the code cannot be moved back ────────────────────────────
FAKE_MIGRATE_FAIL=1 FAKE_DIRTY_ON_MIGRATE=1 run_case "code restore refused" --yes
eq "$RC" 1 "exit status"
head_is "$SHA_B" "B (left where it was)"
db_is migrated
started "A "
inactive
unlogged "DROP DATABASE"
has "modified tracked files"
has "has NOT been started"
has "rollback-update.sh --project-root="
has "--yes $(dump_name)"
hasnt "back online"
if [ -x "$CAPTUA_TEST_STATE/rollback-update.sh" ] && cmp -s "$CAPTUA_TEST_STATE/rollback-update.sh" "$UP/super/scripts/rollback-update.sh"; then
    ok "rollback-update.sh copied outside the checkout"
else
    fail "rollback-update.sh not copied outside the checkout"
fi
marker_has "kind: migrated-not-restored"
marker_has "failed-commit: $SHA_B"
marker_has "restore-target: $SHA_A"
marker_has "dump: $(dump_name)"
CASE="code restore refused: update.sh refuses"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 1 "exit status"
has "the code was not moved back"
has "--resolve-forward"
unlogged "git"
CASE="code restore refused: the rollback refuses the modified checkout and keeps the record"
run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 1 "exit status"
has "has local changes"
if [ -e "$CAPTUA_TEST_STATE/$MARKER_REL" ]; then ok "the record stays"; else fail "the record was removed"; fi
CASE="code restore refused: a rollback from another dump keeps the record"
g -C "$PROJECT_ROOT" checkout -- README
OTHER_DUMP="$CAPTUA_TEST_STATE/backups/pre-update-19990101-000000.sql.gz"
cp "$(dump_name)" "$OTHER_DUMP"; touch -t 199901010000 "$OTHER_DUMP"
REAL_DUMP="$(ls -t "$CAPTUA_TEST_STATE/backups"/pre-update-*.sql.gz | head -n 1)"
run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$OTHER_DUMP"
eq "$RC" 1 "exit status"
has "names the backup to restore"
db_is migrated
inactive
if [ -e "$CAPTUA_TEST_STATE/$MARKER_REL" ]; then ok "the record stays"; else fail "the record was removed"; fi
CASE="code restore refused: the rollback from the named dump clears it"
run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$REAL_DUMP"
eq "$RC" 0 "exit status"
head_is "$SHA_A" A
db_is restored
no_marker

# ── The backend survives the stop: no backup, no migration ──────────────────
FAKE_PGREP_STUCK=1 FAKE_MIGRATE_FAIL=1 run_case "backend survives the stop" --yes
eq "$RC" 1 "exit status"
has "The backend did not stop"
has "Aborting before the backup and the migration"
eq "$(cat "$CASE_DIR/dumps")" 1 "only the trial dump was taken"
unlogged "pixi run db-upgrade"
unlogged "DROP DATABASE"
db_is schema-A
head_is "$SHA_A" A
has "database: untouched"
no_marker

# ── The restored code's update.sh predates the record ───────────────────────
# B's update.sh is run by hand (--no-pull) on a unit last deployed at A_OLD;
# the migration fails, and so does the database restore after the code is
# back on A_OLD.
CASE_DIR="$WORK/cases/old-update-script"
mkdir -p "$CASE_DIR/sys" "$CASE_DIR/docker"; export CASE_DIR
PROJECT_ROOT="$CASE_DIR/captua"; export PROJECT_ROOT
cp -R "$TEMPLATE" "$PROJECT_ROOT"
g -C "$PROJECT_ROOT" fetch origin
# B's tree as a child of A_OLD, so that A_OLD is an ancestor of what is
# checked out, as --no-pull requires.
g -C "$PROJECT_ROOT" checkout -q -B dev "$SHA_A_OLD"
g -C "$PROJECT_ROOT" checkout "$SHA_B" -- .
g -C "$PROJECT_ROOT" commit -qm "B on top of A_OLD"
export CAPTUA_TEST_STATE="$CASE_DIR/state"
mkdir -p "$CAPTUA_TEST_STATE/backups"
echo "$SHA_A_OLD" > "$CAPTUA_TEST_STATE/backups/last-deployed-SHA"
touch "$CASE_DIR/sys/active" "$CASE_DIR/docker/db_running" "$CASE_DIR/docker/known_$OLD_IMG"
echo "$OLD_IMG" > "$CASE_DIR/docker/tag_captua-frontend_latest"
echo "$OLD_IMG" > "$CASE_DIR/docker/frontend_container"
echo "A" > "$CASE_DIR/sys/started"
echo "schema-A" > "$CASE_DIR/db_state"
CASE="restored update.sh predates the record"
: > "$CASE_DIR/log"
OUT="$(PATH="$FAKEBIN:$PATH" SUDO_USER="$(whoami)" CAPTUA_UPDATE_HEALTH_TIMEOUT=0 FAKE_MIGRATE_FAIL=1 FAKE_RESTORE_FAIL=1 \
    bash "$PROJECT_ROOT/scripts/update.sh" --no-pull --yes 2>&1 </dev/null)"
RC=$?
echo "$OUT" > "$CASE_DIR/out"
eq "$RC" 1 "exit status"
head_is "$SHA_A_OLD" "A_OLD"
marker_has "kind: restore-failed"
has "DO NOT RUN scripts/update.sh ON THIS UNIT UNTIL THE ROLLBACK HAS SUCCEEDED"
has "predates the unresolved-deployment record"

CASE="restored update.sh has the guard: no warning"
FAKE_MIGRATE_FAIL=1 FAKE_RESTORE_FAIL=1 run_case "restored update.sh has the guard" --yes
marker_has "kind: restore-failed"
hasnt "DO NOT RUN scripts/update.sh"

# ── Signals, and records before irreversible steps ───────────────────────
FAKE_HUP_ON_MIGRATE=1 run_case "SIGHUP during the migration" --yes
eq "$RC" 129 "exit status (129, never 0)"
head_is "$SHA_A" A
db_is restored
hasnt "Update complete!"
no_marker

FAKE_MIGRATE_FAIL=1 FAKE_HUP_DURING_RESTORE=1 run_case "SIGHUP during the trap's restore" --yes
eq "$RC" 1 "exit status"
db_is restored
has "back online on the previous version"
no_marker

FAKE_MIGRATE_FAIL=1 FAKE_KILL_ON_DROP=1 run_case "killed right after the DROP" --yes
marker_has "kind: restore-failed"
if [ -e "$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment" ]; then ok "the start flag exists"; else fail "no start flag"; fi

FAKE_KILL_ON_MIGRATE=1 run_case "killed during the migration" --yes
marker_has "kind: migrated-not-restored"
if [ -e "$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment" ]; then ok "the start flag exists"; else fail "no start flag"; fi
CASE="killed during the migration: update.sh refuses"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 1 "exit status"
has "An earlier update was left unresolved"

# ── The start flag and drop-in ───────────────────────────────────────────
FAKE_HEALTHY_VERSIONS="A" run_case "the flag keeps captua from starting" --yes
if [ -e "$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment" ]; then ok "the start flag exists"; else fail "no start flag"; fi
eq "$(cat "$CAPTUA_TEST_STATE/systemd/captua.service.d/unresolved.conf" 2>/dev/null | grep ConditionPathExists)" \
   "ConditionPathExists=!$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment" "drop-in names the flag"
logged "systemctl daemon-reload"
CASE="the flag keeps captua from starting: a reboot's start"
: > "$CASE_DIR/log"
PATH="$FAKEBIN:$PATH" systemctl start captua
inactive
logged "condition failed: start skipped"
CASE="the flag keeps captua from starting: refusal says whether captua started since"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
has "old."
has "captua has not been started since it was written"
CASE="the flag keeps captua from starting: the rollback clears it"
run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
if [ -e "$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment" ]; then fail "the start flag remains"; else ok "the start flag is removed"; fi
active
no_marker

FAKE_HEALTHY_VERSIONS="A" run_case "resolve forward clears the flag" --yes
CASE="resolve forward clears the flag: resolve"
run_again "$PROJECT_ROOT/scripts/update.sh" --resolve-forward
eq "$RC" 0 "exit status"
if [ -e "$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment" ]; then fail "the start flag remains"; else ok "the start flag is removed"; fi
active

CASE="the drop-in update.sh writes is the one install-service.sh installs"
eq "$(cat "$CAPTUA_TEST_STATE/systemd/captua.service.d/unresolved.conf")" \
   "$(sed "$TESTPATHS" "$SCRIPTS/captua-unresolved.conf" | sed "s#\$CAPTUA_TEST_STATE#$CAPTUA_TEST_STATE#g")" "same content"
for f in install-service.sh; do
    if grep -q 'captua-unresolved.conf' "$SCRIPTS/$f"; then ok "$f installs it"; else fail "$f does not install it"; fi
done
if grep -q 'captua.service.d/unresolved.conf' "$SCRIPTS/uninstall-service.sh" && grep -q 'rm -rf /etc/captua' "$SCRIPTS/uninstall-service.sh"; then
    ok "uninstall-service.sh removes it and /etc/captua"
else
    fail "uninstall-service.sh does not remove it and /etc/captua"
fi

run_case "success leaves no flag" --yes
if [ -e "$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment" ]; then fail "a start flag remains"; else ok "no start flag"; fi
no_marker

# ── --no-pull with no usable deploy record: no restore target ────────────
setup_no_pull_case() {  # setup_no_pull_case <dir-name> [last-deployed-SHA content]
    CASE_DIR="$WORK/cases/$1"
    mkdir -p "$CASE_DIR/sys" "$CASE_DIR/docker"; export CASE_DIR
    PROJECT_ROOT="$CASE_DIR/captua"; export PROJECT_ROOT
    cp -R "$TEMPLATE" "$PROJECT_ROOT"
    g -C "$PROJECT_ROOT" fetch origin
    g -C "$PROJECT_ROOT" merge --ff-only origin/dev
        export CAPTUA_TEST_STATE="$CASE_DIR/state"
    mkdir -p "$CAPTUA_TEST_STATE/backups"
    [ -z "${2:-}" ] || echo "$2" > "$CAPTUA_TEST_STATE/backups/last-deployed-SHA"
    touch "$CASE_DIR/sys/active" "$CASE_DIR/docker/db_running" "$CASE_DIR/docker/known_$OLD_IMG"
    echo "$OLD_IMG" > "$CASE_DIR/docker/tag_captua-frontend_latest"
    echo "$OLD_IMG" > "$CASE_DIR/docker/frontend_container"
    echo "A" > "$CASE_DIR/sys/started"
    echo "schema-A" > "$CASE_DIR/db_state"
    : > "$CASE_DIR/log"
}
run_no_pull() {  # run_no_pull [more update.sh args...]
    OUT="$(PATH="$FAKEBIN:$PATH" SUDO_USER="$(whoami)" CAPTUA_UPDATE_HEALTH_TIMEOUT=0 \
        bash "$PROJECT_ROOT/scripts/update.sh" --no-pull --yes "$@" 2>&1 </dev/null)"
    RC=$?
    echo "$OUT" > "$CASE_DIR/out"
}
for rec in "" "unknown"; do
    setup_no_pull_case "no-pull-record-${rec:-absent}" "$rec"
    CASE="--no-pull, deploy record '${rec:-absent}': refused before any change"
    FAKE_MIGRATE_FAIL=1 run_no_pull
    eq "$RC" 1 "exit status"
    head_is "$SHA_B" "B (as put in place)"
    has "There is no record of which version this unit is running"
    hasnt "The update failed; restoring"
    has "sudo tee $CAPTUA_TEST_STATE/backups/last-deployed-SHA"
    unlogged "build frontend"
    unlogged "systemctl stop"
    unlogged "docker tag"
    db_is schema-A
    no_marker
done
setup_no_pull_case "no-pull-record-full" "$SHA_A"
CASE="--no-pull, a deploy record as older update.sh writes it (full SHA)"
CAPTUA_UPDATE_FAIL_AT=build run_no_pull
head_is "$SHA_A" A
has "code: $SHA_A (the last deployed version)"

# ── rollback-update.sh refusals ────────────────────────────────────────
FAKE_HEALTHY_VERSIONS="A" run_case "rollback with a backend that will not stop" --yes
CASE="rollback with a backend that will not stop: the rollback"
FAKE_PGREP_STUCK=1 run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 1 "exit status"
has "The backend did not stop"
unlogged "psql DROP"
db_is migrated
head_is "$SHA_B" "B (nothing moved)"
if [ -e "$CAPTUA_TEST_STATE/$MARKER_REL" ]; then ok "the record stays"; else fail "the record was removed"; fi

FAKE_MIGRATE_FAIL=1 FAKE_PGREP_STUCK_AFTER_MIGRATE=1 run_case "update.sh restore with a backend running" --yes
eq "$RC" 1 "exit status"
unlogged "psql DROP"
db_is migrated
has "a backend was running; nothing was dropped"
marker_has "kind: restore-refused"
inactive

# ── Code restore blocked after the migration: the code stays on B ─────────
FAKE_MIGRATE_FAIL=1 FAKE_LOCK_INDEX_ON_MIGRATE=1 run_case "code restore blocked" --yes
eq "$RC" 1 "exit status"
head_is "$SHA_B" "B (not moved back)"
marker_has "kind: migrated-not-restored"
marker_has "code-commit: $SHA_B"
inactive
CASE="code restore blocked: update.sh refuses"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 1 "exit status"
has "the code was not moved back"
CASE="code restore blocked: the rollback, once the lock is gone"
rm -f "$PROJECT_ROOT/.git/index.lock"
run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
head_is "$SHA_A" A
db_is restored
no_marker
active

# ── --resolve-forward checks ──────────────────────────────────────────
FAKE_HEALTHY_VERSIONS="A" run_case "resolve forward with a backend process left" --yes
CASE="resolve forward with a backend process left: resolve"
FAKE_PGREP_STUCK=1 run_again "$PROJECT_ROOT/scripts/update.sh" --resolve-forward
eq "$RC" 1 "exit status"
has "a backend process is running"
if [ -e "$CAPTUA_TEST_STATE/$MARKER_REL" ]; then ok "the record stays"; else fail "the record was removed"; fi

FAKE_HEALTHY_VERSIONS="A" run_case "resolve forward with a staged change" --yes
echo "staged edit" >> "$PROJECT_ROOT/README"
g -C "$PROJECT_ROOT" add README
git -C "$PROJECT_ROOT" show HEAD:README > "$PROJECT_ROOT/README"
CASE="resolve forward with a staged change: resolve"
run_again "$PROJECT_ROOT/scripts/update.sh" --resolve-forward
eq "$RC" 1 "exit status"
has "modified tracked files"

# ── rollback-update.sh writes the record before its own DROP ───────────────
run_case "rollback killed after its DROP" --yes
CASE="rollback killed after its DROP: the rollback"
FAKE_KILL_ON_DROP=1 run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
marker_has "kind: restore-failed"
marker_has "code-commit: $SHA_A"
marker_has "dump-to-restore: $(dump_name)"
if [ -e "$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment" ]; then ok "the start flag exists"; else fail "no start flag"; fi
CASE="rollback killed after its DROP: a reboot's start"
rm -f "$CASE_DIR/sys/active"; : > "$CASE_DIR/log"
PATH="$FAKEBIN:$PATH" systemctl start captua
inactive
CASE="rollback killed after its DROP: update.sh refuses"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 1 "exit status"
has "An earlier update was left unresolved"
has "A rollback dropped the database and did not finish loading its backup"
CASE="rollback killed after its DROP: a second rollback completes"
run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
db_is restored
no_marker
if [ -e "$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment" ]; then fail "the start flag remains"; else ok "the start flag is removed"; fi
active

run_case "rollback whose load fails" --yes
CASE="rollback whose load fails: the rollback"
FAKE_RESTORE_FAIL=1 run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
eq "$RC" 1 "exit status"
marker_has "kind: restore-failed"
page_checks failed
has "update.sh refuses to run and captua will"
inactive
CASE="rollback whose load fails: update.sh refuses"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 1 "exit status"
CASE="rollback whose load fails: the retry"
run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
no_marker
active

run_case "rollback that succeeds leaves nothing" --yes
CASE="rollback that succeeds leaves nothing: the rollback"
run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
page_checks stopped
no_marker
if [ -e "$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment" ]; then fail "a start flag remains"; else ok "no start flag"; fi
active

# ── After step 8 starts B: the record says so, flag or not ───────────────
FAKE_KILL_ON_HEALTH=1 run_case "power cut while waiting for health" --yes
marker_has "kind: started-failed"
if [ -e "$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment" ]; then fail "a start flag exists"; else ok "no start flag (B was started)"; fi
CASE="power cut while waiting for health: update.sh refuses"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 1 "exit status"
has "The unit was NOT kept stopped"
has "may have taken writes"
hasnt "The unit was left stopped."

CASE_DIR="$WORK/cases/pipe-closes"; mkdir -p "$CASE_DIR/sys" "$CASE_DIR/docker"; export CASE_DIR
PROJECT_ROOT="$CASE_DIR/captua"; export PROJECT_ROOT; cp -R "$TEMPLATE" "$PROJECT_ROOT"
export CAPTUA_TEST_STATE="$CASE_DIR/state"; mkdir -p "$CAPTUA_TEST_STATE/backups"
echo "$SHA_A" > "$CAPTUA_TEST_STATE/backups/last-deployed-SHA"
touch "$CASE_DIR/sys/active" "$CASE_DIR/docker/db_running" "$CASE_DIR/docker/known_$OLD_IMG"
echo "$OLD_IMG" > "$CASE_DIR/docker/tag_captua-frontend_latest"; echo "$OLD_IMG" > "$CASE_DIR/docker/frontend_container"
echo A > "$CASE_DIR/sys/started"; echo schema-A > "$CASE_DIR/db_state"
CASE="output closes after B fails health"
PATH="$FAKEBIN:$PATH" SUDO_USER="$(whoami)" CAPTUA_UPDATE_HEALTH_TIMEOUT=0 FAKE_HEALTHY_VERSIONS=A \
    bash -c 'bash "$PROJECT_ROOT/scripts/update.sh" --yes </dev/null 2>&1; echo $? > "$CASE_DIR/rc"' \
    | awk '/did not come up/ {exit}'
for i in $(seq 1 50); do [ -s "$CASE_DIR/rc" ] && break; perl -e 'select(undef,undef,undef,0.1)'; done
eq "$(cat "$CASE_DIR/rc")" 1 "exit status (not killed by SIGPIPE)"
marker_has "kind: started-failed"
eq "$(grep -cv '^[a-z-]*: ' "$CAPTUA_TEST_STATE/$MARKER_REL")" 0 "the record holds only its fields (no output leaked into it)"
if [ -e "$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment" ]; then ok "the start flag exists"; else fail "no start flag"; fi
inactive
if ls "$CAPTUA_TEST_STATE/backups"/update-failure-*.log >/dev/null 2>&1 \
   && grep -q "UPDATE FAILED after the new version was started" "$CAPTUA_TEST_STATE/backups"/update-failure-*.log; then
    ok "the trap's output is in the failure log"
else
    fail "no failure log with the trap's output"
fi

# ── A flag without a record ──────────────────────────────────────────────
CASE_DIR="$WORK/cases/record_cannot_be_written_before_the_migration"; mkdir -p "$CASE_DIR"
export CAPTUA_TEST_STATE="$CASE_DIR/state"
mkdir -p "$CAPTUA_TEST_STATE/backups/unresolved-deployment.tmp"   # blocks the record's write
run_case "record cannot be written before the migration" --yes
eq "$RC" 1 "exit status"
has "not migrating without them"
unlogged "pixi run db-upgrade"
if [ -e "$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment" ]; then fail "the start flag remains"; else ok "the start flag is removed"; fi
started "A A "
active
has "back online on the previous version"
rmdir "$CAPTUA_TEST_STATE/backups/unresolved-deployment.tmp"

run_case "flag without a record" --yes
mkdir -p "$CAPTUA_TEST_STATE/etc-captua"; : > "$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment"
CASE="flag without a record: update.sh refuses"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 1 "exit status"
has "exists without its record"
has "sudo rm $CAPTUA_TEST_STATE/etc-captua/unresolved-deployment"
unlogged "git"

# ── The pull path with no deploy record: the rollback target is recorded ─
CASE_DIR="$WORK/cases/pull-no-record"; mkdir -p "$CASE_DIR/sys" "$CASE_DIR/docker"; export CASE_DIR
PROJECT_ROOT="$CASE_DIR/captua"; export PROJECT_ROOT; cp -R "$TEMPLATE" "$PROJECT_ROOT"
export CAPTUA_TEST_STATE="$CASE_DIR/state"; mkdir -p "$CAPTUA_TEST_STATE/backups"
touch "$CASE_DIR/sys/active" "$CASE_DIR/docker/db_running" "$CASE_DIR/docker/known_$OLD_IMG"
echo "$OLD_IMG" > "$CASE_DIR/docker/tag_captua-frontend_latest"; echo "$OLD_IMG" > "$CASE_DIR/docker/frontend_container"
echo A > "$CASE_DIR/sys/started"; echo schema-A > "$CASE_DIR/db_state"
CASE="pull path, no deploy record, migration and restore fail"
FAKE_MIGRATE_FAIL=1 FAKE_RESTORE_FAIL=1 run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 1 "exit status"
eq "$(cat "$CAPTUA_TEST_STATE/backups/pre-update-SHA" 2>/dev/null)" "$SHA_A" "pre-update-SHA names the commit restored to"
marker_has "kind: restore-failed"
CASE="pull path, no deploy record: the rollback completes"
run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
head_is "$SHA_A" A
db_is restored
no_marker
active

# ── A refused restore has its own kind ───────────────────────────────────
FAKE_MIGRATE_FAIL=1 FAKE_PGREP_STUCK_AFTER_MIGRATE=1 run_case "restore refused, its record" --yes
marker_has "kind: restore-refused"
marker_has "code-commit: $SHA_A"
CASE="restore refused, its record: update.sh refuses"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
has "the database restore was"
has "nothing was dropped"
hasnt "may be empty or partly restored"
CASE="restore refused, its record: --resolve-forward refuses"
run_again "$PROJECT_ROOT/scripts/update.sh" --resolve-forward
eq "$RC" 1 "exit status"
has "kind: restore-refused"

# ── --resolve-forward --no-start ─────────────────────────────────────────
FAKE_HEALTHY_VERSIONS="A" run_case "resolve forward without starting" --yes
CASE="resolve forward without starting: resolve"
FAKE_KIOSK=1 run_again "$PROJECT_ROOT/scripts/update.sh" --resolve-forward --no-start
eq "$RC" 0 "exit status"
no_marker
inactive
unlogged "systemctl start"
unlogged "pkill"
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_B" "last-deployed-SHA names B"
if [ -e "$CAPTUA_TEST_STATE/backups/last-deployed-frontend" ]; then fail "a frontend record remains"; else ok "no frontend record for an unstarted version"; fi
has "Deploy the fixed version"
CASE="resolve forward without starting: an ordinary update then runs"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 0 "exit status"
has "Update complete!"
active
CASE="--no-start alone"
run_again "$PROJECT_ROOT/scripts/update.sh" --no-start
eq "$RC" 2 "exit status"

# ── The start guard cannot be put in place: no migration, no DROP ──────────
for blocker in etc-captua systemd/captua.service.d; do
    name="guard blocked by $blocker"
    CASE_DIR="$WORK/cases/$(echo "$name" | tr ' /' '__')"; mkdir -p "$CASE_DIR/state/$(dirname "$blocker")"
    : > "$CASE_DIR/state/$blocker"      # a file where a directory must go
    FAKE_MIGRATE_FAIL=1 run_case "$name" --yes
    eq "$RC" 1 "exit status"
    has "not migrating without them"
    unlogged "pixi run db-upgrade"
    unlogged "psql DROP"
    db_is schema-A
    no_marker
    head_is "$SHA_A" A
    started "A A "
    active
done

# The drop-in's directory blocked only once the migration has run.
CASE_DIR="$WORK/cases/guard-at-drop"; mkdir -p "$CASE_DIR/sys" "$CASE_DIR/docker"; export CASE_DIR
PROJECT_ROOT="$CASE_DIR/captua"; export PROJECT_ROOT; cp -R "$TEMPLATE" "$PROJECT_ROOT"
export CAPTUA_TEST_STATE="$CASE_DIR/state"; mkdir -p "$CAPTUA_TEST_STATE/backups"
echo "$SHA_A" > "$CAPTUA_TEST_STATE/backups/last-deployed-SHA"
touch "$CASE_DIR/sys/active" "$CASE_DIR/docker/db_running" "$CASE_DIR/docker/known_$OLD_IMG"
echo "$OLD_IMG" > "$CASE_DIR/docker/tag_captua-frontend_latest"; echo "$OLD_IMG" > "$CASE_DIR/docker/frontend_container"
echo A > "$CASE_DIR/sys/started"; echo schema-A > "$CASE_DIR/db_state"
CASE="guard fails at the restore's DROP"
FAKE_MIGRATE_FAIL=1 FAKE_BLOCK_GUARD_ON_MIGRATE=1 run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 1 "exit status"
unlogged "psql DROP"
db_is migrated
marker_has "kind: restore-refused"
marker_has "refused-because: the start guard (flag or drop-in) could not be put in place"
has "nothing was dropped"
inactive

# ── The restore target when last-deployed-SHA does not resolve ──────────────
FAKE_HEALTHY_VERSIONS="A" run_case "deploy record that is not a commit" --yes   # builds the case
rm -rf "$CASE_DIR"; mkdir -p "$CASE_DIR/sys" "$CASE_DIR/docker"
cp -R "$TEMPLATE" "$PROJECT_ROOT"; mkdir -p "$CAPTUA_TEST_STATE/backups"
echo "0000000000000000000000000000000000000000" > "$CAPTUA_TEST_STATE/backups/last-deployed-SHA"
touch "$CASE_DIR/sys/active" "$CASE_DIR/docker/db_running" "$CASE_DIR/docker/known_$OLD_IMG"
echo "$OLD_IMG" > "$CASE_DIR/docker/tag_captua-frontend_latest"; echo "$OLD_IMG" > "$CASE_DIR/docker/frontend_container"
echo A > "$CASE_DIR/sys/started"; echo schema-A > "$CASE_DIR/db_state"
CASE="deploy record that is not a commit: started-failed"
FAKE_HEALTHY_VERSIONS="A" run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 1 "exit status"
marker_has "restore-target: $SHA_A"
eq "$(cat "$CAPTUA_TEST_STATE/backups/pre-update-SHA")" "$SHA_A" "pre-update-SHA agrees with the record"
CASE="deploy record that is not a commit: the rollback accepts the record"
run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
head_is "$SHA_A" A
no_marker

# ── A staged change is a modified checkout ─────────────────────────────────
# Restore target A is already checked out (--no-pull, a redeploy), but a
# change to backend/pixi.lock is staged during the pixi install: the restore
# must not certify "still on A".
FAKE_STAGE_ON_INSTALL=1 CAPTUA_UPDATE_FAIL_AT=pixi run_case "staged change at the restore" --no-pull --yes
eq "$RC" 1 "exit status"
hasnt "code: still on $SHA_A"
has "code: the checkout has modified tracked files"
eq "$(git -C "$PROJECT_ROOT" diff --cached --name-only)" "backend/pixi.lock" "the staged change was not discarded"

FAKE_HEALTHY_VERSIONS="A" run_case "resolve forward with a staged change" --yes
echo "staged edit" >> "$PROJECT_ROOT/backend/pixi.lock"; g -C "$PROJECT_ROOT" add backend/pixi.lock
git -C "$PROJECT_ROOT" show HEAD:backend/pixi.lock > "$PROJECT_ROOT/backend/pixi.lock"
CASE="resolve forward with a staged change: resolve"
run_again "$PROJECT_ROOT/scripts/update.sh" --resolve-forward
eq "$RC" 1 "exit status"
has "The checkout has modified tracked files"
hasnt "Recorded $SHA_B as the deployed version"
if [ -e "$CAPTUA_TEST_STATE/$MARKER_REL" ]; then ok "the record stays"; else fail "the record was removed"; fi
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_A" "last-deployed-SHA still names A"

FAKE_HEALTHY_VERSIONS="A" run_case "rollback with a staged change" --yes
echo "staged edit" >> "$PROJECT_ROOT/backend/pixi.lock"; g -C "$PROJECT_ROOT" add backend/pixi.lock
git -C "$PROJECT_ROOT" show HEAD:backend/pixi.lock > "$PROJECT_ROOT/backend/pixi.lock"
CASE="rollback with a staged change: the rollback"
run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 1 "exit status"
has "has local changes"
unlogged "psql DROP"
if [ -e "$CAPTUA_TEST_STATE/$MARKER_REL" ]; then ok "the record stays"; else fail "the record was removed"; fi

# ── A rollback from an external dump on a unit with no backups directory ───
# setup_bare_unit <dir-name>: a unit at A, running, whose state directory has
# no backups/ at all (never updated by a script that creates it).
setup_bare_unit() {
    CASE_DIR="$WORK/cases/$1"; mkdir -p "$CASE_DIR/sys" "$CASE_DIR/docker"; export CASE_DIR
    PROJECT_ROOT="$CASE_DIR/captua"; export PROJECT_ROOT; cp -R "$TEMPLATE" "$PROJECT_ROOT"
    export CAPTUA_TEST_STATE="$CASE_DIR/state"; mkdir -p "$CAPTUA_TEST_STATE"
    touch "$CASE_DIR/sys/active" "$CASE_DIR/docker/db_running" "$CASE_DIR/docker/known_$OLD_IMG"
    echo "$OLD_IMG" > "$CASE_DIR/docker/tag_captua-frontend_latest"; echo "$OLD_IMG" > "$CASE_DIR/docker/frontend_container"
    echo A > "$CASE_DIR/sys/started"; echo schema-A > "$CASE_DIR/db_state"
    { echo "-- an external dump of the database at schema A"; seq 1 300; } | gzip > "$CASE_DIR/external.sql.gz"
    : > "$CASE_DIR/log"
}
setup_bare_unit external-dump-no-backups
CASE="external dump, no backups directory"
run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$CASE_DIR/external.sql.gz"
eq "$RC" 0 "exit status"
db_is restored
if grep -q "an external dump" "$CASE_DIR/restored.sql" 2>/dev/null; then ok "the external dump was loaded"; else fail "the external dump was not loaded"; fi
if [ -d "$CAPTUA_TEST_STATE/backups" ]; then ok "backups directory created"; else fail "no backups directory"; fi
eq "$(stat -c %a "$CAPTUA_TEST_STATE/backups" 2>/dev/null || stat -f %Lp "$CAPTUA_TEST_STATE/backups")" 700 "backups directory is mode 700, as update.sh makes it"
no_marker
if [ -e "$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment" ]; then fail "a start flag remains"; else ok "no start flag"; fi
active

setup_bare_unit external-dump-backups-blocked
: > "$CAPTUA_TEST_STATE/backups"        # a file where the directory must go
CASE="external dump, backups directory cannot be created"
run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$CASE_DIR/external.sql.gz"
eq "$RC" 1 "exit status"
has "is not a directory"
unlogged "systemctl stop"
unlogged "psql DROP"
db_is schema-A
active
if [ -e "$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment" ]; then fail "a start flag was created"; else ok "no start flag"; fi

# ── --no-pull checks the checkout before anything changes ──────────────────
# nothing_changed: the refusal came before 0a's tag, the build, the stop, any
# record, and the unit still runs A on schema A.
nothing_changed() {
    hasnt "The update failed; restoring"
    unlogged "docker tag"
    unlogged "build frontend"
    unlogged "systemctl stop"
    unlogged "pixi install"
    db_is "${DB_BEFORE:-schema-A}"
    no_marker
    active
}
for where in root backend staged; do
    run_case "--no-pull with a modified tracked file ($where)" --no-pull --yes   # builds the case
    case "$where" in
        root)    echo "hand edit" >> "$PROJECT_ROOT/README" ;;
        backend) echo "hand edit" >> "$PROJECT_ROOT/backend/pixi.lock" ;;
        staged)  echo "hand edit" >> "$PROJECT_ROOT/README"; g -C "$PROJECT_ROOT" add README
                      git -C "$PROJECT_ROOT" show HEAD:README > "$PROJECT_ROOT/README" ;;
    esac
    DB_BEFORE="$(cat "$CASE_DIR/db_state")"
    CASE="--no-pull with a modified tracked file ($where): run"
    run_again "$PROJECT_ROOT/scripts/update.sh" --no-pull --yes
    eq "$RC" 1 "exit status"
    has "✗ --no-pull: the checkout has modified tracked files"
    has "git -C $PROJECT_ROOT status --short"
    nothing_changed
done

# Index flags that hide a tracked file's edits from git: each kind, on a file
# at the root and on one in backend/, with the file edited behind the flag.
for flag in assume-unchanged skip-worktree; do
    for where in root backend; do
        run_case "--no-pull with $flag ($where)" --no-pull --yes   # builds the case
        case "$where" in
            root)    file=README ;;
            backend) file=backend/pixi.lock ;;
        esac
        g -C "$PROJECT_ROOT" update-index "--$flag" "$file"
        echo "edit behind the flag" >> "$PROJECT_ROOT/$file"
        DB_BEFORE="$(cat "$CASE_DIR/db_state")"
        CASE="--no-pull with $flag ($where): run"
        run_again "$PROJECT_ROOT/scripts/update.sh" --no-pull --yes
        eq "$RC" 1 "exit status"
        has "✗ --no-pull: tracked files are marked assume-unchanged or skip-worktree"
        case "$flag" in
            assume-unchanged) has "      h $file" ;;
            skip-worktree)    has "      S $file" ;;
        esac
        has "update-index --no-assume-unchanged --no-skip-worktree <file>"
        nothing_changed
    done
done

run_case "--no-pull downgrade" --no-pull --yes   # builds the case: unit at A
echo "$SHA_B" > "$CAPTUA_TEST_STATE/backups/last-deployed-SHA"
DB_BEFORE="$(cat "$CASE_DIR/db_state")"
CASE="--no-pull downgrade: run"
run_again "$PROJECT_ROOT/scripts/update.sh" --no-pull --yes
eq "$RC" 1 "exit status"
has "✗ --no-pull: the code checked out ($SHA_A) does not descend from the version"
has "this unit last deployed ($SHA_B)"
has "rollback-update.sh"
nothing_changed

DB_BEFORE=""
run_case "--no-pull redeploy of the same commit" --no-pull --yes
eq "$RC" 0 "exit status"
has "Update complete!"
hasnt "✗ --no-pull"

setup_no_pull_case "no-pull-forward" "$SHA_A"
CASE="--no-pull forward from the deployed commit"
run_no_pull
eq "$RC" 0 "exit status"
head_is "$SHA_B" B
hasnt "✗ --no-pull"

# On the pull path a local modification is set aside, not refused.
run_case "pull path with a modified tracked file" --yes   # builds the case
echo "hand edit" >> "$PROJECT_ROOT/README"
CASE="pull path with a modified tracked file: run"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 0 "exit status"
has "locally modified files"
hasnt "✗ --no-pull"

# ── rollback-update.sh: volumes the restored dump would cut off from files ─
STEMS_FILE_REL="backups/rollback-stems-at-risk"
# stem_case <name>: a successful update (its dump is the one the rollback
# restores), with volume 7 "Libro 7" stemmed libro-7 in the current database
# and its directory under the projects root. FAKE_DUMP_* in the caller's
# environment shape the dump.
stem_case() {
    run_case "$1" --yes
    mkdir -p "$CAPTUA_TEST_STATE/projects/libro-7/captures"
    DB_BEFORE="$(cat "$CASE_DIR/db_state")"
}
STEMMED_7='7\tLibro 7\tlibro-7'
stems_untouched() {
    unlogged "systemctl stop"
    unlogged "psql DROP"
    db_is "$DB_BEFORE"
    no_marker
    if [ -e "$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment" ]; then fail "a start flag exists"; else ok "no start flag"; fi
    active
}
list_has() { if grep -qxF -e "$(printf '%b' "$1")" "$CAPTUA_TEST_STATE/$STEMS_FILE_REL" 2>/dev/null; then ok "the list file has: $1"; else fail "the list file lacks: $1"; fi; }
# Volume 7 in the dump with its stem, one record, and images as given.
DUMP_7='7\tLibro 7\t\\N\tlibro-7\t2026-10-01 00:00:00'
RECORDS_7='70\tFolio 1\t7\tsingle'
OLD_PATH='@STATE@/projects/rionegro/libro-7/images/main/libro-7-img_0001.jpg'
NEW_PATH='@STATE@/projects/libro-7/captures/libro-7-img_0001.jpg'

# The first 0.1.0 install at an archive: the volume had its stem already,
# the backup was taken before the layout pass moved its files into
# <stem>/captures/ and rewrote the paths. Same stem, paths gone.
FAKE_DUMP_COLLECTIONS="$DUMP_7" FAKE_DUMP_RECORDS="$RECORDS_7" \
FAKE_DUMP_RECORD_IMAGES="700\t70\tlibro-7-img_0001.jpg\t$OLD_PATH\tjpg\tt\t\\N\t\\N" \
    stem_case "backup from before the layout move, same stem"
mkdir -p "$CAPTUA_TEST_STATE/projects/libro-7/captures"; : > "$CAPTUA_TEST_STATE/projects/libro-7/captures/libro-7-img_0001.jpg"
CASE="backup from before the layout move, same stem: the rollback"
FAKE_STEMMED="$STEMMED_7" run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
eq "$RC" 1 "exit status"
has "✗ Restoring this backup may cut volumes off from their files:"
has "id 7  \"Libro 7\"  stem libro-7: 1 of 1 images not on disk, e.g. $CAPTUA_TEST_STATE/projects/rionegro/libro-7/images/main/libro-7-img_0001.jpg"
has "--accept-lost-stems"
hasnt "some of them may be safe"
stems_untouched
eq "$(stat -c %a "$CAPTUA_TEST_STATE/$STEMS_FILE_REL" 2>/dev/null || stat -f %Lp "$CAPTUA_TEST_STATE/$STEMS_FILE_REL")" 600 "the list file is mode 600"
list_has "id\tname\tfilename_stem\timages_missing\timages_total\texample"
list_has "7\tLibro 7\tlibro-7\t1\t1\t$CAPTUA_TEST_STATE/projects/rionegro/libro-7/images/main/libro-7-img_0001.jpg"
if grep -qx "# accepted: no" "$CAPTUA_TEST_STATE/$STEMS_FILE_REL"; then ok "the list file says not accepted"; else fail "the list file does not say not accepted"; fi
if grep -qx "# dump: $(dump_name)" "$CAPTUA_TEST_STATE/$STEMS_FILE_REL"; then ok "the list file names the dump"; else fail "the list file does not name the dump"; fi
if grep -qx "# dump-check: per image" "$CAPTUA_TEST_STATE/$STEMS_FILE_REL"; then ok "the list file says per image"; else fail "the list file does not say per image"; fi

CASE="backup from before the layout move, same stem: accepted"
FAKE_STEMMED="$STEMMED_7" run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes --accept-lost-stems "$(dump_name)"
eq "$RC" 0 "exit status"
has "--accept-lost-stems: rolling back anyway"
db_is restored
if grep -qx "# accepted: yes (--accept-lost-stems)" "$CAPTUA_TEST_STATE/$STEMS_FILE_REL"; then ok "the list file says accepted"; else fail "the list file does not say accepted"; fi
active

FAKE_DUMP_COLLECTIONS="$DUMP_7" FAKE_DUMP_RECORDS="$RECORDS_7" \
FAKE_DUMP_RECORD_IMAGES="700\t70\tlibro-7-img_0001.jpg\t$OLD_PATH\tjpg\tt\t\\N\t\\N" \
    stem_case "accepted, killed after the DROP"
CASE="accepted, killed after the DROP: the rollback"
FAKE_STEMMED="$STEMMED_7" FAKE_KILL_ON_DROP=1 run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes --accept-lost-stems "$(dump_name)"
marker_has "kind: restore-failed"
marker_has "lost-stems-accepted: $CAPTUA_TEST_STATE/$STEMS_FILE_REL"

# Every image the backup records is where it says: nothing at risk.
FAKE_DUMP_COLLECTIONS="$DUMP_7" FAKE_DUMP_RECORDS="$RECORDS_7" \
FAKE_DUMP_RECORD_IMAGES="700\t70\tlibro-7-img_0001.jpg\t$NEW_PATH\tjpg\tt\t\\N\t\\N" \
    stem_case "backup whose paths all exist"
: > "$CAPTUA_TEST_STATE/projects/libro-7/captures/libro-7-img_0001.jpg"
CASE="backup whose paths all exist: the rollback"
FAKE_STEMMED="$STEMMED_7" run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
hasnt "may cut volumes off"
db_is restored

# Mixed: volume 7 intact, volume 8 not; a freed master missing on disk is
# stored offsite and does not count; an image with no volume is reported.
FAKE_DUMP_COLLECTIONS="$DUMP_7\n8\tLibro 8\t\\N\tlibro-8\t2026-10-01 00:00:00" \
FAKE_DUMP_RECORDS="$RECORDS_7\n80\tFolio 1\t8\tsingle\n81\tFolio 2\t8\tsingle\n90\tLoose\t\\N\tsingle" \
FAKE_DUMP_RECORD_IMAGES="700\t70\ta.jpg\t$NEW_PATH\tjpg\tt\t\\N\t\\N\n701\t70\tb.jpg\t@STATE@/projects/libro-7/captures/freed.jpg\tjpg\tt\t2026-10-02 00:00:00\t12345\n800\t80\tc.jpg\t@STATE@/projects/libro-8/captures/c.jpg\tjpg\tt\t\\N\t\\N\n801\t81\td.jpg\t@STATE@/projects/old/libro-8/d.jpg\tjpg\tt\t\\N\t\\N\n802\t81\te.jpg\t@STATE@/projects/old/libro-8/e.jpg\tjpg\tf\t\\N\t\\N\n900\t90\tf.jpg\t@STATE@/projects/loose/f.jpg\tjpg\tt\t\\N\t\\N" \
    stem_case "mixed volumes"
: > "$CAPTUA_TEST_STATE/projects/libro-7/captures/libro-7-img_0001.jpg"
mkdir -p "$CAPTUA_TEST_STATE/projects/libro-8/captures"; : > "$CAPTUA_TEST_STATE/projects/libro-8/captures/c.jpg"
CASE="mixed volumes: the rollback"
FAKE_STEMMED="$STEMMED_7\n8\tLibro 8\tlibro-8" run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
eq "$RC" 1 "exit status"
has "id 8  \"Libro 8\"  stem libro-8: 2 of 3 images not on disk, e.g. $CAPTUA_TEST_STATE/projects/old/libro-8/d.jpg"
has "no volume: 1 of 1 images not on disk, e.g. $CAPTUA_TEST_STATE/projects/loose/f.jpg"
hasnt "id 7  \"Libro 7\""
list_has "8\tLibro 8\tlibro-8\t2\t3\t$CAPTUA_TEST_STATE/projects/old/libro-8/d.jpg"
list_has "-\t(no volume)\t-\t1\t1\t$CAPTUA_TEST_STATE/projects/loose/f.jpg"
stems_untouched

# A dump from an older schema, without master_freed_at: its paths are still
# checked.
FAKE_DUMP_OLD_IMAGES_SCHEMA=1 FAKE_DUMP_COLLECTIONS="$DUMP_7" FAKE_DUMP_RECORDS="$RECORDS_7" \
FAKE_DUMP_RECORD_IMAGES="700\t70\tlibro-7-img_0001.jpg\t$OLD_PATH\tjpg" \
    stem_case "older image schema in the dump"
CASE="older image schema in the dump: the rollback"
FAKE_STEMMED="$STEMMED_7" run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
eq "$RC" 1 "exit status"
has "stem libro-7: 1 of 1 images not on disk"
stems_untouched

# The second signal: a volume with a stem directory that the backup lacks.
stem_case "volume the backup does not have"
CASE="volume the backup does not have: the rollback"
FAKE_STEMMED="$STEMMED_7" run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
eq "$RC" 1 "exit status"
has "id 7  \"Libro 7\"  stem libro-7: not in the backup; its files are in $CAPTUA_TEST_STATE/projects/libro-7"
list_has "7\tLibro 7\tlibro-7\tnot-in-backup\t-\t$CAPTUA_TEST_STATE/projects/libro-7"
stems_untouched

stem_case "volume the backup does not have, directory absent"
rm -rf "$CAPTUA_TEST_STATE/projects/libro-7"
CASE="volume the backup does not have, directory absent: the rollback"
FAKE_STEMMED="$STEMMED_7" run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
hasnt "may cut volumes off"
db_is restored

stem_case "volume the backup does not have, under the storage override"
rm -rf "$CAPTUA_TEST_STATE/projects/libro-7"
mkdir -p "$CASE_DIR/drive/libro-7"
printf '{\n  "projects_root": "%s"\n}\n' "$CASE_DIR/drive" > "$CAPTUA_TEST_STATE/storage-override.json"
CASE="volume the backup does not have, under the storage override: the rollback"
FAKE_STEMMED="$STEMMED_7" run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
eq "$RC" 1 "exit status"
has "its files are in $CASE_DIR/drive/libro-7"
stems_untouched

# Relative roots resolve as the backend resolves them, against its working
# directory, <project>/backend (start.sh cds there), not the project root.
# A copy of the directory under the project root is not what the backend
# uses, and is placed there to show it is not the one found.
for rel in projects-root data-dir override; do
    stem_case "volume the backup does not have, relative $rel"
    rm -rf "$CAPTUA_TEST_STATE/projects/libro-7"
    case "$rel" in
        projects-root) printf 'PROJECTS_ROOT=rel/projects\n' > "$PROJECT_ROOT/.env"; found="$PROJECT_ROOT/backend/rel/projects/libro-7" ;;
        data-dir)      printf 'CAPTUA_DATA_DIR=rel/data\n' > "$PROJECT_ROOT/.env"; found="$PROJECT_ROOT/backend/rel/data/projects/libro-7" ;;
        override)      printf '{\n  "projects_root": "rel/drive"\n}\n' > "$CAPTUA_TEST_STATE/storage-override.json"; found="$PROJECT_ROOT/backend/rel/drive/libro-7" ;;
    esac
    mkdir -p "$found"
    # The script names it from its own normalised project root.
    found="$(cd "$PROJECT_ROOT" && pwd)${found#"$PROJECT_ROOT"}"
    case "$rel" in
        projects-root) mkdir -p "$PROJECT_ROOT/rel/projects/libro-7" ;;
        data-dir)      mkdir -p "$PROJECT_ROOT/rel/data/projects/libro-7" ;;
        override)      mkdir -p "$PROJECT_ROOT/rel/drive/libro-7" ;;
    esac
    CASE="volume the backup does not have, relative $rel: the rollback"
    FAKE_STEMMED="$STEMMED_7" run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
    eq "$RC" 1 "exit status"
    has "id 7  \"Libro 7\"  stem libro-7: not in the backup; its files are in $found"
    stems_untouched
done

# The fallback: the dump's images cannot be read.
FAKE_DUMP_NO_IMAGES=1 FAKE_DUMP_COLLECTIONS="$DUMP_7" stem_case "dump without readable images"
CASE="dump without readable images: the rollback"
FAKE_STEMMED="$STEMMED_7" run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
eq "$RC" 1 "exit status"
has "some of them may be safe"
has "id 7  \"Libro 7\"  stem libro-7: its files are in $CAPTUA_TEST_STATE/projects/libro-7"
if grep -qx "# dump-check: not possible; every volume with a stem directory is listed" "$CAPTUA_TEST_STATE/$STEMS_FILE_REL"; then ok "the list file says the dump could not be checked"; else fail "the list file does not say so"; fi
list_has "7\tLibro 7\tlibro-7\tunknown\t-\t$CAPTUA_TEST_STATE/projects/libro-7"
stems_untouched

# A current database from before the stem migration, no filename_stem.
FAKE_DUMP_COLLECTIONS="$DUMP_7" FAKE_DUMP_RECORDS="$RECORDS_7" \
FAKE_DUMP_RECORD_IMAGES="700\t70\tlibro-7-img_0001.jpg\t$NEW_PATH\tjpg\tt\t\\N\t\\N" \
    stem_case "current database without filename_stem, paths present"
: > "$CAPTUA_TEST_STATE/projects/libro-7/captures/libro-7-img_0001.jpg"
CASE="current database without filename_stem, paths present: the rollback"
FAKE_NO_STEM_COLUMN=1 run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
hasnt "Could not check the current database"
has "The current database predates file name stems"
db_is restored

FAKE_DUMP_COLLECTIONS="$DUMP_7" FAKE_DUMP_RECORDS="$RECORDS_7" \
FAKE_DUMP_RECORD_IMAGES="700\t70\tlibro-7-img_0001.jpg\t$OLD_PATH\tjpg\tt\t\\N\t\\N" \
    stem_case "current database without filename_stem, paths missing"
CASE="current database without filename_stem, paths missing: the rollback"
FAKE_NO_STEM_COLUMN=1 run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
eq "$RC" 1 "exit status"
hasnt "Could not check the current database"
has "stem libro-7: 1 of 1 images not on disk"
stems_untouched
CASE="current database without filename_stem, paths missing: accepted"
FAKE_NO_STEM_COLUMN=1 run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes --accept-lost-stems "$(dump_name)"
eq "$RC" 0 "exit status"
db_is restored

stem_case "database unreachable"
CASE="database unreachable: the rollback"
FAKE_DB_UNREACHABLE=1 run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
eq "$RC" 1 "exit status"
has "✗ Could not check the current database for volumes with a stem directory"
has "A check that cannot answer is not a clean result"
stems_untouched

stem_case "no collections table in the current database"
CASE="no collections table in the current database: the rollback"
FAKE_STEMMED="$STEMMED_7" FAKE_NO_COLLECTIONS_TABLE=1 run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
has "no volumes table, so no volume can lose its files"
db_is restored

stem_case "db container not running"
rm -f "$CASE_DIR/docker/db_running" "$CASE_DIR/sys/active"
CASE="db container not running: refused"
FAKE_STEMMED="$STEMMED_7" run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
eq "$RC" 1 "exit status"
logged "up -d --no-recreate db"
if [ -f "$CASE_DIR/docker/db_running" ]; then fail "the db container was left running"; else ok "the db container is stopped again"; fi
CASE="db container not running: nothing at risk"
run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
logged "up -d --no-recreate db"

# ── The stem guard and a database an interrupted restore removed ────────────
stem_case "database removed by an interrupted restore"
CASE="database removed by an interrupted restore: the rollback killed at its DROP"
FAKE_KILL_ON_DROP=1 run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$(dump_name)"
marker_has "kind: restore-failed"
CASE="database removed by an interrupted restore: the retry"
FAKE_STEMMED="$STEMMED_7" FAKE_DB_ABSENT=1 run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
has "does not exist: an interrupted restore removed it."
has "It holds no volume, so none can lose its files."
hasnt "Could not check the current database"
db_is restored
no_marker
active

# ── The db container the guard started is stopped on every abort ──────────
# run_tty <reply|EOF> <command...>: run the command on a pseudo-terminal, as
# an operator at the unit would, and answer its confirmation prompt with
# <reply>, or close the input (EOF) so that the read fails. OUT and RC as
# run_again.
run_tty() {
    local answer="$1"; shift
    : > "$CASE_DIR/log"
    OUT="$(PATH="$FAKEBIN:$PATH" SUDO_USER="$(whoami)" CAPTUA_UPDATE_HEALTH_TIMEOUT=0 python3 -I -c '
import os, pty, sys, select, time
answer = sys.argv[1]; argv = sys.argv[2:]
pid, fd = pty.fork()
if pid == 0:
    os.execvp(argv[0], argv)
out = b""; sent = False; deadline = time.time() + 120
while time.time() < deadline:
    r, _, _ = select.select([fd], [], [], 0.2)
    if r:
        try:
            chunk = os.read(fd, 4096)
        except OSError:
            break
        if not chunk:
            break
        out += chunk
    if not sent and b"Proceed with rollback?" in out:
        os.write(fd, b"\x04" if answer == "EOF" else (answer + "\n").encode())
        sent = True
_, status = os.waitpid(pid, 0)
sys.stdout.write(out.decode("utf-8", "replace"))
sys.exit(os.waitstatus_to_exitcode(status))
' "$answer" bash "$@" 2>&1)"
    RC=$?
    echo "$OUT" >> "$CASE_DIR/out"
}
guard_db_stopped() {
    logged "up -d --no-recreate db"
    if [ -f "$CASE_DIR/docker/db_running" ]; then fail "the db container the guard started is still running"; else ok "the db container the guard started is stopped"; fi
}
for abort in no-terminal declined read-fails; do
    stem_case "guard-started db, rollback aborted: $abort"
    rm -f "$CASE_DIR/docker/db_running" "$CASE_DIR/sys/active"
    CASE="guard-started db, rollback aborted: $abort"
    case "$abort" in
        no-terminal) run_again "$PROJECT_ROOT/scripts/rollback-update.sh" "$(dump_name)"
                     has "No terminal to confirm on" ;;
        declined)    run_tty n "$PROJECT_ROOT/scripts/rollback-update.sh" "$(dump_name)"
                     has "Aborted by operator" ;;
        read-fails)  run_tty EOF "$PROJECT_ROOT/scripts/rollback-update.sh" "$(dump_name)" ;;
    esac
    eq "$RC" 1 "exit status"
    guard_db_stopped
    unlogged "psql DROP"
done
stem_case "guard-started db, rollback confirmed"
rm -f "$CASE_DIR/docker/db_running" "$CASE_DIR/sys/active"
CASE="guard-started db, rollback confirmed"
run_tty y "$PROJECT_ROOT/scripts/rollback-update.sh" "$(dump_name)"
eq "$RC" 0 "exit status"
db_is restored
active

# ── One update or rollback at a time ────────────────────────────────────────
run_case "two runs at once" --yes   # builds the case; reset to A below
rm -rf "$CASE_DIR"; mkdir -p "$CASE_DIR/sys" "$CASE_DIR/docker"
cp -R "$TEMPLATE" "$PROJECT_ROOT"
mkdir -p "$CAPTUA_TEST_STATE/backups"; echo "$SHA_A" > "$CAPTUA_TEST_STATE/backups/last-deployed-SHA"
touch "$CASE_DIR/sys/active" "$CASE_DIR/docker/db_running" "$CASE_DIR/docker/known_$OLD_IMG"
echo "$OLD_IMG" > "$CASE_DIR/docker/tag_captua-frontend_latest"; echo "$OLD_IMG" > "$CASE_DIR/docker/frontend_container"
echo A > "$CASE_DIR/sys/started"; echo schema-A > "$CASE_DIR/db_state"
( PATH="$FAKEBIN:$PATH" SUDO_USER="$(whoami)" CAPTUA_UPDATE_HEALTH_TIMEOUT=0 FAKE_SLOW_INSTALL=1 \
    bash "$PROJECT_ROOT/scripts/update.sh" --yes > "$CASE_DIR/out1" 2>&1 </dev/null; echo $? > "$CASE_DIR/rc1" ) &
FIRST=$!
for i in $(seq 1 50); do [ -s "$CAPTUA_TEST_STATE/captua-update.lock" ] && break; perl -e 'select(undef,undef,undef,0.1)'; done
CASE="two runs at once: the second update.sh"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 1 "exit status"
has "Another update or rollback is running (pid"
unlogged "pixi run db-upgrade"
CASE="two runs at once: a rollback meanwhile"
run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$CAPTUA_TEST_STATE/backups/none.sql.gz"
eq "$RC" 1 "exit status"
has "Another update or rollback is running"
wait "$FIRST"
CASE="two runs at once: the first"
eq "$(cat "$CASE_DIR/rc1")" 0 "the first run completed"
CASE="two runs at once: afterwards"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
hasnt "Another update or rollback is running"

# ── The fetch fails: nothing has moved ──────────────────────────────────────
FAKE_BREAK_ORIGIN=1 run_case "fetch fails" --yes
eq "$RC" 1 "exit status"
head_is "$SHA_A" A
db_is schema-A
active
unlogged "systemctl stop"
has "Nothing changed."
no_marker

# ── Before the stop, the code cannot be moved back (no migration) ───────────
# The database and last-deployed-SHA still name A and A is what runs; only the
# checkout is B. No record: a retry is the repair, since its restore target A
# matches the database, and its step 0b sets the modification aside.
FAKE_DIRTY_ON_PIXI_INSTALL=1 CAPTUA_UPDATE_FAIL_AT=pixi run_case "code not restored before the stop" --yes
eq "$RC" 1 "exit status"
head_is "$SHA_B" "B (left in the checkout)"
db_is schema-A
active
unlogged "systemctl stop"
has "The checkout is NOT on the version that is running"
no_marker
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_A" "last-deployed-SHA still names A, which is running"
CASE="code not restored before the stop: a retry"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 0 "exit status"
has "locally modified files"
head_is "$SHA_B" B
db_is migrated
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_B" "last-deployed-SHA names B"

# ── After the stop, before any migration, the code cannot be moved back ─────
FAKE_DIRTY_ON_STOP=1 CAPTUA_UPDATE_FAIL_AT=stopped run_case "code not restored after the stop" --yes
eq "$RC" 1 "exit status"
head_is "$SHA_B" "B (left in the checkout)"
db_is schema-A
inactive
has "The database was not changed by this update"
no_marker
CASE="code not restored after the stop: a retry"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 0 "exit status"
head_is "$SHA_B" B
active
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_B" "last-deployed-SHA names B"

# ── After a migration, the frontend image cannot be put back ────────────────
FAKE_MIGRATE_FAIL=1 FAKE_RETAG_FAIL=1 run_case "frontend not put back after the stop" --yes
eq "$RC" 1 "exit status"
head_is "$SHA_A" A
db_is restored
active
if [ -e "$CAPTUA_TEST_STATE/backups/last-deployed-frontend" ]; then fail "last-deployed-frontend still names A's image"; else ok "last-deployed-frontend removed"; fi
has "frontend record:"
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_A" "last-deployed-SHA names A"
no_marker

# ── Restore fails: the database restore fails ───────────────────────────────
FAKE_MIGRATE_FAIL=1 FAKE_RESTORE_FAIL=1 run_case "database restore fails" --yes
eq "$RC" 1 "exit status"
head_is "$SHA_A" A
started "A "
inactive
has "database: the restore from $(dump_name) FAILED"
has "has NOT been started"
has "--yes $(dump_name)"
hasnt "back online"

# ── Offline: the old pixi environment cannot be reinstalled ─────────────────
FAKE_MIGRATE_FAIL=1 FAKE_PIXI_FAIL_LOCK=lock-A run_case "pixi restore offline" --yes
eq "$RC" 1 "exit status"
head_is "$SHA_A" A
db_is restored
has "THE PIXI ENVIRONMENT COULD NOT BE REINSTALLED"
has "pixi environment: reinstall for the restored lock FAILED"

# ── --no-pull: code put in place by hand, failure after the stop ────────────
CASE_DIR="$WORK/cases/no-pull"
mkdir -p "$CASE_DIR/sys" "$CASE_DIR/docker"
export CASE_DIR
PROJECT_ROOT="$CASE_DIR/captua"; export PROJECT_ROOT
cp -R "$TEMPLATE" "$PROJECT_ROOT"
g -C "$PROJECT_ROOT" fetch origin
g -C "$PROJECT_ROOT" merge --ff-only origin/dev
export CAPTUA_TEST_STATE="$CASE_DIR/state"
mkdir -p "$CAPTUA_TEST_STATE/backups"
echo "$SHA_A" > "$CAPTUA_TEST_STATE/backups/last-deployed-SHA"
touch "$CASE_DIR/sys/active" "$CASE_DIR/docker/db_running" "$CASE_DIR/docker/known_$OLD_IMG"
echo "$OLD_IMG" > "$CASE_DIR/docker/tag_captua-frontend_latest"
echo "$OLD_IMG" > "$CASE_DIR/docker/frontend_container"
echo "A" > "$CASE_DIR/sys/started"
echo "schema-A" > "$CASE_DIR/db_state"
CASE="no-pull, fail after stop"
OUT="$(PATH="$FAKEBIN:$PATH" SUDO_USER="$(whoami)" CAPTUA_UPDATE_HEALTH_TIMEOUT=0 CAPTUA_UPDATE_FAIL_AT=stopped \
    bash "$PROJECT_ROOT/scripts/update.sh" --no-pull --yes 2>&1 </dev/null)"
RC=$?
echo "$OUT" > "$CASE_DIR/out"
eq "$RC" 1 "exit status"
head_is "$SHA_A" A
backend_is A
tag_is "$OLD_IMG" "the old image"
db_is schema-A
started "A A "
active
has "database: untouched"
has "back online on the previous version"
if grep -q "fetch" "$CASE_DIR/log" 2>/dev/null; then fail "--no-pull fetched"; else ok "--no-pull did not fetch"; fi

# ── The rename (6b): in the stopped window, and kept by a restore ──────────
FAKE_DOTENV="$(printf 'HOST_IP=digitool.local\nAPP_ENV=production')" \
    CAPTUA_UPDATE_FAIL_AT=dumped run_case "fails after the rename" --yes
eq "$RC" 1 "exit status"
head_is "$SHA_A" A
db_is schema-A
started "A A "
active
before "provision-hostname --prepare --advisory" "systemctl stop captua"
before "systemctl stop captua" "provision-hostname --switch --advisory"
before "provision-hostname --switch --advisory" "systemctl start captua"
unlogged "--offline"
eq "$(grep '^HOST_IP=' "$PROJECT_ROOT/.env" 2>/dev/null)" "HOST_IP=captua.local" "the restore leaves .env as the rename wrote it"
eq "$(grep -c . "$PROJECT_ROOT/.env" 2>/dev/null)" 2 "and keeps its other line"
eq "$(sed -n 's/^state=//p' "$CAPTUA_TEST_STATE/etc-captua/hostname-switch" 2>/dev/null)" done "the restore leaves the record of the rename"
has "back online on the previous version"

FAKE_SWITCH_FAIL=1 run_case "rename fails" --yes
eq "$RC" 0 "exit status"
head_is "$SHA_B" B
db_is migrated
started "A B "
active
has "The rename to captua did not finish"
has "Update complete!"
hasnt "UPDATE FAILED"

setup_no_pull_case "no-pull-online" "$SHA_A"
CASE="--no-pull: the prepare step still tries apt"
run_no_pull
eq "$RC" 0 "exit status"
head_is "$SHA_B" B
started "A B "
logged "provision-hostname --prepare --advisory"
unlogged "--offline"
logged "provision-hostname --switch --advisory"
has "Update complete!"

setup_no_pull_case "no-pull-offline" "$SHA_A"
CASE="--no-pull --offline: prepare without apt"
run_no_pull --offline
eq "$RC" 0 "exit status"
head_is "$SHA_B" B
logged "provision-hostname --prepare --advisory --offline"
logged "provision-hostname --switch --advisory"
has "Update complete!"

setup_no_pull_case "offline-without-no-pull" "$SHA_A"
CASE="--offline without --no-pull: refused"
OUT="$(PATH="$FAKEBIN:$PATH" SUDO_USER="$(whoami)" bash "$PROJECT_ROOT/scripts/update.sh" --offline --yes 2>&1 </dev/null)"; RC=$?
eq "$RC" 2 "exit status"
has "--offline goes with --no-pull only"
eq "$(cat "$CASE_DIR/log")" "" "nothing run"

# ── The hand-over to the new version's update.sh (NEH-337) ─────────────────
# step_field <name>: a field of the line the new step logged.
step_field() { sed -n "s/^new step ran: .*$1=\([^ ]*\).*/\1/p" "$CASE_DIR/log" | head -n 1; }
count_logged() { grep -c -x -- "$1" "$CASE_DIR/log" 2>/dev/null || true; }

FAKE_UPSTREAM=step run_case "hand-over: a step the new update.sh adds" --yes
eq "$RC" 0 "exit status"
has "Handing over to the new version's update.sh"
logged "new step ran"
head_is "$SHA_STEP" "the step commit"
started "A B "
active
has "Update complete!"
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_STEP" "last-deployed-SHA names the step commit"
eq "$(cat "$CAPTUA_TEST_STATE/backups/pre-update-SHA")" "$SHA_A" "pre-update-SHA names A"
CASE="hand-over: what the new update.sh receives"
eq "$(step_field restore)" "$SHA_A" "the restore target is A"
eq "$(step_field yes)" 1 "--yes reached it"
eq "$(step_field lock)" held "the update lock is held while it runs"
eq "$(step_field lockpid)" "$(step_field pid)" "the lock file names the process running the new update.sh"
eq "$(count_logged "git fetch origin")" 1 "one fetch"
eq "$(count_logged "git merge --ff-only origin/step")" 1 "one fast-forward"
eq "$(printf '%s\n' "$OUT" | grep -c 'Recorded what is running')" 1 "what is running is recorded once"
eq "$(ls "$CASE_DIR/docker" | grep -c '^tag_captua-frontend_pre-update-')" 1 "one pre-update tag of the old image"
no_marker

FAKE_UPSTREAM=step CAPTUA_UPDATE_FAIL_AT=build run_case "hand-over: the new update.sh fails before the stop" --yes
eq "$RC" 1 "exit status"
has "Handing over to the new version's update.sh"
head_is "$SHA_A" A
backend_is A
tag_is "$OLD_IMG" "the old image"
db_is schema-A
started "A "
active
unlogged "systemctl stop"
has "still serving the previous"
no_marker

FAKE_UPSTREAM=step FAKE_MIGRATE_FAIL=1 run_case "hand-over: the new update.sh fails in the migration" --yes
eq "$RC" 1 "exit status"
has "Handing over to the new version's update.sh"
logged "new step ran"
head_is "$SHA_A" A
backend_is A
tag_is "$OLD_IMG" "the old image"
db_is restored
started "A A "
active
no_marker
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_A" "last-deployed-SHA still names A"

FAKE_UPSTREAM=nosupport run_case "hand-over: the new update.sh does not take one" --yes
eq "$RC" 0 "exit status"
hasnt "Handing over"
unlogged "new step ran"
head_is "$SHA_NOSUP" "the commit without hand-over support"
started "A B "
has "Update complete!"
eq "$(count_logged "git fetch origin")" 1 "one fetch"
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_NOSUP" "last-deployed-SHA names it"

FAKE_UNIT_AT="$SHA_A2" FAKE_UPSTREAM=v2 run_case "hand-over: an unknown marker version" --yes
eq "$RC" 1 "exit status"
has "Handing over to the new version's update.sh"
has "update.sh understands: its marker version is '2'"
unlogged "new step ran"
head_is "$SHA_A2" A2
tag_is "$OLD_IMG" "the old image"
db_is schema-A
started "A "
active
unlogged "systemctl stop"
unlogged "compose build"
has "still serving the previous"
no_marker

CAPTUA_UPDATE_HANDOVER=1 CAPTUA_UPDATE_HANDOVER_PID=1 run_case "hand-over: a marker in a run that is not one" --yes
eq "$RC" 1 "exit status"
has "hand-over from update.sh in this process: the marker names process 1"
head_is "$SHA_A" A
unlogged "git fetch"
unlogged "compose build"
unlogged "systemctl stop"
active

# ── A redeploy of the deployed commit records that commit as the target ───
# The second run redeploys B: pre-update-SHA then names B, and its dumps
# are bound to B.
run_case "redeploy" --yes
eq "$RC" 0 "exit status"
eq "$(cat "$CAPTUA_TEST_STATE/backups/pre-update-SHA")" "$SHA_A" "the first run records A"
CASE="redeploy: the second run"
perl -e 'select(undef,undef,undef,1.1)'
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 0 "exit status"
has "Update complete!"
has "Rollback target recorded: $SHA_B"
eq "$(cat "$CAPTUA_TEST_STATE/backups/pre-update-SHA")" "$SHA_B" "pre-update-SHA names B"
case "$(sed -n 's/^dump: //p' "$CAPTUA_TEST_STATE/backups/pre-update-ref")" in
    *".for-$SHA_B.sql.gz") ok "pre-update-ref names this run's dump, bound to B" ;;
    *) fail "pre-update-ref does not name this run's dump" ;;
esac

# ── A run cut off between the exec and the new script's trap ───────────────
# What a signal there leaves: the checkout on the new commit, the previous
# version serving, nothing built, the records as before the run. The next
# ordinary update installs the new commit, from A.
FAKE_UPSTREAM=step run_case "after a hand-over cut off" --yes   # builds the case; reset below
rm -rf "$CASE_DIR"; mkdir -p "$CASE_DIR/sys" "$CASE_DIR/docker"
cp -R "$TEMPLATE" "$PROJECT_ROOT"
g -C "$PROJECT_ROOT" branch --set-upstream-to=origin/step
g -C "$PROJECT_ROOT" merge --ff-only origin/step
mkdir -p "$CAPTUA_TEST_STATE/backups"; echo "$SHA_A" > "$CAPTUA_TEST_STATE/backups/last-deployed-SHA"
printf 'sha: %s\nimage: %s\n' "$SHA_A" "$OLD_IMG" > "$CAPTUA_TEST_STATE/backups/last-deployed-frontend"
touch "$CASE_DIR/sys/active" "$CASE_DIR/docker/db_running" "$CASE_DIR/docker/known_$OLD_IMG"
echo "$OLD_IMG" > "$CASE_DIR/docker/tag_captua-frontend_latest"; echo "$OLD_IMG" > "$CASE_DIR/docker/frontend_container"
echo A > "$CASE_DIR/sys/started"; echo lock-A > "$CASE_DIR/pixi_env"; echo schema-A > "$CASE_DIR/db_state"
CASE="after a hand-over cut off: the next run"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 0 "exit status"
has "code:     $SHA_A"
has "Handing over to the new version's update.sh"
logged "new step ran"
eq "$(step_field restore)" "$SHA_A" "the restore target is A"
head_is "$SHA_STEP" "the step commit"
started "A B "
eq "$(cat "$CAPTUA_TEST_STATE/backups/pre-update-SHA")" "$SHA_A" "pre-update-SHA names A"
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_STEP" "last-deployed-SHA names the step commit"
eq "$(ls "$CAPTUA_TEST_STATE/backups" | grep -c "\.for-$SHA_A\.sql\.gz\$")" 1 "the dump is bound to A"

# ── Recovery state written to disk before the step it guards (NEH-437) ────
# The unresolved record and its flag are durable, then one sync, before the
# migration begins.
CAPTUA_TEST_DURABLE_LOG="$WORK/cases/durable_state_before_the_migration/log" \
    run_case "durable state before the migration" --yes
eq "$RC" 0 "exit status"
before "durable write $CAPTUA_TEST_STATE/etc-captua/unresolved-deployment" "fake sync"
before "durable write $CAPTUA_TEST_STATE/backups/unresolved-deployment" "fake sync"
before "fake sync" "pixi run db-upgrade"
before "durable write $CAPTUA_TEST_STATE/backups/pre-update-SHA" "systemctl stop captua"
before "durable write $CAPTUA_TEST_STATE/backups/pre-update-ref" "systemctl stop captua"
logged "durable write $CAPTUA_TEST_STATE/backups/last-deployed-SHA"
logged "durable write $CAPTUA_TEST_STATE/backups/last-deployed-frontend"

# A write that cannot be made stops the run before the step it guards, and
# says which file. Each case puts a directory where the write's temporary
# file goes.
blocked() {  # blocked <file under the state directory>
    printf 'mkdir -p "$CAPTUA_TEST_STATE/%s.tmp"' "$1"
}
FAKE_PRE="$(blocked backups/pre-update-SHA)" run_case "pre-update-SHA cannot be written" --yes
eq "$RC" 1 "exit status"
has "Could not write $CAPTUA_TEST_STATE/backups/pre-update-SHA"
unlogged "systemctl stop captua"
unlogged "pixi run db-upgrade"
head_is "$SHA_A" A
db_is schema-A
active

FAKE_PRE="$(blocked backups/pre-update-ref)" run_case "pre-update-ref cannot be written" --yes
eq "$RC" 1 "exit status"
has "Could not write $CAPTUA_TEST_STATE/backups/pre-update-ref"
unlogged "systemctl stop captua"
unlogged "pixi run db-upgrade"
head_is "$SHA_A" A
db_is schema-A
active

FAKE_PRE="$(blocked backups/unresolved-deployment)" run_case "the unresolved record cannot be written" --yes
eq "$RC" 1 "exit status"
has "Could not write $CAPTUA_TEST_STATE/backups/unresolved-deployment"
unlogged "pixi run db-upgrade"
head_is "$SHA_A" A
db_is schema-A
started "A A "

FAKE_PRE="$(blocked etc-captua/unresolved-deployment)" run_case "the start flag cannot be written" --yes
eq "$RC" 1 "exit status"
has "Could not create $CAPTUA_TEST_STATE/etc-captua/unresolved-deployment"
unlogged "pixi run db-upgrade"
head_is "$SHA_A" A
db_is schema-A
started "A A "

# After the new version answers /health: without last-deployed-SHA the run
# stops as any failure after the start does, and the record stays.
FAKE_PRE="$(blocked backups/last-deployed-SHA)" run_case "last-deployed-SHA cannot be written" --yes
eq "$RC" 1 "exit status"
has "Could not write $CAPTUA_TEST_STATE/backups/last-deployed-SHA"
hasnt "Update complete!"
marker_has "kind: started-failed"
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_A" "last-deployed-SHA still names A"

# The frontend record is the one write after the start that does not stop
# the run: the version serves, and no record is kept rather than a wrong one.
FAKE_PRE="$(blocked backups/last-deployed-frontend)" run_case "last-deployed-frontend cannot be written" --yes
eq "$RC" 0 "exit status"
has "Update complete!"
has "could not be recorded in"
if [ -e "$CAPTUA_TEST_STATE/backups/last-deployed-frontend" ]; then fail "a frontend record remains"; else ok "no frontend record"; fi

# The rollback: last-deployed-SHA is written before the DROP, and a write
# that fails stops it there.
run_case "rollback: last-deployed-SHA cannot be written" --yes
CASE="rollback: last-deployed-SHA cannot be written: the rollback"
mkdir -p "$CAPTUA_TEST_STATE/backups/last-deployed-SHA.tmp"
run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 1 "exit status"
has "Could not write $CAPTUA_TEST_STATE/backups/last-deployed-SHA"
unlogged "psql DROP"
db_is migrated
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_B" "last-deployed-SHA is not half-written"
CASE="rollback: last-deployed-SHA cannot be written: run again"
rmdir "$CAPTUA_TEST_STATE/backups/last-deployed-SHA.tmp"
run_again "$CAPTUA_TEST_STATE/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 0 "exit status"
db_is restored
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_A" "last-deployed-SHA names A"

run_case "rollback: its record cannot be written" --yes
CASE="rollback: its record cannot be written: the rollback"
mkdir -p "$CAPTUA_TEST_STATE/backups/unresolved-deployment.tmp"
run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --project-root="$PROJECT_ROOT" --yes "$(dump_name)"
eq "$RC" 1 "exit status"
has "Could not write $CAPTUA_TEST_STATE/backups/unresolved-deployment"
unlogged "psql DROP"
db_is migrated

# A write killed between its temporary file and the rename leaves the old
# file as it was. python3 here is the real one with os.rename replaced by a
# SIGKILL of the process.
CASE="durable write killed before the rename"
KDIR="$WORK/cases/killed_write"
mkdir -p "$KDIR/bin" "$KDIR/state"
REAL_PY="$(command -v python3)"
cat > "$KDIR/bin/python3" <<KILLPY
#!/bin/bash
[ "\$1" = -c ] || exec "$REAL_PY" "\$@"
code="\$2"; shift 2
exec "$REAL_PY" -c 'import os, signal, sys
os.rename = lambda *a: os.kill(os.getpid(), signal.SIGKILL)
code = sys.argv[1]; sys.argv = ["-c"] + sys.argv[2:]
exec(compile(code, "<state>", "exec"))' "\$code" "\$@"
KILLPY
chmod +x "$KDIR/bin/python3"
printf '%s\n' "$SHA_A" > "$KDIR/state/last-deployed-SHA"
PATH="$KDIR/bin:$PATH" bash -c '. "$1/captua-names.sh"; . "$1/captua-rename.sh"; state_write 644 "$2" "$3"' \
    _ "$SCRIPTS" "$KDIR/state/last-deployed-SHA" "$SHA_B"$'\n' >/dev/null 2>&1
krc=$?
if [ "$krc" -ne 0 ]; then ok "the write fails (status $krc)"; else fail "the write returned 0"; fi
eq "$(cat "$KDIR/state/last-deployed-SHA")" "$SHA_A" "the old file is intact"
CASE="durable write killed before the rename: the next write"
bash -c '. "$1/captua-names.sh"; . "$1/captua-rename.sh"; state_write 644 "$2" "$3"' \
    _ "$SCRIPTS" "$KDIR/state/last-deployed-SHA" "$SHA_B"$'\n'
eq "$(cat "$KDIR/state/last-deployed-SHA")" "$SHA_B" "replaces the file"
if [ -e "$KDIR/state/last-deployed-SHA.tmp" ]; then fail "the temporary file is left"; else ok "no temporary file is left"; fi

# ── The test-only switch refuses an unknown point ───────────────────────────
CAPTUA_UPDATE_FAIL_AT=nowhere run_case "unknown failure point" --yes
eq "$RC" 2 "exit status"
head_is "$SHA_A" A
has "is not a failure point"

echo ""
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
