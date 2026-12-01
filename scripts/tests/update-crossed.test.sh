#!/bin/bash
# Tests for scripts/update.sh and scripts/rollback-update.sh in the merged
# layout, where frontend/ and backend/ are folders of one repository: the
# install that follows a crossing (the record /etc/captua/crossing, from step
# crossed through the install's phases installing, migrating, starting and
# checkpointed), the refusals before and after it, an ordinary update with
# no record, and the binding of each dump to its restore commit.
#
#   bash scripts/tests/update-crossed.test.sh
#
# update.sh is run whole, against a real git checkout built in a temporary
# directory: one repository with commits O (the version deployed before the
# crossing), C (the version the crossing checked out) and D (a later one on
# the remote). For a crossed case the checkout root is at C, a checkout at O
# stands at <root>.pre-merge, the unresolved-deployment flag and its drop-in
# are set, and the record names both directories by identity. The script
# under test is committed into that fixture with /var/lib/captua, /etc/captua and
# /etc/systemd/system pointed at the case's state directory (the same
# substitution update-restore.test.sh makes), and its inode generations
# read from the fake reader (CROSS_GEN_READER=fake: generation 1 for every
# directory). Everything else it calls is a fake, first on PATH, the same
# fakes update-restore.test.sh describes, with findmnt added: every path is
# on the filesystem test-uuid, mounted at /. A signal "at a phase" is sent
# by a fake to the update.sh whose pid is in the update lock file.
#
# Version: 0.4.0

set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(dirname "$HERE")"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/update-crossed-test.XXXXXX")"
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
# FAKE_KILL_ON_HEALTH: a power cut while update.sh waits for C's /health.
if [ -n "${FAKE_KILL_ON_HEALTH:-}" ] && grep -qx C "$CASE_DIR/sys/started" 2>/dev/null; then
    kill -KILL "$(head -n 1 "$CAPTUA_TEST_STATE/captua-update.lock")"; exit 7
fi
S="$CASE_DIR/sys"
[ -f "$S/active" ] || exit 7
last="$(tail -n 1 "$S/started" 2>/dev/null)"
UPD="$(head -n 1 "$CAPTUA_TEST_STATE/captua-update.lock" 2>/dev/null)"
# Hooks on the new version's first health check (C, the crossing's target):
#   FAKE_TERM_ON_HEALTH    SIGTERM to update.sh
#   FAKE_BLOCK_FLAG        a directory at the flag's temporary name, so the
#                          flag cannot be set again
#   FAKE_BLOCK_RECORD      a directory at the record's temporary name, so the
#                          checkpointed phase cannot be written
if [ "$last" = C ] && [ ! -f "$CASE_DIR/health_hooked" ]; then
    touch "$CASE_DIR/health_hooked"
    [ -z "${FAKE_BLOCK_FLAG:-}" ] || mkdir -p "$CAPTUA_TEST_STATE/etc-captua/unresolved-deployment.tmp"
    [ -z "${FAKE_BLOCK_RECORD:-}" ] || mkdir -p "$CAPTUA_TEST_STATE/etc-captua/crossing.tmp"
    [ -z "${FAKE_TERM_ON_HEALTH:-}" ] || { kill -TERM "$UPD"; exit 7; }
fi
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
        # FAKE_DAMAGE_RECORD_ON_INSTALL: the crossing record loses its target
        # line while the install runs; the damaged record is kept aside.
        if [ -n "${FAKE_DAMAGE_RECORD_ON_INSTALL:-}" ] && [ -f "$CAPTUA_TEST_STATE/etc-captua/crossing" ]; then
            grep -v '^target ' "$CAPTUA_TEST_STATE/etc-captua/crossing" > "$CASE_DIR/damaged"
            cat "$CASE_DIR/damaged" > "$CAPTUA_TEST_STATE/etc-captua/crossing"
        fi
        if [ -n "${FAKE_DIRTY_ON_PIXI_INSTALL:-}" ] && [ ! -f "$CASE_DIR/dirtied" ]; then
            echo "hand edit" >> "$PROJECT_ROOT/README"; touch "$CASE_DIR/dirtied"
        fi ;;
    run)
        if [ "$2" = alembic ] && [ "$3" = heads ]; then
            echo "${FAKE_ALEMBIC_HEAD:-rev-B} (head)"
        fi
        if [ "$2" = db-upgrade ]; then
            # The crossing record as the migration starts, for the suite.
            cp "$CAPTUA_TEST_STATE/etc-captua/crossing" "$CASE_DIR/record_at_migrate" 2>/dev/null
            [ -z "${FAKE_KILL_ON_MIGRATE:-}" ] || { kill-update KILL "$PPID"; sleep 1; }
            echo migrated > "$CASE_DIR/db_state"
            [ -z "${FAKE_HUP_ON_MIGRATE:-}" ] || kill-update HUP "$PPID"
            if [ -n "${FAKE_BLOCK_GUARD_ON_MIGRATE:-}" ]; then
                # A file where the drop-in's directory goes: from here the
                # start guard cannot be installed.
                rm -rf "$CAPTUA_TEST_STATE/systemd/captua.service.d"; : > "$CAPTUA_TEST_STATE/systemd/captua.service.d"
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
            # FAKE_TERM_ON_CONFIG: a signal while step 0a asks for the
            # frontend image's name, before anything is written.
            if [ -n "${FAKE_TERM_ON_CONFIG:-}" ] && [ ! -f "$CASE_DIR/termed" ]; then
                touch "$CASE_DIR/termed"; kill -TERM "$(head -n 1 "$CAPTUA_TEST_STATE/captua-update.lock")"; sleep 1
            fi
            if [ "${1:-}" = "--images" ]; then
                [ -n "${FAKE_NO_CONFIG_IMAGES:-}" ] || echo "captua-frontend"
            else
                [ -n "${FAKE_NO_PROJECT_NAME:-}" ] || echo "name: captua"
            fi ;;
        ps)
            case "$*" in
                *"--services --status running"*) [ -f "$D/db_running" ] && echo db; [ -f "$D/frontend_container" ] && echo frontend ;;
                *"-q frontend"*)
                    # FAKE_FRONTEND_PS_FAIL_ONCE=<mark>: this lookup fails
                    # once, while <mark> does not exist.
                    if [ -n "${FAKE_FRONTEND_PS_FAIL_ONCE:-}" ] && [ ! -e "$FAKE_FRONTEND_PS_FAIL_ONCE" ]; then
                        touch "$FAKE_FRONTEND_PS_FAIL_ONCE"; echo "compose: error" >&2; exit 1
                    fi
                    # FAKE_FRONTEND_PS_FAIL_AT_CHECKPOINT=<mark>: the same,
                    # only while the crossing record is at checkpointed.
                    if [ -n "${FAKE_FRONTEND_PS_FAIL_AT_CHECKPOINT:-}" ] && [ ! -e "$FAKE_FRONTEND_PS_FAIL_AT_CHECKPOINT" ] \
                            && grep -qx 'step checkpointed' "$CAPTUA_TEST_STATE/etc-captua/crossing" 2>/dev/null; then
                        touch "$FAKE_FRONTEND_PS_FAIL_AT_CHECKPOINT"; echo "compose: error" >&2; exit 1
                    fi
                    [ -f "$D/frontend_container" ] && echo cid-frontend ;;
            esac
            exit 0 ;;
        build)
            [ -z "${FAKE_TERM_ON_BUILD:-}" ] || { kill -TERM "$(head -n 1 "$CAPTUA_TEST_STATE/captua-update.lock")"; sleep 1; }
            [ -z "${FAKE_BUILD_FAIL:-}" ] || { echo "npm ERR! network" >&2; exit 1; }
            # FAKE_BUILD_IMG: the image id this build produces (NEW_IMG).
            echo "${FAKE_BUILD_IMG:-$NEW_IMG}" > "$D/tag_captua-frontend_latest"; touch "$D/known_${FAKE_BUILD_IMG:-$NEW_IMG}" ;;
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
                    seq 1 300
                    # FAKE_DUMP_WRITE_THEN_FAIL_AT: the dump is written in
                    # full, then pg_dump fails.
                    if [ -n "${FAKE_DUMP_WRITE_THEN_FAIL_AT:-}" ] && [ "$n" = "$FAKE_DUMP_WRITE_THEN_FAIL_AT" ]; then
                        echo "pg_dump: error after writing" >&2; exit 1
                    fi ;;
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
        # FAKE_TERM_AFTER_CHECKPOINT=<sha>: once last-deployed-SHA names it,
        # SIGTERM the running update.sh (its pid is in the update lock file).
        if [ -n "${FAKE_TERM_AFTER_CHECKPOINT:-}" ] \
                && [ "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA" 2>/dev/null)" = "$FAKE_TERM_AFTER_CHECKPOINT" ] \
                && [ ! -f "$CASE_DIR/termed" ]; then
            touch "$CASE_DIR/termed"
            kill -TERM "$(head -n 1 "$CAPTUA_TEST_STATE/captua-update.lock")"
        fi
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
chmod +x "$FAKEBIN"/*
export FAKEBIN OLD_IMG NEW_IMG
cat > "$FAKEBIN/findmnt" <<'EOF2'
#!/bin/sh
case " $* " in
    *" UUID "*) echo test-uuid ;;
    *" TARGET "*) echo / ;;
    *) echo ext4 ;;
esac
EOF2
chmod +x "$FAKEBIN/findmnt"
# git: the real one, except that with FAKE_GIT_HEAD_FAIL set
# `git -C <dir> rev-parse [options] HEAD` fails, as a transient lookup
# failure.
REAL_GIT="$(command -v git)"; export REAL_GIT
# sed: the real one, except that with FAKE_SED_FAIL_ON_RECORD set a sed that
# reads the crossing record with a delete expression fails with no output.
REAL_SED="$(command -v sed)"; export REAL_SED
cat > "$FAKEBIN/sed" <<'EOF2'
#!/bin/bash
if [ -n "${FAKE_SED_FAIL_ON_RECORD:-}" ]; then
    case " $* " in *"/d"*"etc-captua/crossing"*) echo "sed: read error" >&2; exit 4 ;; esac
fi
exec "$REAL_SED" "$@"
EOF2
chmod +x "$FAKEBIN/sed"
cat > "$FAKEBIN/git" <<'EOF2'
#!/bin/bash
if [ -n "${FAKE_GIT_HEAD_FAIL:-}" ] && [ "$1" = -C ] && [ "$3" = rev-parse ] && [ "${!#}" = HEAD ]; then
    echo "fatal: cannot lock ref" >&2; exit 128
fi
exec "$REAL_GIT" "$@"
EOF2
chmod +x "$FAKEBIN/git"
# The versions the fake /health answers for (a case narrows it).
export FAKE_HEALTHY_VERSIONS="O C D"

# ── Fixture: one repository, O deployed before the crossing, C crossed to,
#    D on the remote ─────────────────────────────────────────────────────────
UP="$WORK/up"
mkdir -p "$UP/super/scripts" "$UP/super/backend" "$UP/super/frontend"
git init -q "$UP/super"
TESTPATHS='s#/var/lib/captua#$CAPTUA_TEST_STATE#g; s#/etc/captua#$CAPTUA_TEST_STATE/etc-captua#g; s#/etc/systemd/system#$CAPTUA_TEST_STATE/systemd#g; s#/run/captua-update.lock#$CAPTUA_TEST_STATE/captua-update.lock#g; s#/run/dtk-update.lock#$CAPTUA_TEST_STATE/dtk-update.lock#g; s#/run/captua-update-page.wanted#$CAPTUA_TEST_STATE/captua-update-page.wanted#g; s#/run/captua-nginx-page#$CAPTUA_TEST_STATE/captua-nginx-page#g'
TESTPATHS="$TESTPATHS; s#/usr/local/bin/captua-system-helper#$FAKEBIN/captua-system-helper#g"
TESTPATHS="$TESTPATHS; s#^CROSS_GEN_READER=\"ioctl\"#CROSS_GEN_READER=\"fake\"#"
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
for s in provision-chdk-usb provision-rclone install-network-permissions install-system-helper provision-clock; do
    printf '#!/bin/sh\nexit 0\n' > "$UP/super/scripts/$s.sh"
done
printf '#!/bin/sh\necho "provision-hostname $*" >> "$CASE_DIR/log"\nexit 0\n' > "$UP/super/scripts/provision-hostname.sh"
chmod +x "$UP/super/scripts/"*.sh
echo "services: {}" > "$UP/super/docker-compose.yml"
echo "services: {}" > "$UP/super/docker-compose.pi.yml"
printf '.env\n.pixi/\n' > "$UP/super/.gitignore"
echo "fe" > "$UP/super/frontend/app"
for v in O C D; do
    echo "$v" > "$UP/super/VERSION"
    echo "lock-$v" > "$UP/super/backend/pixi.lock"
    g -C "$UP/super" add -A; g -C "$UP/super" commit -m "$v"
    eval "SHA_$v=\"\$(git -C \"\$UP/super\" rev-parse HEAD)\""
done
TEMPLATE="$WORK/template"
git clone -q "$UP/super" "$TEMPLATE" 2>/dev/null
g -C "$TEMPLATE" reset --hard "$SHA_C"
PRE_TEMPLATE="$WORK/pre-template"
git clone -q "$UP/super" "$PRE_TEMPLATE" 2>/dev/null
g -C "$PRE_TEMPLATE" reset --hard "$SHA_O"
if [ "$(git -C "$TEMPLATE" rev-parse HEAD)" != "$SHA_C" ] || [ "$(git -C "$PRE_TEMPLATE" rev-parse HEAD)" != "$SHA_O" ]; then
    echo "fixture: could not build the checkouts"; exit 1
fi

id_of() { python3 -c 'import os, sys; print("test-uuid:%d:1" % os.lstat(sys.argv[1]).st_ino)' "$1"; }
REC_REL="etc-captua/crossing"
FLAG_REL="etc-captua/unresolved-deployment"
DROPIN_REL="systemd/captua.service.d/unresolved.conf"

# write_record <step>: the record a crossing leaves, at <step>, written by
# the bridge's own crossing_record (bridge-crossing-record.sh, copied
# verbatim from the bridge release), so the fixture has its bytes. REC_* in
# the environment override a field. REC_HEADER replaces the first line
# afterwards. REC_DUMP adds the dump line as crossing_set_phase writes it: a
# newline ending the bridge's last line, then "dump <path>" and a newline
# (the case "the bridge's bytes, then this release's" checks that this is
# byte for byte what crossing_set_phase writes).
write_record() {
    local root; root="$(cd "$PROJECT_ROOT" && pwd -P)"
    (
        # shellcheck source=bridge-crossing-record.sh
        . "$HERE/bridge-crossing-record.sh"
        CROSS_RECORD="$CAPTUA_TEST_STATE/$REC_REL"
        CROSS_ROOT="$root"
        CROSS_ROOT_ID="${REC_ROOTID:-$(id_of "$PROJECT_ROOT.pre-merge")}"
        CROSS_NEW="$root.new"
        CROSS_NEW_ID="${REC_NEWID:-$(id_of "$PROJECT_ROOT")}"
        CROSS_PRE_DIR="$root.pre-merge"
        CROSS_OLD="${REC_OLD:-$SHA_O}"
        CROSS_TARGET="${REC_TARGET:-$SHA_C}"
        CROSS_FLAG=crossing
        CROSS_SERVICE=stopped
        crossing_record "$1"
    ) || { echo "fixture: the bridge's crossing_record failed"; exit 1; }
    if [ -n "${REC_HEADER:-}" ]; then
        python3 -c 'import sys; p, h = sys.argv[1:]; t = open(p).read().split("\n", 1); open(p, "w").write(h + "\n" + t[1])' "$CAPTUA_TEST_STATE/$REC_REL" "$REC_HEADER"
    fi
    if [ -n "${REC_DUMP:-}" ]; then
        printf '\ndump %s\n' "$REC_DUMP" >> "$CAPTUA_TEST_STATE/$REC_REL"
    fi
}

# setup_unit <name> <crossed|ordinary>: the unit for a case. crossed: the
# state a completed crossing leaves (root at C, O at .pre-merge, flag and
# drop-in set, service stopped, containers down); ordinary: C deployed and
# serving, the remote at D, no record.
setup_unit() {
    CASE="$1"
    CASE_DIR="$WORK/cases/$(echo "$CASE" | tr ' /' '__')"
    mkdir -p "$CASE_DIR/sys" "$CASE_DIR/docker"
    export CASE_DIR
    PROJECT_ROOT="$CASE_DIR/captua"
    export PROJECT_ROOT
    cp -R "$TEMPLATE" "$PROJECT_ROOT"
    echo "CAPTUA_UNIT=bench" > "$PROJECT_ROOT/.env"
    export CAPTUA_TEST_STATE="$CASE_DIR/state"
    mkdir -p "$CAPTUA_TEST_STATE/backups"
    touch "$CASE_DIR/docker/known_$OLD_IMG"
    echo "$OLD_IMG" > "$CASE_DIR/docker/tag_captua-frontend_latest"
    echo "schema-O" > "$CASE_DIR/db_state"
    if [ "$2" = crossed ]; then
        cp -R "$PRE_TEMPLATE" "$PROJECT_ROOT.pre-merge"
        echo "$SHA_O" > "$CAPTUA_TEST_STATE/backups/last-deployed-SHA"
        echo "$SHA_O" > "$CAPTUA_TEST_STATE/backups/pre-update-SHA"
        # The bridge release's last update left its dump.
        { echo "-- dump taken by the bridge release"; seq 1 300; } | gzip > "$CAPTUA_TEST_STATE/backups/pre-update-20260101-000000.sql.gz"
        echo "O" > "$CASE_DIR/sys/started"
        echo "lock-O" > "$CASE_DIR/pixi_env"
        mkdir -p "$CAPTUA_TEST_STATE/etc-captua" "$(dirname "$CAPTUA_TEST_STATE/$DROPIN_REL")"
        chmod 0700 "$CAPTUA_TEST_STATE/etc-captua"
        : > "$CAPTUA_TEST_STATE/$FLAG_REL"
        printf '[Unit]\nConditionPathExists=!%s\n' "$CAPTUA_TEST_STATE/$FLAG_REL" > "$CAPTUA_TEST_STATE/$DROPIN_REL"
        write_record crossed
    else
        echo "$SHA_C" > "$CAPTUA_TEST_STATE/backups/last-deployed-SHA"
        printf 'sha: %s\nimage: %s\n' "$SHA_C" "$OLD_IMG" > "$CAPTUA_TEST_STATE/backups/last-deployed-frontend"
        touch "$CASE_DIR/sys/active" "$CASE_DIR/docker/db_running"
        echo "$OLD_IMG" > "$CASE_DIR/docker/frontend_container"
        echo "C" > "$CASE_DIR/sys/started"
        echo "lock-C" > "$CASE_DIR/pixi_env"
    fi
    : > "$CASE_DIR/log"
}
# run_update [args...]: run update.sh in the current case's unit; leaves OUT
# and RC.
run_update() {
    OUT="$(PATH="$FAKEBIN:$PATH" SUDO_USER="$(whoami)" CAPTUA_UPDATE_HEALTH_TIMEOUT=0 CAPTUA_TEST_DURABLE_LOG="$CASE_DIR/log" \
        bash "$PROJECT_ROOT/scripts/update.sh" "$@" 2>&1 </dev/null)"
    RC=$?
    echo "$OUT" >> "$CASE_DIR/out"
}
snapshot() {
    { cat "$CAPTUA_TEST_STATE/$REC_REL" 2>&1
      ls -la "$CAPTUA_TEST_STATE/etc-captua" "$CAPTUA_TEST_STATE/backups" 2>&1 | awk '{print $1, $NF}'
      git -C "$PROJECT_ROOT" rev-parse HEAD 2>&1
      git --git-dir="$PROJECT_ROOT.pre-merge/.git" rev-parse HEAD 2>&1
      cat "$CASE_DIR/db_state" "$CASE_DIR/pixi_env" "$CASE_DIR/docker/tag_captua-frontend_latest" 2>&1
    } > "$CASE_DIR/$1"
}

has()     { case "$OUT" in *"$1"*) ok "says: $1" ;; *) fail "does not say: $1 (output in $CASE_DIR/out)" ;; esac; }
hasnt()   { case "$OUT" in *"$1"*) fail "says: $1" ;; *) ok "does not say: $1" ;; esac; }
eq()      { if [ "$1" = "$2" ]; then ok "$3"; else fail "$3: got '$1', expected '$2'"; fi; }
logged()  { if grep -qF -- "$1" "$CASE_DIR/log" 2>/dev/null; then ok "ran: $1"; else fail "did not run: $1"; fi; }
unlogged(){ if grep -qF -- "$1" "$CASE_DIR/log" 2>/dev/null; then fail "ran: $1"; else ok "did not run: $1"; fi; }
head_is() { eq "$(git -C "$PROJECT_ROOT" rev-parse HEAD)" "$1" "checkout is on $2"; }
db_is()   { eq "$(cat "$CASE_DIR/db_state")" "$1" "database is $1"; }
started() { eq "$(tr '\n' ' ' < "$CASE_DIR/sys/started")" "$1" "versions started: $1"; }
active()  { if [ -f "$CASE_DIR/sys/active" ]; then ok "captua is active"; else fail "captua is not active"; fi; }
inactive(){ if [ -f "$CASE_DIR/sys/active" ]; then fail "captua is active"; else ok "captua is not active"; fi; }
exists()  { if [ -e "$CAPTUA_TEST_STATE/$1" ] || [ -e "$1" ]; then ok "$2 exists"; else fail "$2 is missing"; fi; }
absent()  { if [ -e "$CAPTUA_TEST_STATE/$1" ] || [ -e "$1" ]; then fail "$2 exists"; else ok "$2 is gone"; fi; }
rec_step(){ sed -n 's/^step //p' "$CAPTUA_TEST_STATE/$REC_REL" 2>/dev/null; }
# line_of <text>: the first log line holding it; last_of: the last.
line_of() { grep -n -F -- "$1" "$CASE_DIR/log" | head -n 1 | cut -d: -f1; }
last_of() { grep -n -F -- "$1" "$CASE_DIR/log" | tail -n 1 | cut -d: -f1; }
before()  {  # before <a> <b>: a is logged, b is logged, the first a before the first b
    local a b; a="$(line_of "$1")"; b="$(line_of "$2")"
    if [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]; then ok "'$1' before '$2'"; else fail "'$1' (line ${a:-none}) not before '$2' (line ${b:-none})"; fi
}
after_last() {  # after_last <a> <b>: the last a is before the first b
    local a b; a="$(last_of "$1")"; b="$(line_of "$2")"
    if [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]; then ok "last '$1' before '$2'"; else fail "last '$1' (line ${a:-none}) not before '$2' (line ${b:-none})"; fi
}
newest_dump() { ls -1t "$CAPTUA_TEST_STATE/backups"/pre-update-*.sql.gz 2>/dev/null | head -n 1; }
# run_rollback [args...]: rollback-update.sh in the current case's unit.
run_rollback() {
    OUT="$(PATH="$FAKEBIN:$PATH" SUDO_USER="$(whoami)" CAPTUA_UPDATE_HEALTH_TIMEOUT=0 CAPTUA_TEST_DURABLE_LOG="$CASE_DIR/log" \
        bash "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$@" 2>&1 </dev/null)"
    RC=$?
    echo "$OUT" >> "$CASE_DIR/out"
}
bk() { printf '%s' "$CAPTUA_TEST_STATE/$1"; }
unchanged() {
    snapshot after
    if cmp -s "$CASE_DIR/before" "$CASE_DIR/after"; then ok "nothing changed"; else fail "state changed (diff $CASE_DIR/before $CASE_DIR/after)"; fi
    for c in "systemctl stop" "systemctl start" "docker" "pixi"; do unlogged "$c"; done
}
rec_dump() { sed -n 's/^dump //p' "$CAPTUA_TEST_STATE/$REC_REL" 2>/dev/null; }
crossed_dump() { ls -1t "$CAPTUA_TEST_STATE/backups"/pre-update-*.for-crossed-merge.sql.gz 2>/dev/null | head -n 1; }
# stopped_guarded <phase>: after a failed crossed install, the record is at
# <phase>, the flag is set, the code was not moved, the service is stopped,
# and the output names <root>.pre-merge.
stopped_guarded() {
    eq "$(rec_step)" "$1" "the record is at $1"
    exists "$FLAG_REL" "the start flag"
    head_is "$SHA_C" C
    exists "$PROJECT_ROOT.pre-merge" "$PROJECT_ROOT.pre-merge"
    inactive
    absent "backups/unresolved-deployment" "an unresolved-deployment record"
    has "$(cd "$PROJECT_ROOT" && pwd -P).pre-merge"
}
# kept_running: the last stop of captua came before its last start.
kept_running() {
    local st sp
    st="$(last_of "systemctl start captua")"; sp="$(last_of "systemctl stop captua")"
    if [ -n "$st" ] && { [ -z "$sp" ] || [ "$sp" -lt "$st" ]; }; then ok "captua was not stopped after its start"; else fail "captua stopped (line ${sp:-none}) after its start (line ${st:-none})"; fi
}
D_IMG="sha256:$(printf 'c%.0s' $(seq 1 64))"
# frontend_completed_then_rollback: after a run that finished a crossed
# install past its checkpoint, last-deployed-frontend names C and the image
# serving; an ordinary update to D (a build of its own image), then the
# default rollback, put that image back with C.
frontend_completed_then_rollback() {
    local base="$CASE"
    eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-frontend" 2>/dev/null | tr '\n' ' ')" "sha: $SHA_C image: $NEW_IMG " "last-deployed-frontend names C and its image"
    CASE="$base: an ordinary update to D"
    : > "$CASE_DIR/log"
    FAKE_BUILD_IMG="$D_IMG" run_update --yes
    eq "$RC" 0 "exit status"
    head_is "$SHA_D" D
    eq "$(cat "$CASE_DIR/docker/tag_captua-frontend_latest")" "$D_IMG" "D's image serves"
    CASE="$base: then the default rollback"
    : > "$CASE_DIR/log"
    run_rollback
    eq "$RC" 0 "exit status"
    head_is "$SHA_C" C
    has "Frontend image put back"
    eq "$(cat "$CASE_DIR/docker/tag_captua-frontend_latest")" "$NEW_IMG" "C's image is put back"
}
# next_run_installs: the next run, with the fault gone, installs from the
# start, with a new verified dump.
next_run_installs() {
    local dumps_before
    CASE="$CASE: next run"
    dumps_before="$(cat "$CASE_DIR/dumps" 2>/dev/null || echo 0)"
    : > "$CASE_DIR/log"
    run_update --yes
    eq "$RC" 0 "exit status"
    has "Update complete!"
    active
    absent "$REC_REL" "the crossing record"
    absent "$FLAG_REL" "the start flag"
    eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_C" "last-deployed-SHA is C"
    if [ "$(cat "$CASE_DIR/dumps")" -gt "$dumps_before" ]; then ok "new dumps were taken"; else fail "no new dump was taken"; fi
    logged "pixi run db-upgrade"
}
# next_run_refuses <phase>: the next run refuses on the record at <phase>,
# naming the phase, the bound dump and its commit, and the ways out, and
# changes nothing.
next_run_refuses() {
    local dump
    dump="$(rec_dump)"
    CASE="$CASE: next run"
    : > "$CASE_DIR/log"
    snapshot before
    run_update --yes
    eq "$RC" 1 "exit status"
    has "step: $1"
    if [ -n "$dump" ]; then ok "the record names a dump"; else fail "the record names no dump"; fi
    has "$dump"
    has "$SHA_C"
    has "restore that backup by hand"
    has "$(cd "$PROJECT_ROOT" && pwd -P).pre-merge"
    unchanged
}
# rollback_refused_crossing: rollback-update.sh refuses while the crossing
# record exists, with the newest dump, an external dump, and no
# pre-update-SHA, changing nothing.
rollback_refused_crossing() {
    local how base="$CASE" was_active step
    step="$(rec_step)"
    { echo "-- an external dump"; seq 1 300; } | gzip > "$CASE_DIR/external.sql.gz"
    for how in newest external no-sha; do
        CASE="$base: rollback-update.sh ($how)"
        [ "$how" != no-sha ] || rm -f "$CAPTUA_TEST_STATE/backups/pre-update-SHA"
        : > "$CASE_DIR/log"
        snapshot before
        was_active=0; [ -f "$CASE_DIR/sys/active" ] && was_active=1
        case "$how" in
            external) run_rollback "$CASE_DIR/external.sql.gz" ;;
            *)        run_rollback ;;
        esac
        eq "$RC" 1 "exit status"
        has "step: $step"
        has "$(cd "$PROJECT_ROOT" && pwd -P).pre-merge"
        unchanged
        unlogged "psql"
        if [ "$was_active" -eq 0 ]; then inactive; else active; fi
    done
}

# ── Part 1: one repository, no submodule command ───────────────────────────
CASE="update.sh"
eq "$(grep -n 'submodule' "$SCRIPTS/update.sh")" "" "no 'submodule' in scripts/update.sh"

# ── No record: an ordinary update, C to D ───────────────────────────────────
setup_unit "no record: ordinary update" ordinary
run_update --yes
eq "$RC" 0 "exit status"
head_is "$SHA_D" D
started "C D "
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_D" "last-deployed-SHA is D"
has "Update complete!"
hasnt "crossing"
has "Handing over to the new version's update.sh"
eq "$(cat "$CAPTUA_TEST_STATE/backups/pre-update-SHA")" "$SHA_C" "pre-update-SHA is C"
eq "$(ls "$CAPTUA_TEST_STATE/backups" | grep -c "^pre-update-[0-9]\{8\}-[0-9]\{6\}\(-stopped\)\{0,1\}\.for-$SHA_C\.sql\.gz\$")" 1 "the kept dump is bound to C by its name"
eq "$(ls "$CAPTUA_TEST_STATE/backups"/pre-update-*.sql.gz | wc -l | tr -d ' ')" 1 "only the stopped-backend dump is kept"
before "durable publish $(newest_dump)" "pixi run db-upgrade"

setup_unit "no record: ordinary update, migration fails" ordinary
FAKE_MIGRATE_FAIL=1 run_update --yes
eq "$RC" 1 "exit status"
head_is "$SHA_C" C
db_is restored
started "C C "

# ── A record at a bridge step: refused, nothing changed ─────────────────────
for step in building copying exchanging renaming discarding discarded; do
    setup_unit "record at $step" crossed
    write_record "$step"
    snapshot before
    run_update --yes
    eq "$RC" 1 "exit status"
    has "step: $step"
    has "$(cd "$PROJECT_ROOT" && pwd -P).pre-merge/scripts/update.sh"
    unchanged
done
setup_unit "record at a step nobody knows" crossed
write_record flying
snapshot before
run_update --yes
eq "$RC" 1 "exit status"
has "flying"
unchanged

setup_unit "record with another header" crossed
REC_HEADER="captua-crossing 5" write_record crossed
snapshot before
run_update --yes
eq "$RC" 1 "exit status"
has "cannot use"
unchanged

# ── crossed, a validation failing: refused, nothing changed ─────────────────
crossed_refused() {  # crossed_refused <name> <setup> <expected text> [step]
    setup_unit "${4:-crossed}, $1" crossed
    [ -z "${4:-}" ] || write_record "$4"
    eval "$2"
    snapshot before
    run_update --yes
    eq "$RC" 1 "exit status"
    has "$3"
    unchanged
}
for st in crossed installing; do
    crossed_refused "root identity differs" "REC_NEWID=test-uuid:1:1 write_record $st" "is not the new checkout the crossing made" "$st"
    crossed_refused "root HEAD differs" "REC_TARGET=\$SHA_D write_record $st" "is not at the crossing's target" "$st"
    crossed_refused "pre-merge missing" 'mv "$PROJECT_ROOT.pre-merge" "$CASE_DIR/aside"' "pre-merge is not the previous checkout" "$st"
    crossed_refused "pre-merge is a symlink" 'mv "$PROJECT_ROOT.pre-merge" "$CASE_DIR/aside"; ln -s "$CASE_DIR/aside" "$PROJECT_ROOT.pre-merge"' "pre-merge is not the previous checkout" "$st"
    crossed_refused "pre-merge HEAD differs" "REC_OLD=\$SHA_D write_record $st" "pre-merge is not at the previous commit" "$st"
    crossed_refused "a .new exists" 'mkdir "$PROJECT_ROOT.new"' ".new exists" "$st"
    crossed_refused "flag missing" 'rm -f "$CAPTUA_TEST_STATE/$FLAG_REL"' "the start flag" "$st"
done
crossed_refused "an unresolved record present" \
    'printf "kind: restore-failed\ndump-to-restore: /x/pre-update-1.sql.gz\nrollback-command: sudo rollback-update.sh\n" > "$CAPTUA_TEST_STATE/backups/unresolved-deployment"' \
    "/x/pre-update-1.sql.gz"

setup_unit "crossed, --resolve-forward" crossed
snapshot before
run_update --resolve-forward
eq "$RC" 1 "exit status"
has "crossing"
unchanged

# ── crossed: the install ─────────────────────────────────────────────────────
setup_unit "crossed install" crossed
run_update --yes
eq "$RC" 0 "exit status"
head_is "$SHA_C" C
started "O C "
active
logged "pixi install --locked lock=lock-C"
logged "pixi run db-upgrade"
db_is migrated
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_C" "last-deployed-SHA is C"
absent "$FLAG_REL" "the start flag"
exists "$DROPIN_REL" "the drop-in (kept, as the ordinary paths keep it)"
absent "$REC_REL" "the crossing record"
absent "backups/unresolved-deployment" "the unresolved-deployment record"
unlogged "durable write $(bk backups/unresolved-deployment)"
eq "$(cat "$CAPTUA_TEST_STATE/backups/pre-update-SHA" 2>&1)" crossed-merge "pre-update-SHA is the sentinel crossed-merge"
eq "$(git --git-dir="$PROJECT_ROOT.pre-merge/.git" rev-parse HEAD)" "$SHA_O" ".pre-merge is still O"
eq "$(ls "$CAPTUA_TEST_STATE/backups"/pre-update-*.for-crossed-merge.sql.gz 2>/dev/null | wc -l | tr -d ' ')" 1 "this run's dump, bound to crossed-merge"
exists "backups/pre-update-20260101-000000.sql.gz" "the bridge's dump"
unlogged "git fetch"
has "Update complete!"
hasnt "rollback-update.sh"
# NEH-444: a completed crossing has no rollback across the merge.
hasnt "rollback-across-merge.sh"
has "The previous checkout, before the merge, is kept at:"
has "a problem with this version is fixed with a later update"
# A crossed install does not pull, so it does not hand over (NEH-337).
hasnt "Handing over"
# The phases and barriers, in order (CAPTUA_TEST_DURABLE_LOG).
before "durable write $(bk backups/pre-update-SHA)" "phase installing"
before "phase installing" "build frontend"
before "durable publish $(crossed_dump)" "phase migrating"
before "phase migrating" "pixi run db-upgrade"
before "pixi run db-upgrade" "phase starting"
before "phase starting" "durable remove $(bk etc-captua/unresolved-deployment)"
before "durable remove $(bk etc-captua/unresolved-deployment)" "systemctl start captua"
before "systemctl start captua" "durable write $(bk backups/last-deployed-SHA)"
before "durable write $(bk backups/last-deployed-SHA)" "phase checkpointed"
before "phase checkpointed" "durable remove $(bk etc-captua/crossing)"
# The record named the verified dump and the target when the migration ran.
CASE="crossed install: the record at migrating"
grep -q "^phase migrating dump $(crossed_dump)\$" "$CASE_DIR/log" && ok "migrating named the dump $(crossed_dump)" || fail "migrating did not name the dump (log in $CASE_DIR/log)"
# rollback-update.sh meets the sentinel: refused before the database is
# touched, with the newest dump and with an external one.
rollback_refused() {  # rollback_refused <name> [dump]
    CASE="crossed install, then rollback-update.sh ($1)"
    : > "$CASE_DIR/log"
    snapshot before
    run_rollback ${2:+"$2"}
    eq "$RC" 1 "exit status"
    has "crossed-merge"
    has "$(cd "$PROJECT_ROOT" && pwd -P).pre-merge"
    unchanged
    unlogged "psql"
    db_is migrated
    active
}
rollback_refused "the default dump"
{ echo "-- an external dump"; seq 1 300; } | gzip > "$CASE_DIR/external.sql.gz"
rollback_refused "an external dump" "$CASE_DIR/external.sql.gz"
# An ordinary update afterwards (C to D) meets no record and replaces the
# sentinel with C; a rollback then takes the dump bound to C.
CASE="crossed install, then an ordinary update"
: > "$CASE_DIR/log"
run_update --yes
eq "$RC" 0 "exit status"
head_is "$SHA_D" D
eq "$(cat "$CAPTUA_TEST_STATE/backups/pre-update-SHA" 2>&1)" "$SHA_C" "pre-update-SHA names C"
CASE="crossed install, then an ordinary update, then rollback-update.sh"
: > "$CASE_DIR/log"; rm -f "$CASE_DIR/restored.sql"
run_rollback
eq "$RC" 0 "exit status"
head_is "$SHA_C" C
db_is restored
active

# ── Phase crossed: a failure and a signal before installing is written ──────
setup_unit "crossed: the installing phase cannot be written" crossed
mkdir -p "$CAPTUA_TEST_STATE/etc-captua/crossing.tmp"
run_update --yes
eq "$RC" 1 "exit status"
stopped_guarded crossed
unlogged "build frontend"
unlogged "pg_dump"
db_is schema-O
rmdir "$CAPTUA_TEST_STATE/etc-captua/crossing.tmp"
next_run_installs

setup_unit "crossed: a signal before the install begins" crossed
FAKE_TERM_ON_CONFIG=1 run_update --yes
eq "$RC" 143 "exit status"
stopped_guarded crossed
unlogged "build frontend"
db_is schema-O
next_run_installs

# ── Phase installing: failures and a signal, retried by the next run ─────────
for what in build pixi dump; do
    setup_unit "installing: $what fails" crossed
    case "$what" in
        build) FAKE_BUILD_FAIL=1 run_update --yes ;;
        pixi)  FAKE_PIXI_FAIL_LOCK=lock-C run_update --yes ;;
        dump)  FAKE_DUMP_FAIL_AT=2 run_update --yes ;;   # the stopped-backend dump
    esac
    eq "$RC" 1 "exit status"
    stopped_guarded installing
    started "O "
    db_is schema-O
    unlogged "pixi run db-upgrade"
    unlogged "psql DROP"
    has "The next run installs again"
    next_run_installs
done
setup_unit "installing: a signal during the build" crossed
FAKE_TERM_ON_BUILD=1 run_update --yes
eq "$RC" 143 "exit status"
stopped_guarded installing
db_is schema-O
unlogged "pixi run db-upgrade"
next_run_installs

# ── Phase migrating: no restore; the next run refuses ───────────────────────
for what in fails hup kill; do
    setup_unit "migrating: the migration $what" crossed
    case "$what" in
        fails) FAKE_MIGRATE_FAIL=1 run_update --yes; want_rc=1 ;;
        hup)   FAKE_HUP_ON_MIGRATE=1 run_update --yes; want_rc=129 ;;
        kill)  FAKE_KILL_ON_MIGRATE=1 run_update --yes; want_rc=137 ;;
    esac
    eq "$RC" "$want_rc" "exit status"
    eq "$(rec_step)" migrating "the record is at migrating"
    eq "$(rec_dump)" "$(crossed_dump)" "the record names the verified dump"
    exists "$FLAG_REL" "the start flag"
    inactive
    unlogged "psql DROP"
    unlogged "systemctl start captua"
    started "O "
    absent "backups/unresolved-deployment" "an unresolved-deployment record"
    [ "$what" = kill ] || has "The next run refuses"
    next_run_refuses migrating
    rollback_refused_crossing
done

# ── Phase starting: the service stopped again, the flag set again ───────────
for what in unhealthy term; do
    setup_unit "starting: $what" crossed
    case "$what" in
        unhealthy) FAKE_HEALTHY_VERSIONS="O" run_update --yes; want_rc=1 ;;
        term)      FAKE_TERM_ON_HEALTH=1 run_update --yes; want_rc=143 ;;
    esac
    eq "$RC" "$want_rc" "exit status"
    stopped_guarded starting
    db_is migrated
    unlogged "psql DROP"
    eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_O" "last-deployed-SHA still names O"
    st="$(last_of "systemctl start captua")"; sp="$(last_of "systemctl stop captua")"
    if [ -n "$st" ] && [ -n "$sp" ] && [ "$st" -lt "$sp" ]; then ok "captua was stopped after its start"; else fail "captua was not stopped (line ${sp:-none}) after its start (line ${st:-none})"; fi
    has "The next run refuses"
    next_run_refuses starting
    rollback_refused_crossing
done
setup_unit "starting: the flag cannot be set again" crossed
FAKE_HEALTHY_VERSIONS="O" FAKE_BLOCK_FLAG=1 run_update --yes
eq "$RC" 1 "exit status"
eq "$(rec_step)" starting "the record is at starting"
inactive
has "Could not set the start flag"
eq "$(grep -c "durable write $(bk etc-captua/unresolved-deployment)" "$CASE_DIR/log")" 0 "the flag write was not retried into success"
setup_unit "starting: a power cut while waiting for /health" crossed
FAKE_KILL_ON_HEALTH=1 run_update --yes
eq "$RC" 137 "exit status"
eq "$(rec_step)" starting "the record is at starting"
absent "$FLAG_REL" "the start flag (the accepted limit: a reboot can start C)"
rm -f "$CASE_DIR/sys/active"
next_run_refuses starting

# A death between last-deployed-SHA and the checkpointed phase counts as
# starting: the version is stopped, and the next run refuses.
setup_unit "starting: the checkpointed phase cannot be written" crossed
FAKE_BLOCK_RECORD=1 run_update --yes
eq "$RC" 1 "exit status"
stopped_guarded starting
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_C" "last-deployed-SHA names C"
rmdir "$CAPTUA_TEST_STATE/etc-captua/crossing.tmp"
next_run_refuses starting

# ── Phase checkpointed: never stopped; the next run finishes ────────────────
setup_unit "checkpointed: the frontend record cannot be written" crossed
mkdir -p "$CAPTUA_TEST_STATE/backups/last-deployed-frontend.tmp"
run_update --yes
eq "$RC" 1 "exit status"
eq "$(rec_step)" checkpointed "the record is at checkpointed"
active
kept_running
absent "$FLAG_REL" "the start flag"
has "left running"
hasnt "Update complete!"
rmdir "$CAPTUA_TEST_STATE/backups/last-deployed-frontend.tmp"
CASE="$CASE: next run"
: > "$CASE_DIR/log"
run_update --yes
eq "$RC" 0 "exit status"
absent "$REC_REL" "the crossing record"
unlogged "pixi"
unlogged "systemctl stop"
active
before "durable write $(bk backups/last-deployed-frontend)" "durable remove $(bk etc-captua/crossing)"
frontend_completed_then_rollback

# The signal arrives right after the durable checkpointed write, before the
# next shell statement (CAPTUA_UPDATE_KILL_AT=term:checkpointed, sent by the
# phase writer itself).
setup_unit "checkpointed: TERM right after the durable write" crossed
CAPTUA_UPDATE_KILL_AT=term:checkpointed run_update --yes
eq "$RC" 143 "exit status"
eq "$(rec_step)" checkpointed "the record is at checkpointed"
active
kept_running
absent "$FLAG_REL" "the start flag"
eq "$(cat "$CAPTUA_TEST_STATE/backups/last-deployed-SHA")" "$SHA_C" "last-deployed-SHA names C"
has "left running"
cp -R "$CASE_DIR" "$WORK/after-checkpoint"
CASE="$CASE: next run"
: > "$CASE_DIR/log"
run_update --yes
eq "$RC" 0 "exit status"
has "stopped after its checkpoint"
absent "$REC_REL" "the crossing record"
unlogged "pixi"
unlogged "systemctl stop"
active
before "durable write $(bk backups/last-deployed-frontend)" "durable remove $(bk etc-captua/crossing)"
frontend_completed_then_rollback

after_checkpoint_refused() {  # after_checkpoint_refused <name> <key>
    CASE="checkpointed, $1"
    rm -rf "$WORK/cases/after-checkpoint-$2"
    CASE_DIR="$WORK/cases/after-checkpoint-$2"; cp -R "$WORK/after-checkpoint" "$CASE_DIR"
    export CASE_DIR
    PROJECT_ROOT="$CASE_DIR/captua"; export PROJECT_ROOT
    export CAPTUA_TEST_STATE="$CASE_DIR/state"
    REC_DUMP="$(rec_dump)" write_record checkpointed
    : > "$CASE_DIR/log"
    case "$2" in
        other-commit) echo "$SHA_O" > "$CAPTUA_TEST_STATE/backups/last-deployed-SHA" ;;
        unhealthy)    rm -f "$CASE_DIR/sys/active" ;;
        flag)         : > "$CAPTUA_TEST_STATE/$FLAG_REL" ;;
        sentinel)     echo "$SHA_O" > "$CAPTUA_TEST_STATE/backups/pre-update-SHA" ;;
    esac
    snapshot before
    run_update --yes
    eq "$RC" 1 "exit status"
    has "step: checkpointed"
    unchanged
}
after_checkpoint_refused "last-deployed-SHA names another commit" other-commit
after_checkpoint_refused "the backend unhealthy" unhealthy
after_checkpoint_refused "the flag set" flag
after_checkpoint_refused "pre-update-SHA not crossed-merge" sentinel

# ── rollback-update.sh refuses while the crossing record exists ────────────
for st in crossed installing; do
    setup_unit "rollback-update.sh, record at $st" crossed
    write_record "$st"
    rollback_refused_crossing
done

# ── A dump is selectable only once verified ────────────────────────────────
for n in 1 2; do
    setup_unit "pg_dump $n writes, then fails" ordinary
    FAKE_DUMP_WRITE_THEN_FAIL_AT=$n run_update --yes
    eq "$RC" 1 "exit status"
    unlogged "pixi run db-upgrade"
    for f in "$CAPTUA_TEST_STATE/backups"/pre-update-*.sql.gz; do
        [ -e "$f" ] || continue
        if gunzip -c "$f" | grep -q "^-- dump $n "; then fail "the failed dump is selectable: $f"; else ok "$(basename "$f") is not the failed dump"; fi
    done
done
setup_unit "a stale partial dump" ordinary
STALE="$CAPTUA_TEST_STATE/backups/pre-update-20260101-000001.sql.gz.partial"
echo "half a dump" > "$STALE"
run_update --yes
eq "$RC" 0 "exit status"
absent "$STALE" "the stale partial dump"
before "durable remove $STALE" "pg_dump"
setup_unit "a stale partial dump that cannot be removed" ordinary
STALE="$CAPTUA_TEST_STATE/backups/pre-update-20260101-000001.sql.gz.partial"
mkdir -p "$STALE"; : > "$STALE/inside"
run_update --yes
eq "$RC" 1 "exit status"
has "$STALE"
head_is "$SHA_C" C
active
unlogged "pg_dump"
unlogged "systemctl stop"

setup_unit "rollback, a partial dump" ordinary
run_update --yes
eq "$RC" 0 "exit status of the update"
{ echo "-- a partial dump"; seq 1 300; } | gzip > "$CASE_DIR/elsewhere.sql.gz.partial"
STALE="$CAPTUA_TEST_STATE/backups/pre-update-20260101-000001.sql.gz.partial"
{ echo "-- a stale partial dump"; seq 1 300; } | gzip > "$STALE"
for named in "$CASE_DIR/elsewhere.sql.gz.partial" "$STALE"; do
    CASE="rollback, a partial dump named $(basename "$named")"
    : > "$CASE_DIR/log"; rm -f "$CASE_DIR/restored.sql"
    snapshot before
    run_rollback "$named"
    eq "$RC" 1 "exit status"
    has ".partial"
    unlogged "psql"
    unlogged "systemctl stop"
    unchanged
done
CASE="rollback, a stale partial dump present"
: > "$CASE_DIR/log"; rm -f "$CASE_DIR/restored.sql"
run_rollback
eq "$RC" 0 "exit status"
absent "$STALE" "the stale partial dump"
if grep -q "a stale partial dump" "$CASE_DIR/restored.sql" 2>/dev/null; then fail "the stale partial was loaded"; else ok "the stale partial was not loaded"; fi

# ── The binding: the default rollback pairs a dump with its own commit ──────
# The cold read's scenario. D is deployed (C to D, pre-update-SHA C, the
# dump bound to C). The next update, toward E, publishes D's trial dump and
# then cannot write pre-update-SHA. The default rollback must not pair D's
# dump with C's code.
add_commit_e() {  # a commit E on a remote of this case's own
    git clone -q "$UP/super" "$CASE_DIR/origin" 2>/dev/null
    echo E > "$CASE_DIR/origin/VERSION"; echo lock-E > "$CASE_DIR/origin/backend/pixi.lock"
    g -C "$CASE_DIR/origin" commit -am E
    SHA_E="$(git -C "$CASE_DIR/origin" rev-parse HEAD)"
    g -C "$PROJECT_ROOT" remote set-url origin "$CASE_DIR/origin"
}
setup_unit "binding: the pre-update-SHA write fails after a new dump" ordinary
run_update --yes
eq "$RC" 0 "exit status of C to D"
C_DUMP="$(newest_dump)"
add_commit_e
# The write fails: a directory where its temporary file goes.
mkdir "$CAPTUA_TEST_STATE/backups/pre-update-SHA.tmp"
CASE="$CASE: toward E"
run_update --yes
eq "$RC" 1 "exit status toward E"
eq "$(cat "$CAPTUA_TEST_STATE/backups/pre-update-SHA")" "$SHA_C" "pre-update-SHA still names C"
eq "$(ls "$CAPTUA_TEST_STATE/backups"/pre-update-*.for-"$SHA_D".sql.gz 2>/dev/null | wc -l | tr -d ' ')" 1 "D's trial dump was published, bound to D"
head_is "$SHA_D" D
CASE="binding: the default rollback"
: > "$CASE_DIR/log"; rm -f "$CASE_DIR/restored.sql"
run_rollback
eq "$RC" 0 "exit status"
head_is "$SHA_C" C
eq "$(head -n 1 "$CASE_DIR/restored.sql" 2>/dev/null)" "$(gunzip -c "$C_DUMP" | head -n 1)" "the dump bound to C was restored"
has "$(basename "$C_DUMP")"

# The same, when the update before was the old release's: an unbound dump
# with pre-update-SHA beside it. The default keeps today's selection among
# old dumps and ignores the dump bound to another commit.
setup_unit "binding: an old release's pair, then a new dump" ordinary
echo "$SHA_O" > "$CAPTUA_TEST_STATE/backups/pre-update-SHA"
OLD_DUMP="$CAPTUA_TEST_STATE/backups/pre-update-20260101-000000.sql.gz"
{ echo "-- dump taken by the old release"; seq 1 300; } | gzip > "$OLD_DUMP"; chmod 0600 "$OLD_DUMP"
touch -t 202601010000 "$OLD_DUMP"
# The write fails: a directory where its temporary file goes.
mkdir "$CAPTUA_TEST_STATE/backups/pre-update-SHA.tmp"
run_update --yes
eq "$RC" 1 "exit status toward D"
eq "$(ls "$CAPTUA_TEST_STATE/backups"/pre-update-*.for-"$SHA_C".sql.gz 2>/dev/null | wc -l | tr -d ' ')" 1 "C's trial dump was published, bound to C"
CASE="$CASE: the default rollback"
: > "$CASE_DIR/log"; rm -f "$CASE_DIR/restored.sql"
run_rollback
eq "$RC" 0 "exit status"
head_is "$SHA_O" O
eq "$(head -n 1 "$CASE_DIR/restored.sql" 2>/dev/null)" "-- dump taken by the old release" "the old release's dump was restored"

# Without pre-update-SHA, bound dumps are not selected by default.
setup_unit "binding: no pre-update-SHA" ordinary
run_update --yes
rm -f "$CAPTUA_TEST_STATE/backups/pre-update-SHA"
CASE="$CASE: the default rollback"
: > "$CASE_DIR/log"
snapshot before
run_rollback
eq "$RC" 1 "exit status"
has "No backups found"
unlogged "psql"

# A named dump bound to another commit is restored, with a warning.
setup_unit "binding: a named dump bound to another commit" ordinary
run_update --yes
BOUND="$(newest_dump)"
OTHER="$CAPTUA_TEST_STATE/backups/pre-update-20260102-000000.for-$SHA_O.sql.gz"
cp "$BOUND" "$OTHER"; touch -t 202601020000 "$OTHER"
CASE="$CASE: rollback"
: > "$CASE_DIR/log"
run_rollback "$OTHER"
eq "$RC" 0 "exit status"
has "was taken for $SHA_O"

# A malformed binding is ignored by the default selection.
setup_unit "binding: a malformed binding" ordinary
run_update --yes
BAD="$CAPTUA_TEST_STATE/backups/pre-update-20991231-000000.for-nonsense.sql.gz"
cp "$(newest_dump)" "$BAD"; touch -t 209912310000 "$BAD"
CASE="$CASE: the default rollback"
: > "$CASE_DIR/log"
run_rollback
eq "$RC" 0 "exit status"
hasnt "for-nonsense"

# ── Pruning never removes the newest dump bound to pre-update-SHA ──────────
# Six dumps dated after this run's (a clock that went back, or copies), so
# that the trial dump bound to C is the oldest of seven, beyond the five
# kept. The run then stops after the service stop, before the stopped dump.
setup_unit "pruning keeps the dump bound to pre-update-SHA" ordinary
for i in 1 2 3 4 5 6; do
    f="$CAPTUA_TEST_STATE/backups/pre-update-2099010${i}-000000.for-$SHA_O.sql.gz"
    { echo "-- a later dump $i"; seq 1 300; } | gzip > "$f"; chmod 0600 "$f"; touch -t "2099010${i}0000" "$f"
done
CAPTUA_UPDATE_FAIL_AT=stopped run_update --yes
eq "$RC" 1 "exit status"
eq "$(cat "$CAPTUA_TEST_STATE/backups/pre-update-SHA")" "$SHA_C" "pre-update-SHA names C"
eq "$(ls "$CAPTUA_TEST_STATE/backups"/pre-update-*.for-"$SHA_C".sql.gz 2>/dev/null | wc -l | tr -d ' ')" 1 "the dump bound to C is kept"
eq "$(ls "$CAPTUA_TEST_STATE/backups"/pre-update-*.sql.gz | wc -l | tr -d ' ')" 6 "five newest kept, and the bound one"

# ── Round 2, rule 1: the record is rewritten only from validated fields ────
# A sed that reads the record fails: whatever the run does, it never leaves
# a record that cannot be read as a crossing record, and never migrates
# under one.
setup_unit "rewrite: a failed read of the record" crossed
FAKE_SED_FAIL_ON_RECORD=1 run_update --yes
if [ -f "$CASE_DIR/record_at_migrate" ]; then
    eq "$(head -n 1 "$CASE_DIR/record_at_migrate")" "captua-crossing 6" "the record the migration ran under has its header"
    eq "$(sed -n 's/^target //p' "$CASE_DIR/record_at_migrate")" "$SHA_C" "the record the migration ran under has its target"
    eq "$(sed -n 's/^step //p' "$CASE_DIR/record_at_migrate")" migrating "the record the migration ran under is at migrating"
    eq "$(sed -n 's/^rootid //p' "$CASE_DIR/record_at_migrate")" "$(id_of "$PROJECT_ROOT.pre-merge")" "the record the migration ran under has its identities"
else
    ok "no migration ran"
    eq "$(head -n 1 "$CAPTUA_TEST_STATE/$REC_REL")" "captua-crossing 6" "the record keeps its header"
    eq "$(sed -n 's/^target //p' "$CAPTUA_TEST_STATE/$REC_REL")" "$SHA_C" "the record keeps its target"
fi
# The record loses its target while the install runs: the migrating write
# refuses, writes nothing, and the migration does not run.
setup_unit "rewrite: the record damaged during the install" crossed
FAKE_DAMAGE_RECORD_ON_INSTALL=1 run_update --yes
eq "$RC" 1 "exit status"
if cmp -s "$CASE_DIR/damaged" "$CAPTUA_TEST_STATE/$REC_REL"; then ok "the record was not rewritten"; else fail "the record was rewritten (diff $CASE_DIR/damaged $CAPTUA_TEST_STATE/$REC_REL)"; fi
unlogged "pixi run db-upgrade"
unlogged "phase migrating"
db_is schema-O
exists "$FLAG_REL" "the start flag"
inactive

# ── Round 2, rule 2: a checkpoint counts only when it is durable ───────────
# The checkpointed write renames the record and then fails its directory
# fsync (CAPTUA_TEST_FSYNC_FAIL), and so does the trap's state_sync: the run is
# treated as starting.
setup_unit "checkpoint: the write and the sync fail" crossed
CAPTUA_TEST_FSYNC_FAIL="step checkpointed" run_update --yes
eq "$RC" 1 "exit status"
inactive
exists "$FLAG_REL" "the start flag"
st="$(last_of "systemctl start captua")"; sp="$(last_of "systemctl stop captua")"
if [ -n "$st" ] && [ -n "$sp" ] && [ "$st" -lt "$sp" ]; then ok "captua was stopped after its start"; else fail "captua was not stopped after its start"; fi
hasnt "It is left running"
CASE="$CASE: next run"
: > "$CASE_DIR/log"
snapshot before
run_update --yes
eq "$RC" 1 "exit status"
unchanged
# The write fails once, and the trap's state_sync succeeds: past the
# checkpoint, the version left running.
setup_unit "checkpoint: the write fails, the sync succeeds" crossed
CAPTUA_TEST_FSYNC_FAIL="step checkpointed" CAPTUA_TEST_FSYNC_FAIL_MARK="$CASE_DIR/fsync-failed" run_update --yes
eq "$RC" 1 "exit status"
if [ -f "$CASE_DIR/fsync-failed" ]; then ok "the checkpointed write's fsync failed"; else fail "the fsync did not fail"; fi
eq "$(rec_step)" checkpointed "the record is at checkpointed"
active
kept_running
has "left running"
logged "durable sync $(bk etc-captua/crossing)"
# A later run reading checkpointed syncs first, and refuses when it cannot.
CASE="checkpoint: a later run cannot sync the record"
rm -rf "$WORK/cases/checkpoint-nosync"
CASE_DIR="$WORK/cases/checkpoint-nosync"; cp -R "$WORK/after-checkpoint" "$CASE_DIR"; export CASE_DIR
PROJECT_ROOT="$CASE_DIR/captua"; export PROJECT_ROOT
export CAPTUA_TEST_STATE="$CASE_DIR/state"
REC_DUMP="$(rec_dump)" write_record checkpointed
: > "$CASE_DIR/log"
snapshot before
CAPTUA_TEST_FSYNC_FAIL="step checkpointed" run_update --yes
eq "$RC" 1 "exit status"
has "step: checkpointed"
has "could not be made durable"
unchanged
exists "$REC_REL" "the crossing record"

# ── Round 2, rule 3: the finishing run completes the frontend record ───────
CASE="checkpoint: the finishing run cannot write the frontend record"
rm -rf "$WORK/cases/checkpoint-nofrontend"
CASE_DIR="$WORK/cases/checkpoint-nofrontend"; cp -R "$WORK/after-checkpoint" "$CASE_DIR"; export CASE_DIR
PROJECT_ROOT="$CASE_DIR/captua"; export PROJECT_ROOT
export CAPTUA_TEST_STATE="$CASE_DIR/state"
REC_DUMP="$(rec_dump)" write_record checkpointed
mkdir -p "$CAPTUA_TEST_STATE/backups/last-deployed-frontend.tmp"
: > "$CASE_DIR/log"
run_update --yes
eq "$RC" 1 "exit status"
exists "$REC_REL" "the crossing record"
eq "$(rec_step)" checkpointed "the record is at checkpointed"
active
unlogged "systemctl stop"

# ── Round 2, rule 4: pre-update-SHA resolved before the dump is chosen ─────
for older in no yes; do
    setup_unit "binding: an abbreviated pre-update-SHA ($older older unbound dump)" ordinary
    run_update --yes
    C_DUMP="$(newest_dump)"
    printf '%s\n' "$(printf '%s' "$SHA_C" | cut -c1-12)" > "$CAPTUA_TEST_STATE/backups/pre-update-SHA"
    if [ "$older" = yes ]; then
        OLD_DUMP="$CAPTUA_TEST_STATE/backups/pre-update-20260101-000000.sql.gz"
        { echo "-- dump taken by the old release"; seq 1 300; } | gzip > "$OLD_DUMP"; chmod 0600 "$OLD_DUMP"
        touch -t 202601010000 "$OLD_DUMP"
    fi
    CASE="$CASE: the default rollback"
    : > "$CASE_DIR/log"; rm -f "$CASE_DIR/restored.sql"
    run_rollback
    eq "$RC" 0 "exit status"
    eq "$(head -n 1 "$CASE_DIR/restored.sql" 2>/dev/null)" "$(gunzip -c "$C_DUMP" | head -n 1)" "the dump bound to C was restored"
    head_is "$SHA_C" C
done
setup_unit "binding: a pre-update-SHA that is not a commit here" ordinary
run_update --yes
echo "abcdef1234567890abcdef1234567890abcdef12" > "$CAPTUA_TEST_STATE/backups/pre-update-SHA"
CASE="$CASE: the default rollback"
: > "$CASE_DIR/log"
run_rollback
eq "$RC" 1 "exit status"
has "could not be resolved"
unlogged "psql"

# ── Round 3: the bridge's bytes ─────────────────────────────────────────────
CASE="fixture"
setup_unit "the bridge's bytes" crossed
if [ "$(tail -c 1 "$CAPTUA_TEST_STATE/$REC_REL" | od -An -c | tr -d ' ')" = '\n' ]; then
    fail "the bridge's record ends with a newline (the fixture is not the bridge's bytes)"
else
    ok "the bridge's record has no final newline, as the bridge writes it"
fi
run_update --yes
eq "$RC" 0 "exit status"
logged "phase installing"
absent "$REC_REL" "the crossing record"
# What crossing_set_phase writes, byte for byte, is the bridge's record with
# the new step, a final newline and the dump line: the form REC_DUMP adds.
setup_unit "the bridge's bytes, then this release's" crossed
CAPTUA_UPDATE_KILL_AT=term:checkpointed run_update --yes
eq "$RC" 143 "exit status"
cp "$CAPTUA_TEST_STATE/$REC_REL" "$CASE_DIR/written"
REC_DUMP="$(rec_dump)" write_record checkpointed
if cmp -s "$CASE_DIR/written" "$CAPTUA_TEST_STATE/$REC_REL"; then ok "crossing_set_phase's bytes are the fixture's"; else fail "crossing_set_phase wrote other bytes (cmp $CASE_DIR/written $CAPTUA_TEST_STATE/$REC_REL)"; fi
# A bridge record with a blank line after it is still refused: only the
# final newline is optional.
setup_unit "the bridge's record with a blank line added" crossed
printf '\n\n' >> "$CAPTUA_TEST_STATE/$REC_REL"
run_update --yes
eq "$RC" 1 "exit status"
eq "$(rec_step)" crossed "the record is at crossed"
unlogged "build frontend"

# ── Round 3: the finishing run records the running image or keeps the record
CASE="checkpoint: the finishing run cannot read the frontend image"
rm -rf "$WORK/cases/checkpoint-noimage"
CASE_DIR="$WORK/cases/checkpoint-noimage"; cp -R "$WORK/after-checkpoint" "$CASE_DIR"; export CASE_DIR
PROJECT_ROOT="$CASE_DIR/captua"; export PROJECT_ROOT
export CAPTUA_TEST_STATE="$CASE_DIR/state"
REC_DUMP="$(rec_dump)" write_record checkpointed
: > "$CASE_DIR/log"
FAKE_FRONTEND_PS_FAIL_ONCE="$CASE_DIR/ps-failed" run_update --yes
if [ -f "$CASE_DIR/ps-failed" ]; then ok "the image lookup failed"; else fail "the image lookup did not fail"; fi
eq "$RC" 1 "exit status"
exists "$REC_REL" "the crossing record"
eq "$(rec_step)" checkpointed "the record is at checkpointed"
active
unlogged "systemctl stop"
unlogged "durable remove $(bk backups/last-deployed-frontend)"
CASE="$CASE: next run"
: > "$CASE_DIR/log"
FAKE_FRONTEND_PS_FAIL_ONCE="$CASE_DIR/ps-failed" run_update --yes
eq "$RC" 0 "exit status"
absent "$REC_REL" "the crossing record"
before "durable write $(bk backups/last-deployed-frontend)" "durable remove $(bk etc-captua/crossing)"
frontend_completed_then_rollback

# ── Round 4: the crossed success path records the running image or keeps
#    the record ───────────────────────────────────────────────────────────────
setup_unit "crossed install: the frontend image cannot be read after the checkpoint" crossed
FAKE_FRONTEND_PS_FAIL_AT_CHECKPOINT="$CASE_DIR/ps-failed" run_update --yes
if [ -f "$CASE_DIR/ps-failed" ]; then ok "the image lookup failed at the checkpoint"; else fail "the image lookup did not fail"; fi
eq "$RC" 1 "exit status"
eq "$(rec_step)" checkpointed "the record is at checkpointed"
active
kept_running
absent "$FLAG_REL" "the start flag"
unlogged "durable remove $(bk backups/last-deployed-frontend)"
has "It is left running"
CASE="$CASE: next run"
: > "$CASE_DIR/log"
run_update --yes
eq "$RC" 0 "exit status"
absent "$REC_REL" "the crossing record"
unlogged "systemctl stop"
before "durable write $(bk backups/last-deployed-frontend)" "durable remove $(bk etc-captua/crossing)"
frontend_completed_then_rollback

echo ""
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
