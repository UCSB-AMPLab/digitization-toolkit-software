#!/bin/bash
# Tests for scripts/rollback-across-merge.sh: the way back from the merged
# layout to the checkout the bridge release kept at <root>.pre-merge. It
# runs on a crossing record at crossed, installing, migrating or starting
# (the crossed install stopped before its checkpoint); it refuses anything
# else, a completed crossing included. Its phases (stopping, restoring, exchanging,
# reinstalling, starting, done) are kept in /etc/dtk/rollback-across-merge.
#
#   bash scripts/tests/rollback-across-merge.test.sh
#   BRIDGE_REPO=<a clone holding commit f532f6d> bash scripts/tests/rollback-across-merge.test.sh
#
# The scripts are run whole, against real git checkouts built in a
# temporary directory: submodules backend and frontend, a superproject at A
# (the layout before the merge, with the bridge release's update.sh,
# bridge-update.sh), the merged layout C on top of A (its first parent),
# with this release's update.sh, rollback-update.sh and
# rollback-across-merge.sh, a later D, and E, a commit beside A. A unit
# reaches its state through the real scripts: the bridge's crossing (the
# full case), or a crossed state written by the bridge's own record writer
# (bridge-crossing-record.sh), then this release's crossed install, failed
# where a case says. /var/lib/dtk, /etc/dtk and /etc/systemd/system point
# at the case's state directory, as in update-crossed.test.sh, whose fakes
# these are, with one change: the database is a file, db_content, that
# pg_dump prints after a comment line, that a load replaces, that a
# migration and a started version (FAKE_WRITES_ON_START) add a row to, and
# whose role password, when db_password holds one, is the only one /health
# answers for.
#
# With BRIDGE_REPO naming a repository that holds f532f6d, one check
# compares bridge-update.sh with that commit's scripts/update.sh; without it
# the check prints SKIP.
#
# Version: 0.4.0

set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(dirname "$HERE")"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rollback-across-merge-test.XXXXXX")"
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

# ── The bridge's update.sh: the copy, and the check against its commit ──────
BRIDGE_COPY="$WORK/bridge-update.sh"
sed '1,/^# ---- verbatim from f532f6d:scripts\/update.sh ----$/d' "$HERE/bridge-update.sh" > "$BRIDGE_COPY"
CASE="bridge-update.sh"
if [ -n "${BRIDGE_REPO:-}" ] && git -C "$BRIDGE_REPO" cat-file -e f532f6d 2>/dev/null; then
    if git -C "$BRIDGE_REPO" show f532f6d:scripts/update.sh | cmp -s - "$BRIDGE_COPY"; then
        ok "the copy is byte for byte f532f6d:scripts/update.sh"
    else
        fail "the copy differs from f532f6d:scripts/update.sh"
    fi
else
    echo "  SKIP  $CASE: f532f6d cannot be read here (set BRIDGE_REPO), so the copy is not compared"
fi

# ── Fakes (update-crossed.test.sh's, with the database kept in db_content) ──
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
[ ! -e "$DTK_TEST_STATE/dtk-update-page.wanted" ] || echo "page-marker present" >> "$CASE_DIR/log"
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
        if [ -f "$DTK_TEST_STATE/systemd/dtk.service.d/unresolved.conf" ] \
           && [ -e "$DTK_TEST_STATE/etc-dtk/unresolved-deployment" ]; then
            echo "condition failed: start skipped" >> "$CASE_DIR/log"
            exit 0
        fi
        echo "$(date +%s) Started dtk.service - Digitization Toolkit." >> "$CASE_DIR/journal"
        cat "$PROJECT_ROOT/VERSION" >> "$S/started"
        # FAKE_WRITES_ON_START: the versions that save a row once started.
        case " ${FAKE_WRITES_ON_START:-} " in
            *" $(cat "$PROJECT_ROOT/VERSION") "*) echo "row written by $(cat "$PROJECT_ROOT/VERSION")" >> "$CASE_DIR/db_content" ;;
        esac
        touch "$S/active" "$CASE_DIR/docker/db_running"
        cp "$CASE_DIR/docker/tag_dtk-frontend_latest" "$CASE_DIR/docker/frontend_container"
        exit 0 ;;
    *) exit 0 ;;
esac
EOF

cat > "$FAKEBIN/curl" <<'EOF'
#!/bin/bash
echo "curl $*" >> "$CASE_DIR/log"
# FAKE_KILL_ON_HEALTH: a power cut while update.sh waits for C's /health.
if [ -n "${FAKE_KILL_ON_HEALTH:-}" ] && grep -qx C "$CASE_DIR/sys/started" 2>/dev/null; then
    kill -KILL "$(head -n 1 "$DTK_TEST_STATE/dtk-update.lock")"; exit 7
fi
S="$CASE_DIR/sys"
[ -f "$S/active" ] || exit 7
last="$(tail -n 1 "$S/started" 2>/dev/null)"
UPD="$(head -n 1 "$DTK_TEST_STATE/dtk-update.lock" 2>/dev/null)"
# Hooks on the new version's first health check (C, the crossing's target):
#   FAKE_TERM_ON_HEALTH    SIGTERM to update.sh
#   FAKE_BLOCK_FLAG        a directory at the flag's temporary name, so the
#                          flag cannot be set again
#   FAKE_BLOCK_RECORD      a directory at the record's temporary name, so the
#                          checkpointed phase cannot be written
if [ "$last" = C ] && [ ! -f "$CASE_DIR/health_hooked" ]; then
    touch "$CASE_DIR/health_hooked"
    [ -z "${FAKE_BLOCK_FLAG:-}" ] || mkdir -p "$DTK_TEST_STATE/etc-dtk/unresolved-deployment.tmp"
    [ -z "${FAKE_BLOCK_RECORD:-}" ] || mkdir -p "$DTK_TEST_STATE/etc-dtk/crossing.tmp"
    [ -z "${FAKE_TERM_ON_HEALTH:-}" ] || { kill -TERM "$UPD"; exit 7; }
fi
# The backend connects with the .env of the checkout started: with a role
# password in db_password, only that password answers.
if [ -f "$CASE_DIR/db_password" ] \
        && [ "$(sed -n 's/^DATABASE_PASSWORD=//p' "$PROJECT_ROOT/.env" 2>/dev/null)" != "$(cat "$CASE_DIR/db_password")" ]; then
    exit 22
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
        if [ -n "${FAKE_DAMAGE_RECORD_ON_INSTALL:-}" ] && [ -f "$DTK_TEST_STATE/etc-dtk/crossing" ]; then
            grep -v '^target ' "$DTK_TEST_STATE/etc-dtk/crossing" > "$CASE_DIR/damaged"
            cat "$CASE_DIR/damaged" > "$DTK_TEST_STATE/etc-dtk/crossing"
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
            cp "$DTK_TEST_STATE/etc-dtk/crossing" "$CASE_DIR/record_at_migrate" 2>/dev/null
            [ -z "${FAKE_KILL_ON_MIGRATE:-}" ] || { kill-update KILL "$PPID"; sleep 1; }
            echo migrated > "$CASE_DIR/db_state"
            echo "migrated row" >> "$CASE_DIR/db_content"
            [ -z "${FAKE_HUP_ON_MIGRATE:-}" ] || kill-update HUP "$PPID"
            if [ -n "${FAKE_BLOCK_GUARD_ON_MIGRATE:-}" ]; then
                # A file where the drop-in's directory goes: from here the
                # start guard cannot be installed.
                rm -rf "$DTK_TEST_STATE/systemd/dtk.service.d"; : > "$DTK_TEST_STATE/systemd/dtk.service.d"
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
# dbfile <args>: the file holding the database `-d <name>` names: db_content,
# or db_content.<name> for the name FAKE_OTHER_DB gives.
dbfile() {
    local n="" a prev=""
    for a in "$@"; do [ "$prev" = -d ] && n="$a"; prev="$a"; done
    if [ -n "${FAKE_OTHER_DB:-}" ] && [ "$n" = "$FAKE_OTHER_DB" ]; then
        echo "$CASE_DIR/db_content.$n"
    else
        echo "$CASE_DIR/db_content"
    fi
}
if [ "$1" = compose ]; then
    shift
    # -f <file> and --env-file <file>; the first -f file is kept, for its
    # "# db-port: <n>" line (config --format json, below).
    CFILE=""
    while [ "$1" = "-f" ] || [ "$1" = "--env-file" ]; do
        [ "$1" != "-f" ] || [ -n "$CFILE" ] || CFILE="$2"
        shift 2
    done
    sub="$1"; shift
    case "$sub" in
        config)
            # FAKE_NO_CONFIG_IMAGES: a Compose that gives no implicit name for
            # the build-only frontend; FAKE_NO_PROJECT_NAME: no name: line.
            # FAKE_TERM_ON_CONFIG: a signal while step 0a asks for the
            # frontend image's name, before anything is written.
            if [ -n "${FAKE_TERM_ON_CONFIG:-}" ] && [ ! -f "$CASE_DIR/termed" ]; then
                touch "$CASE_DIR/termed"; kill -TERM "$(head -n 1 "$DTK_TEST_STATE/dtk-update.lock")"; sleep 1
            fi
            # --format json: the db service publishing 127.0.0.1:<port>:5432:
            # the port the first compose file's "# db-port:" line names, or
            # FAKE_COMPOSE_DB_PORT, or 5432.
            if [ "${1:-}" = "--format" ] && [ "${2:-}" = json ]; then
                port="$(sed -n 's/^# db-port: //p' "$CFILE" 2>/dev/null | head -n 1)"
                printf '{"name":"dtk","services":{"db":{"ports":[{"mode":"ingress","host_ip":"127.0.0.1","target":5432,"published":"%s","protocol":"tcp"}]}}}\n' "${port:-${FAKE_COMPOSE_DB_PORT:-5432}}"
                exit 0
            fi
            if [ "${1:-}" = "--images" ]; then
                [ -n "${FAKE_NO_CONFIG_IMAGES:-}" ] || echo "dtk-frontend"
            else
                [ -n "${FAKE_NO_PROJECT_NAME:-}" ] || echo "name: dtk"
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
                            && grep -qx 'step checkpointed' "$DTK_TEST_STATE/etc-dtk/crossing" 2>/dev/null; then
                        touch "$FAKE_FRONTEND_PS_FAIL_AT_CHECKPOINT"; echo "compose: error" >&2; exit 1
                    fi
                    [ -f "$D/frontend_container" ] && echo cid-frontend ;;
            esac
            exit 0 ;;
        build)
            [ -z "${FAKE_TERM_ON_BUILD:-}" ] || { kill -TERM "$(head -n 1 "$DTK_TEST_STATE/dtk-update.lock")"; sleep 1; }
            [ -z "${FAKE_BUILD_FAIL:-}" ] || { echo "npm ERR! network" >&2; exit 1; }
            # FAKE_BUILD_IMG: the image id this build produces (NEW_IMG).
            echo "${FAKE_BUILD_IMG:-$NEW_IMG}" > "$D/tag_dtk-frontend_latest"; touch "$D/known_${FAKE_BUILD_IMG:-$NEW_IMG}" ;;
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
                    # A comment line of its own, then the database as it is
                    # now (db_content), as pg_dump writes data: every row in
                    # a table's COPY block. COPY blocks are printed as they
                    # are; the lines outside any (rows a migration or a
                    # started version added) follow, in a table and block of
                    # their own. Every COPY block has its CREATE TABLE line.
                    echo "-- dump $n"
                    awk 'c == 0 && /^COPY .* FROM stdin;$/ { c = 1; print; next }
                         c == 1 { print; if ($0 == "\\.") c = 0; next }
                         /^CREATE TABLE / { print; next }
                         { free[++n] = $0 }
                         END { if (n) { print "CREATE TABLE public.fake_rows (line text);"; print "COPY public.fake_rows (line) FROM stdin;"; for (i = 1; i <= n; i++) print free[i]; print "\\." } }' \
                        "$(dbfile "$@")" 2>/dev/null ;;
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
                            if [ -n "${FAKE_RESTORE_FAIL:-}" ]; then
                                echo "partly loaded" > "$(dbfile "$@")"; exit 3
                            fi
                            printf '%s\n' "$input" > "$CASE_DIR/restored.sql"
                            printf '%s\n' "$input" | grep -v '^--' > "$(dbfile "$@")"
                            echo restored > "$CASE_DIR/db_state"
                        fi
                    fi ;;
            esac ;;
    esac
    exit 0
fi
case "$1" in
    tag)
        if [ -n "${FAKE_RETAG_FAIL:-}" ] && [ "$3" = dtk-frontend ]; then exit 1; fi
        id="$(resolve "$2")"; [ -n "$id" ] || exit 1
        echo "$id" > "$D/$(norm "$3")" ;;
    image)
        case "$2" in
            inspect) id="$(resolve "${!#}")"; [ -n "$id" ] && echo "$id" || exit 1 ;;
            ls) for f in "$D"/tag_dtk-frontend_*; do [ -e "$f" ] && echo "${f##*/tag_dtk-frontend_}"; done ;;
            rm) rm -f "$D/$(norm "$3")" ;;
        esac ;;
    container)
        # FAKE_TERM_AFTER_CHECKPOINT=<sha>: once last-deployed-SHA names it,
        # SIGTERM the running update.sh (its pid is in the update lock file).
        if [ -n "${FAKE_TERM_AFTER_CHECKPOINT:-}" ] \
                && [ "$(cat "$DTK_TEST_STATE/backups/last-deployed-SHA" 2>/dev/null)" = "$FAKE_TERM_AFTER_CHECKPOINT" ] \
                && [ ! -f "$CASE_DIR/termed" ]; then
            touch "$CASE_DIR/termed"
            kill -TERM "$(head -n 1 "$DTK_TEST_STATE/dtk-update.lock")"
        fi
        [ -f "$D/frontend_container" ] || exit 1
        case "$*" in
            *Config.Image*) [ -z "${FAKE_NO_CONTAINER_NAME:-}" ] || exit 1; echo "dtk-frontend" ;;
            *) cat "$D/frontend_container" ;;
        esac ;;
    ps) exit 0 ;;
    network) exit 1 ;;
esac
exit 0
EOF
# date: the real one, except that with FAKE_STAMP set the stamp format
# +%Y%m%d-%H%M%S prints it.
REAL_DATE="$(command -v date)"; export REAL_DATE
cat > "$FAKEBIN/date" <<'EOF2'
#!/bin/sh
if [ -n "${FAKE_STAMP:-}" ] && [ "$*" = "+%Y%m%d-%H%M%S" ]; then echo "$FAKE_STAMP"; exit 0; fi
exec "$REAL_DATE" "$@"
EOF2
chmod +x "$FAKEBIN/date"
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
    case " $* " in *"/d"*"etc-dtk/crossing"*) echo "sed: read error" >&2; exit 4 ;; esac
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
export FAKE_HEALTHY_VERSIONS="A C D E"

# ── Fixture ─────────────────────────────────────────────────────────────────
UP="$WORK/up"
mkdir -p "$UP"
for sub in backend frontend; do
    git init -q "$UP/$sub"
done
printf '.pixi/\n' > "$UP/backend/.gitignore"
echo "lock-A" > "$UP/backend/pixi.lock"; g -C "$UP/backend" add -A; g -C "$UP/backend" commit -m A
echo "fe-A" > "$UP/frontend/app";        g -C "$UP/frontend" add -A; g -C "$UP/frontend" commit -m A
# The backend's settings module, which rollback-across-merge.sh runs with the
# old checkout's environment: with BACKEND_CONFIG and BACKEND_PYTHON (the
# real backend/app/core/config.py and a python with its dependencies), the
# real one; otherwise this stand-in, which reads the files as python-dotenv
# 1.1.1 and pydantic-settings do for the four database settings: the last
# binding of a key wins, a bare key (no "=") unsets it, the defaults are the
# backend's.
mkdir -p "$UP/backend/app/core"
: > "$UP/backend/app/core/__init__.py"
if [ -n "${BACKEND_CONFIG:-}" ] && [ -n "${BACKEND_PYTHON:-}" ]; then
    cp "$BACKEND_CONFIG" "$UP/backend/app/core/config.py"
    echo "  (the backend's own settings module, $BACKEND_CONFIG, with $BACKEND_PYTHON)"
else
cat > "$UP/backend/app/core/config.py" <<'EOF'
"""Test stand-in for the backend's settings (see rollback-across-merge.test.sh)."""
import codecs, os, re

ENV_FILES = ("../.env", "@OFFSITE@")
_ws = re.compile(r"\s*", re.M)
_sp = re.compile(r"[^\S\r\n]*")
_export = re.compile(r"(?:export[^\S\r\n]+)?")
_qkey = re.compile(r"'([^']+)'")
_key = re.compile(r"([^=\#\s]+)")
_eq = re.compile(r"(=[^\S\r\n]*)")
_sq = re.compile(r"'((?:\\'|[^'])*)'")
_dq = re.compile(r'"((?:\\"|[^"])*)"')
_uq = re.compile(r"([^\r\n]*)")
_comment = re.compile(r"(?:[^\S\r\n]*#[^\r\n]*)?")
_eol = re.compile(r"[^\S\r\n]*(?:\r\n|\n|\r|$)")
_rest = re.compile(r"[^\r\n]*(?:\r|\n|\r\n)?")
_dqe = re.compile(r"\\[\\'\"abfnrtv]")
_sqe = re.compile(r"\\[\\']")


def _decode(rx, s):
    return rx.sub(lambda m: codecs.decode(m.group(0), "unicode-escape"), s)


def _bindings(text):
    pos = 0

    def rd(rx):
        nonlocal pos
        m = rx.match(text, pos)
        if m is None:
            raise ValueError()
        pos = m.end()
        return m.groups()

    while pos < len(text):
        try:
            rd(_ws)
            if pos >= len(text):
                return
            rd(_export)
            c = text[pos:pos + 1]
            key = None if c == "#" else (rd(_qkey)[0] if c == "'" else rd(_key)[0])
            rd(_sp)
            value = None
            if text[pos:pos + 1] == "=":
                rd(_eq)
                c = text[pos:pos + 1]
                if c == "'":
                    value = _decode(_sqe, rd(_sq)[0])
                elif c == '"':
                    value = _decode(_dqe, rd(_dq)[0])
                elif c in ("", "\n", "\r"):
                    value = ""
                else:
                    value = re.sub(r"\s+#.*", "", rd(_uq)[0]).rstrip()
            rd(_comment)
            rd(_eol)
            if key is not None:
                yield key, value
        except ValueError:
            rd(_rest)


NEW_PREFIX = "CAPTUA_"
OLD_PREFIX = "DTK_"


def _names(suffix):
    return (NEW_PREFIX + suffix, OLD_PREFIX + suffix)


def Field(default=None, validation_alias=None):
    return default


class Settings:
    # The fields as the real module declares them (the names they are read
    # under follow from these lines, which rollback-across-merge.sh reads).
    DATABASE_USER: str = "user"
    DATABASE_HOST: str = "db"
    DATABASE_PORT: int = 5432
    DATABASE_NAME: str = "digitization_toolkit"
    DATA_DIR: str = Field(default="/var/lib/dtk", validation_alias=_names("DATA_DIR"))
    PROJECTS_ROOT: str = ""

    def __init__(self, _env_file=ENV_FILES):
        vals = {}
        for f in _env_file:
            try:
                text = open(f, encoding="utf-8").read()
            except OSError:
                continue
            last = {}
            for k, v in _bindings(text):
                last[k.upper()] = v
            for k, v in last.items():
                if v is None:
                    vals.pop(k, None)
                else:
                    vals[k] = v
        for k, v in os.environ.items():
            vals[k.upper()] = v
        self.DATABASE_NAME = vals.get("DATABASE_NAME", "digitization_toolkit")
        self.DATABASE_USER = vals.get("DATABASE_USER", "user")
        self.DATABASE_HOST = vals.get("DATABASE_HOST", "db")
        self.DATABASE_PORT = int(vals.get("DATABASE_PORT", "5432"))
        self.PROJECTS_ROOT = vals.get("PROJECTS_ROOT", "")
        self.DATA_DIR = vals.get("CAPTUA_DATA_DIR") or vals.get("DTK_DATA_DIR") or "/var/lib/dtk"
EOF
fi
# The stand-in's second file, as offsite.env is the real module's: one path
# for the whole suite, written by the case that needs it.
OFFSITE_ENV="$WORK/offsite.env"
if grep -q '@OFFSITE@' "$UP/backend/app/core/config.py"; then
    sed -i.bak "s#@OFFSITE@#$OFFSITE_ENV#" "$UP/backend/app/core/config.py"; rm -f "$UP/backend/app/core/config.py.bak"
fi
g -C "$UP/backend" add -A; g -C "$UP/backend" commit -m "A, with its settings module"
TESTPATHS='s#/var/lib/dtk#$DTK_TEST_STATE#g; s#/etc/dtk#$DTK_TEST_STATE/etc-dtk#g; s#/etc/systemd/system#$DTK_TEST_STATE/systemd#g; s#/run/dtk-update.lock#$DTK_TEST_STATE/dtk-update.lock#g; s#/run/dtk-update-page.wanted#$DTK_TEST_STATE/dtk-update-page.wanted#g'
TESTPATHS="$TESTPATHS; s#/usr/local/bin/dtk-system-helper#$FAKEBIN/dtk-system-helper#g"
# This release's update.sh and rollback-update.sh name the captua paths:
# the same redirects for them.
TESTPATHS="$TESTPATHS"'; s#/var/lib/captua#$DTK_TEST_STATE#g; s#/etc/captua#$DTK_TEST_STATE/etc-dtk#g; s#/run/captua-update.lock#$DTK_TEST_STATE/dtk-update.lock#g; s#/run/captua-update-page.wanted#$DTK_TEST_STATE/dtk-update-page.wanted#g; s#/run/captua-nginx-page#$DTK_TEST_STATE/captua-nginx-page#g'"; s#/usr/local/bin/captua-system-helper#$FAKEBIN/dtk-system-helper#g"
TESTPATHS="$TESTPATHS; s#^CROSS_GEN_READER=\"ioctl\"#CROSS_GEN_READER=\"fake\"#"
printf '#!/bin/sh\necho "helper $*" >> "$CASE_DIR/log"\nexit 0\n' > "$FAKEBIN/dtk-system-helper"
chmod +x "$FAKEBIN/dtk-system-helper"
# fake_scripts <dir>: the provisioning scripts update.sh runs, as fakes that
# log their name and the VERSION of the checkout they are in.
fake_scripts() {
    local s
    for s in provision-chdk-usb provision-rclone install-network-permissions install-system-helper provision-hostname provision-clock; do
        printf '#!/bin/sh\necho "%s $(cat "$(dirname "$0")/../VERSION") $*" >> "$CASE_DIR/log"\n[ "${FAKE_FAIL_SCRIPT:-}" != "%s" ]\n' "$s" "$s" > "$1/scripts/$s.sh"
    done
    chmod +x "$1/scripts/"*.sh
}
git init -q "$UP/super"
mkdir -p "$UP/super/scripts"
sed "$TESTPATHS" "$BRIDGE_COPY" > "$UP/super/scripts/update.sh"
printf '#!/bin/bash\necho "the rollback-update.sh of the layout before the merge"\nexit 1\n' > "$UP/super/scripts/rollback-update.sh"
cp "$SCRIPTS/captua-env.sh" "$UP/super/scripts/captua-env.sh"
fake_scripts "$UP/super"
echo "services: {}" > "$UP/super/docker-compose.yml"
echo "services: {}" > "$UP/super/docker-compose.pi.yml"
printf '.env\n' > "$UP/super/.gitignore"
echo "A" > "$UP/super/VERSION"
g -C "$UP/super" submodule add "$UP/backend" backend
g -C "$UP/super" submodule add "$UP/frontend" frontend
g -C "$UP/super" add -A; g -C "$UP/super" commit -m A
SHA_A="$(git -C "$UP/super" rev-parse HEAD)"
# E: beside A, in the same layout (gitlinks), on branch side.
g -C "$UP/super" checkout -q -b side "$SHA_A"
echo "E" > "$UP/super/VERSION"; g -C "$UP/super" commit -qam E
SHA_E="$(git -C "$UP/super" rev-parse HEAD)"
g -C "$UP/super" checkout -q dev
# C: the merged layout on A, its first parent: the gitlinks replaced by the
# files they pin, this release's scripts. Branch merged; dev goes on to D.
MK="$WORK/make-merged"
git clone -q "$UP/super" "$MK" 2>/dev/null
g -C "$MK" checkout -q -B dev "$SHA_A"
g -C "$MK" rm -q --cached backend frontend
g -C "$MK" rm -q .gitmodules
for sub in backend frontend; do
    rm -rf "${MK:?}/$sub"; mkdir -p "$MK/$sub"
    git -C "$UP/$sub" archive HEAD | tar -x -C "$MK/$sub"
done
sed "$TESTPATHS" "$SCRIPTS/update.sh" > "$MK/scripts/update.sh"
sed "$TESTPATHS" "$SCRIPTS/captua-rename.sh" > "$MK/scripts/captua-rename.sh"
sed "$TESTPATHS" "$SCRIPTS/rollback-update.sh" > "$MK/scripts/rollback-update.sh"
# captua-names.sh with its new names through the same paths, and its old
# names (but the old update lock) under the case's state directory, where
# none exists, so the rename phase finds nothing to do.
sed "s/'/\"/g; /|\/run\/dtk-update.lock|/!s#^\(    \"[a-z-]*|\)/#\1@OLD@#; $TESTPATHS; s#@OLD@#\$DTK_TEST_STATE/old-names/#" "$SCRIPTS/captua-names.sh" > "$MK/scripts/captua-names.sh"
if [ -f "$SCRIPTS/rollback-across-merge.sh" ]; then
    sed "$TESTPATHS" "$SCRIPTS/rollback-across-merge.sh" > "$MK/scripts/rollback-across-merge.sh"
fi
printf '.env\n.pixi/\n' > "$MK/.gitignore"
echo "C" > "$MK/VERSION"
g -C "$MK" add -A; g -C "$MK" commit -m C
SHA_C="$(git -C "$MK" rev-parse HEAD)"
g -C "$MK" push -q origin dev:merged
echo "D" > "$MK/VERSION"; g -C "$MK" commit -qam D
SHA_D="$(git -C "$MK" rev-parse HEAD)"
g -C "$MK" push -q -f origin dev:dev
g -C "$UP/super" reset -q --hard "$SHA_D"
# B2: a backend commit no superproject commit pins.
echo "lock-B2" > "$UP/backend/pixi.lock"; g -C "$UP/backend" commit -qam B2
BACKEND_B2="$(git -C "$UP/backend" rev-parse HEAD)"
if [ "$(git -C "$UP/super" ls-tree "$SHA_C" -- backend | awk '{print $1}')" != 040000 ] \
        || [ "$(git -C "$UP/super" ls-tree "$SHA_A" -- backend | awk '{print $1}')" != 160000 ] \
        || [ "$(git -C "$UP/super" rev-parse "$SHA_C^1")" != "$SHA_A" ]; then
    echo "fixture: could not build the commits"; exit 1
fi
# The unit before the crossing: A on dev, tracking origin/merged, with its
# submodules.
TEMPLATE_A="$WORK/template-a"
git clone -q "$UP/super" "$TEMPLATE_A" 2>/dev/null
g -C "$TEMPLATE_A" reset --hard "$SHA_A"
g -C "$TEMPLATE_A" submodule update --init --recursive
g -C "$TEMPLATE_A" branch --set-upstream-to=origin/merged dev
# The old checkout's pixi environment: its python (ignored by the backend's
# .gitignore, as on a unit).
mkdir -p "$TEMPLATE_A/backend/.pixi/envs/default/bin"
# With the stand-in settings module, the environment's python-dotenv is a
# stand-in too: dotenv_values over the stand-in's own parser (the same
# rules), raw values, the last binding of a key winning.
if [ -n "${BACKEND_CONFIG:-}" ] && [ -n "${BACKEND_PYTHON:-}" ]; then
    printf '#!/bin/sh\nexec %s "$@"\n' "$BACKEND_PYTHON" > "$TEMPLATE_A/backend/.pixi/envs/default/bin/python"
else
    SITE="$TEMPLATE_A/backend/.pixi/standin-site"
    mkdir -p "$SITE/dotenv"
    cat > "$SITE/dotenv/__init__.py" <<'PYEOF'
"""Test stand-in for python-dotenv's dotenv_values (see rollback-across-merge.test.sh)."""
import os
import sys

sys.path.insert(0, os.getcwd())
from app.core.config import _bindings  # noqa: E402


def dotenv_values(dotenv_path=None, stream=None, verbose=False, interpolate=True, encoding="utf-8"):
    try:
        text = open(dotenv_path, encoding=encoding or "utf-8").read()
    except OSError:
        return {}
    values = {}
    for key, value in _bindings(text):
        values[key] = value
    return values
PYEOF
    printf '#!/bin/sh\nPYTHONPATH=%s exec python3 "$@"\n' ".pixi/standin-site" > "$TEMPLATE_A/backend/.pixi/envs/default/bin/python"
fi
chmod +x "$TEMPLATE_A/backend/.pixi/envs/default/bin/python"
# The merged checkout, as a crossing leaves it: C on dev, tracking
# origin/dev (at D, for an ordinary update after the crossing).
TEMPLATE_C="$WORK/template-c"
git clone -q "$UP/super" "$TEMPLATE_C" 2>/dev/null
g -C "$TEMPLATE_C" reset --hard "$SHA_C"
if [ "$(git -C "$TEMPLATE_A" rev-parse HEAD)" != "$SHA_A" ] || [ ! -f "$TEMPLATE_A/backend/pixi.lock" ] \
        || [ "$(git -C "$TEMPLATE_C" rev-parse HEAD)" != "$SHA_C" ]; then
    echo "fixture: could not build the checkouts"; exit 1
fi

id_of() { python3 -c 'import os, sys; print("test-uuid:%d:1" % os.lstat(sys.argv[1]).st_ino)' "$1"; }
REC_REL="etc-dtk/crossing"
ACR_REL="etc-dtk/rollback-across-merge"
FLAG_REL="etc-dtk/unresolved-deployment"
DROPIN_REL="systemd/dtk.service.d/unresolved.conf"
DB_START="row-1 saved before the crossing
CREATE TABLE public.collections (id integer, name text, description text, filename_stem text, created_at timestamp);
CREATE TABLE public.record_images (id integer, record_id integer, filename text, file_path text, format text, is_current boolean, master_freed_at timestamp, master_freed_bytes bigint);
CREATE TABLE public.records (id integer, title text, collection_id integer, capture_mode text);
COPY public.collections (id, name, description, filename_stem, created_at) FROM stdin;
\\.
COPY public.record_images (id, record_id, filename, file_path, format, is_current, master_freed_at, master_freed_bytes) FROM stdin;
\\.
COPY public.records (id, title, collection_id, capture_mode) FROM stdin;
\\.
$(seq 1 300)"

# write_record <step>: the crossing record, by the bridge's own writer.
write_record() {
    local root; root="$(cd "$PROJECT_ROOT" && pwd -P)"
    (
        # shellcheck source=bridge-crossing-record.sh
        . "$HERE/bridge-crossing-record.sh"
        CROSS_RECORD="$DTK_TEST_STATE/$REC_REL"
        CROSS_ROOT="$root"
        CROSS_ROOT_ID="${REC_ROOTID:-$(id_of "$PROJECT_ROOT.pre-merge")}"
        CROSS_NEW="$root.new"
        CROSS_NEW_ID="${REC_NEWID:-$(id_of "$PROJECT_ROOT")}"
        CROSS_PRE_DIR="$root.pre-merge"
        CROSS_OLD="$SHA_A"
        CROSS_TARGET="$SHA_C"
        CROSS_FLAG=crossing
        CROSS_SERVICE=stopped
        crossing_record "$1"
    ) || { echo "fixture: the bridge's crossing_record failed"; exit 1; }
}

# new_case <name>: the case directory, the unit's state before the
# crossing (A deployed, serving), no checkout yet.
new_case() {
    CASE="$1"
    CASE_DIR="$WORK/cases/$(echo "$CASE" | tr ' /:,' '____')"
    mkdir -p "$CASE_DIR/sys" "$CASE_DIR/docker"
    export CASE_DIR
    PROJECT_ROOT="$CASE_DIR/dtk"
    export PROJECT_ROOT
    export DTK_TEST_STATE="$CASE_DIR/state"
    mkdir -p "$DTK_TEST_STATE/backups"
    echo "$SHA_A" > "$DTK_TEST_STATE/backups/last-deployed-SHA"
    printf 'sha: %s\nimage: %s\n' "$SHA_A" "$OLD_IMG" > "$DTK_TEST_STATE/backups/last-deployed-frontend"
    touch "$CASE_DIR/docker/known_$OLD_IMG"
    echo "$OLD_IMG" > "$CASE_DIR/docker/tag_dtk-frontend_latest"
    printf '%s\n' "$DB_START" > "$CASE_DIR/db_content"
    echo "schema-A" > "$CASE_DIR/db_state"
    echo "lock-A" > "$CASE_DIR/pixi_env"
    : > "$CASE_DIR/log"
}
# setup_crossed <name>: the state a completed crossing leaves (C at the
# root, A at .pre-merge, the flag and drop-in set, the service stopped, the
# record at crossed), the record written by the bridge's writer.
setup_crossed() {
    new_case "$1"
    cp -R "$TEMPLATE_C" "$PROJECT_ROOT"
    cp -R "$TEMPLATE_A" "$PROJECT_ROOT.pre-merge"
    # DATABASE_HOST as a unit's .env has it (and .env.example), comment and all.
    printf '%s\n' CAPTUA_UNIT=bench DATABASE_PASSWORD=pw-1 \
        "DATABASE_HOST=localhost  # Production native backend; Docker overrides to 'db'" > "$PROJECT_ROOT/.env"
    cp "$PROJECT_ROOT/.env" "$PROJECT_ROOT.pre-merge/.env"
    echo "$SHA_A" > "$DTK_TEST_STATE/backups/pre-update-SHA"
    { echo "-- dump taken by the bridge release"; seq 1 300; } | gzip > "$DTK_TEST_STATE/backups/pre-update-20260101-000000.sql.gz"
    echo "A" > "$CASE_DIR/sys/started"
    mkdir -p "$DTK_TEST_STATE/etc-dtk" "$(dirname "$DTK_TEST_STATE/$DROPIN_REL")"
    chmod 0700 "$DTK_TEST_STATE/etc-dtk"
    : > "$DTK_TEST_STATE/$FLAG_REL"
    chmod 0600 "$DTK_TEST_STATE/$FLAG_REL"
    printf '[Unit]\nConditionPathExists=!%s\n' "$DTK_TEST_STATE/$FLAG_REL" > "$DTK_TEST_STATE/$DROPIN_REL"
    write_record crossed
    : > "$CASE_DIR/log"
}
# setup_installed <name>: setup_crossed, then the crossed install, to the
# end (a completed crossing: no record, pre-update-SHA crossed-merge, C
# serving), which this script refuses.
setup_installed() {
    setup_crossed "$1"
    run_update --yes
    if [ "$RC" -ne 0 ] || [ -e "$DTK_TEST_STATE/$REC_REL" ]; then
        echo "fixture: the crossed install did not complete ($CASE_DIR/out)"; exit 1
    fi
    : > "$CASE_DIR/log"
}
# setup_failed_install <name> <fail point>: setup_crossed, then the crossed
# install, failed at <fail point> (rule 1 at installing, migrating or
# starting).
setup_failed_install() {
    setup_crossed "$1"
    DTK_UPDATE_FAIL_AT="$2" run_update --yes
    : > "$CASE_DIR/log"
}

# setup_migrating <name>: the crossed install, failed during its migration:
# the crossing record at migrating, naming the dump, the database migrated.
setup_migrating() { setup_failed_install "$1" migrate; }

envrun() {  # envrun <script> [args...]: leaves OUT and RC
    local script="$1"; shift
    OUT="$(PATH="$FAKEBIN:$PATH" SUDO_USER="$(whoami)" DTK_UPDATE_HEALTH_TIMEOUT=0 DTK_TEST_DURABLE_LOG="$CASE_DIR/log" \
        bash "$script" "$@" 2>&1 </dev/null)"
    RC=$?
    { echo "=== $script $*"; echo "$OUT"; } >> "$CASE_DIR/out"
}
run_update() { envrun "$PROJECT_ROOT/scripts/update.sh" "$@"; }
run_rollback() { envrun "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$@"; }
# across_script: the script where it is now: in the merged checkout, at the
# root until the exchange, at <root>.pre-merge between the exchange and the
# rename, and at <root>.post-merge after it.
across_script() {
    local d
    # No rollback under way: the merged checkout at the root, when there is
    # one (a second crossing), is where it is run from.
    if [ ! -e "$DTK_TEST_STATE/$ACR_REL" ] && [ -f "$PROJECT_ROOT/scripts/rollback-across-merge.sh" ]; then
        echo "$PROJECT_ROOT/scripts/rollback-across-merge.sh"; return
    fi
    for d in "$PROJECT_ROOT.post-merge" "$PROJECT_ROOT" "$PROJECT_ROOT.pre-merge"; do
        if [ -f "$d/scripts/rollback-across-merge.sh" ]; then
            echo "$d/scripts/rollback-across-merge.sh"; return
        fi
    done
    echo "$PROJECT_ROOT/scripts/rollback-across-merge.sh"
}
run_across() { envrun "$(across_script)" "$@"; }

has()     { case "$OUT" in *"$1"*) ok "says: $1" ;; *) fail "does not say: $1 (output in $CASE_DIR/out)" ;; esac; }
hasnt()   { case "$OUT" in *"$1"*) fail "says: $1" ;; *) ok "does not say: $1" ;; esac; }
eq()      { if [ "$1" = "$2" ]; then ok "$3"; else fail "$3: got '$1', expected '$2'"; fi; }
logged()  { if grep -qF -- "$1" "$CASE_DIR/log" 2>/dev/null; then ok "ran: $1"; else fail "did not run: $1"; fi; }
unlogged(){ if grep -qF -- "$1" "$CASE_DIR/log" 2>/dev/null; then fail "ran: $1"; else ok "did not run: $1"; fi; }
head_of() { git --git-dir="$1/.git" rev-parse HEAD 2>/dev/null; }
head_is() { eq "$(head_of "$PROJECT_ROOT")" "$1" "the root is on $2"; }
active()  { if [ -f "$CASE_DIR/sys/active" ]; then ok "dtk is active"; else fail "dtk is not active"; fi; }
inactive(){ if [ -f "$CASE_DIR/sys/active" ]; then fail "dtk is active"; else ok "dtk is not active"; fi; }
exists()  { if [ -e "$DTK_TEST_STATE/$1" ] || [ -L "$DTK_TEST_STATE/$1" ]; then ok "$2 exists"; else fail "$2 is missing"; fi; }
absent()  { if [ -e "$DTK_TEST_STATE/$1" ] || [ -L "$DTK_TEST_STATE/$1" ]; then fail "$2 exists"; else ok "$2 is gone"; fi; }
dir_exists() { if [ -d "$1" ]; then ok "$2 exists"; else fail "$2 is missing"; fi; }
dir_absent() { if [ -e "$1" ] || [ -L "$1" ]; then fail "$2 exists"; else ok "$2 is gone"; fi; }
acr_field() { sed -n "s/^$1 //p" "$DTK_TEST_STATE/$ACR_REL" 2>/dev/null; }
acr_step()  { acr_field step; }
rec_step()  { sed -n 's/^step //p' "$DTK_TEST_STATE/$REC_REL" 2>/dev/null; }
crossed_dump() { ls -1t "$DTK_TEST_STATE/backups"/pre-update-*.for-crossed-merge.sql.gz 2>/dev/null | head -n 1; }
# norm_dump <dump>: its SQL without the comment lines, as the fake loads it.
norm_dump() { gunzip -c "$1" | grep -v '^--'; }
db_is_dump() {
    if [ -n "$1" ] && cmp -s <(norm_dump "$1") "$CASE_DIR/db_content"; then ok "the database is the dump's"
    else fail "the database is not the dump's ($1)"; fi
}
db_not_restored() {
    if grep -qx "migrated row" "$CASE_DIR/db_content" 2>/dev/null || [ "${1:-}" = any ]; then ok "the database was not restored"
    else fail "the database was restored"; fi
}
snapshot() {
    { for f in "$REC_REL" "$ACR_REL" "$FLAG_REL" "$DROPIN_REL"; do echo "== $f"; cat "$DTK_TEST_STATE/$f" 2>&1; done
      ls -la "$DTK_TEST_STATE/etc-dtk" "$DTK_TEST_STATE/backups" 2>&1 | awk '$1 != "total" && $NF != "rollback-stems-at-risk" {print $1, $NF}'
      for d in "$PROJECT_ROOT" "$PROJECT_ROOT.pre-merge" "$PROJECT_ROOT.post-merge"; do
          echo "$d $(head_of "$d") $(python3 -c 'import os, sys; print(os.lstat(sys.argv[1]).st_ino)' "$d" 2>&1)"
          cat "$d/.env" 2>&1
      done
      cat "$CASE_DIR/db_content" "$CASE_DIR/docker/tag_dtk-frontend_latest" 2>&1
      ls "$CASE_DIR/sys" 2>&1
    } > "$CASE_DIR/$1"
}
unchanged() {
    snapshot after
    if cmp -s "$CASE_DIR/before" "$CASE_DIR/after"; then ok "nothing changed"; else fail "state changed (diff $CASE_DIR/before $CASE_DIR/after)"; fi
    for c in "systemctl stop" "systemctl start" "docker tag" "psql DROP" "install-system-helper"; do unlogged "$c"; done
}
# refused <expected text>...: a run that refuses, changing nothing.
refused() {
    local t
    : > "$CASE_DIR/log"
    snapshot before
    run_across --yes
    eq "$RC" 1 "exit status"
    for t in "$@"; do has "$t"; done
    has "Nothing has been changed"
    unchanged
}
ROOTP() { (cd "$PROJECT_ROOT" 2>/dev/null && pwd -P) || (cd "$(dirname "$PROJECT_ROOT")" && echo "$(pwd -P)/dtk"); }
# rolled_back: the end state. A at the root (its own checkout, by
# identity), the merged checkout at .post-merge, no .pre-merge, the
# database the dump's (or untouched, with "none"), the old image tagged and
# serving, the old helper reinstalled, A started and healthy, last-deployed
# naming A, no record, no sentinel, no flag.
rolled_back() {
    local dump="$1" pre_ino="$2"
    head_is "$SHA_A" A
    eq "$(python3 -c 'import os, sys; print(os.lstat(sys.argv[1]).st_ino)' "$PROJECT_ROOT")" "$pre_ino" "the root is the old checkout itself"
    dir_absent "$PROJECT_ROOT.pre-merge" "$PROJECT_ROOT.pre-merge"
    eq "$(head_of "$PROJECT_ROOT.post-merge")" "$SHA_C" "the merged checkout is kept at .post-merge"
    if [ "$dump" = none ]; then
        eq "$(grep -c 'migrated row' "$CASE_DIR/db_content")" 0 "the database was never migrated"
    else
        db_is_dump "$dump"
    fi
    eq "$(cat "$CASE_DIR/docker/tag_dtk-frontend_latest")" "$OLD_IMG" "dtk-frontend is the old image"
    eq "$(cat "$CASE_DIR/docker/frontend_container" 2>/dev/null)" "$OLD_IMG" "the old image serves"
    # In this run, or in the run a refusal (refuses_at) followed.
    if cat "$CASE_DIR/log.earlier" "$CASE_DIR/log" 2>/dev/null | grep -qF "install-system-helper A"; then ok "the old checkout's install-system-helper.sh ran"; else fail "the old checkout's install-system-helper.sh did not run"; fi
    if cat "$CASE_DIR/log.earlier" "$CASE_DIR/log" 2>/dev/null | grep -qF "install-network-permissions A"; then ok "the old checkout's install-network-permissions.sh ran"; else fail "the old checkout's install-network-permissions.sh did not run"; fi
    unlogged "provision-chdk-usb A"
    active
    eq "$(tail -n 1 "$CASE_DIR/sys/started")" A "A was started last"
    eq "$(cat "$DTK_TEST_STATE/backups/last-deployed-SHA")" "$SHA_A" "last-deployed-SHA is A"
    eq "$(cat "$DTK_TEST_STATE/backups/last-deployed-frontend" | tr '\n' ' ')" "sha: $SHA_A image: $OLD_IMG " "last-deployed-frontend names A and its image"
    absent "$ACR_REL" "the rollback record"
    absent "$REC_REL" "the crossing record"
    absent "$FLAG_REL" "the start flag"
    if [ "$(cat "$DTK_TEST_STATE/backups/pre-update-SHA" 2>/dev/null)" = crossed-merge ]; then
        fail "pre-update-SHA still reads crossed-merge"
    else ok "pre-update-SHA does not read crossed-merge"; fi
}
# stopped_at <phase>: a run that stopped at <phase>: the record there, the
# flag set, dtk not running.
stopped_at() {
    eq "$(acr_step)" "$1" "the rollback record is at $1"
    exists "$FLAG_REL" "the start flag"
    inactive
}
# refuses_at <phase>: the next run, without --resume-after-restore, refuses
# on the record at <phase>, naming the phase, the dump and the ways out.
refuses_at() {
    local base="$CASE" dump
    dump="$(acr_field dump)"
    CASE="$base: next run"
    cat "$CASE_DIR/log" >> "$CASE_DIR/log.earlier"
    : > "$CASE_DIR/log"
    snapshot before
    run_across --yes
    eq "$RC" 1 "exit status"
    has "phase: $1"
    has "$dump"
    has "--resume-after-restore"
    has "restore that backup by hand"
    unchanged
    CASE="$base"
}
# resumes: --resume-after-restore completes the rollback.
resumes() {
    local base="$CASE" dump="$1" ino="$2"
    CASE="$base: resumed"
    run_across --yes --resume-after-restore
    eq "$RC" 0 "exit status"
    rolled_back "$dump" "$ino"
    CASE="$base"
}
# kept_running: the last stop of dtk came before its last start.
kept_running() {
    local st sp
    st="$(grep -n -F "systemctl start dtk" "$CASE_DIR/log" | tail -n 1 | cut -d: -f1)"
    sp="$(grep -n -F "systemctl stop dtk" "$CASE_DIR/log" | tail -n 1 | cut -d: -f1)"
    if [ -n "$st" ] && { [ -z "$sp" ] || [ "$sp" -lt "$st" ]; }; then ok "dtk was not stopped after its start"; else fail "dtk stopped (line ${sp:-none}) after its start (line ${st:-none})"; fi
}
pre_ino() { python3 -c 'import os, sys; print(os.lstat(sys.argv[1]).st_ino)' "$PROJECT_ROOT.pre-merge"; }

echo "── rollback-across-merge.sh ──"

# ── The full path: the bridge crosses, the crossed install, this rollback,
#    and the bridge crosses again ────────────────────────────────────────────
new_case "full: crossing, install, rollback, crossing again"
cp -R "$TEMPLATE_A" "$PROJECT_ROOT"
printf '%s\n' CAPTUA_UNIT=bench DATABASE_PASSWORD=pw-1 \
    "DATABASE_HOST=localhost  # Production native backend; Docker overrides to 'db'" > "$PROJECT_ROOT/.env"
mkdir -p "$PROJECT_ROOT/backend/.pixi"; echo env > "$PROJECT_ROOT/backend/.pixi/marker"
touch "$CASE_DIR/sys/active" "$CASE_DIR/docker/db_running"
echo "$OLD_IMG" > "$CASE_DIR/docker/frontend_container"
echo "A" > "$CASE_DIR/sys/started"
A_INO="$(python3 -c 'import os, sys; print(os.lstat(sys.argv[1]).st_ino)' "$PROJECT_ROOT")"
run_update --yes
eq "$RC" 3 "the bridge crosses (exit 3)"
eq "$(rec_step)" crossed "the crossing record is at crossed"
DTK_UPDATE_FAIL_AT=migrate run_update --yes
eq "$(rec_step)" migrating "the crossed install stops at migrating"
head_is "$SHA_C" C
eq "$(cat "$DTK_TEST_STATE/backups/pre-update-SHA")" crossed-merge "pre-update-SHA is crossed-merge"
FULL_DUMP="$(crossed_dump)"
: > "$CASE_DIR/log"
run_across --yes
eq "$RC" 0 "the rollback completes"
rolled_back "$FULL_DUMP" "$A_INO"
eq "$(grep -c 'migrated row' "$CASE_DIR/db_content")" 0 "the migration is gone with the restore"
eq "$(cat "$PROJECT_ROOT/backend/.pixi/marker" 2>/dev/null)" env "the old checkout's pixi environment is in place"
CASE="full: crossing again from the old checkout"
: > "$CASE_DIR/log"
run_update --yes
eq "$RC" 3 "the bridge crosses again (exit 3)"
eq "$(rec_step)" crossed "the crossing record is at crossed"
head_is "$SHA_C" C
eq "$(head_of "$PROJECT_ROOT.pre-merge")" "$SHA_A" "A is at .pre-merge again"
# The second crossed install fails during its migration; a rollback now
# would create .post-merge, which the first rollback kept: refused before
# anything changes, the database included.
CASE="full: the second crossed install fails, then a rollback"
DTK_UPDATE_FAIL_AT=migrate run_update --yes
eq "$(rec_step)" migrating "the crossing record is at migrating"
refused "$(ROOTP).post-merge"
unlogged "psql DROP"

# ── Rule 1: a crossing record ───────────────────────────────────────────────
setup_crossed "rule 1 at crossed"
INO="$(pre_ino)"
run_across --yes
eq "$RC" 0 "exit status"
rolled_back none "$INO"
unlogged "psql DROP"
eq "$(cat "$DTK_TEST_STATE/backups/pre-update-SHA")" "$SHA_A" "pre-update-SHA, not the sentinel, is left as it was"

setup_failed_install "rule 1 at installing" build
eq "$(rec_step)" installing "the crossing record is at installing"
INO="$(pre_ino)"
run_across --yes
eq "$RC" 0 "exit status"
rolled_back none "$INO"

setup_failed_install "rule 1 at migrating" migrate
eq "$(rec_step)" migrating "the crossing record is at migrating"
DUMP="$(sed -n 's/^dump //p' "$DTK_TEST_STATE/$REC_REL")"
INO="$(pre_ino)"
run_across --yes
eq "$RC" 0 "exit status"
rolled_back "$DUMP" "$INO"

setup_failed_install "rule 1 at starting" started
eq "$(rec_step)" starting "the crossing record is at starting"
DUMP="$(sed -n 's/^dump //p' "$DTK_TEST_STATE/$REC_REL")"
INO="$(pre_ino)"
run_across --yes
eq "$RC" 0 "exit status"
rolled_back "$DUMP" "$INO"

# A secret set after the crossing, in the merged checkout's .env (by
# generate-secrets, with the database role's password): the old version
# connects with it after the rollback.
setup_migrating "a secret changed after the crossing"
sed -i.bak 's/^DATABASE_PASSWORD=.*/DATABASE_PASSWORD=pw-2/' "$PROJECT_ROOT/.env"; rm -f "$PROJECT_ROOT/.env.bak"
echo pw-2 > "$CASE_DIR/db_password"
OLD_ENV="$(cat "$PROJECT_ROOT.pre-merge/.env")"
DUMP="$(crossed_dump)"
INO="$(pre_ino)"
run_across --yes
eq "$RC" 0 "exit status"
rolled_back "$DUMP" "$INO"
eq "$(sed -n 's/^DATABASE_PASSWORD=//p' "$PROJECT_ROOT/.env")" pw-2 "the old checkout has the merged .env's secret"
KEPT="$(ls "$DTK_TEST_STATE/backups"/env-before-rollback-* 2>/dev/null | head -n 1)"
eq "$(cat "$KEPT" 2>/dev/null)" "$OLD_ENV" "the old .env is kept in backups/"
eq "$(python3 -c 'import os, stat, sys; print(oct(stat.S_IMODE(os.lstat(sys.argv[1]).st_mode)))' "$KEPT" 2>/dev/null)" 0o600 "and is 0600"

# ── A completed crossing, and the other refusals ───────────────────────────
setup_installed "a completed crossing"
refused "no rollback across the merge after a completed crossing"
setup_installed "a completed crossing, then an ordinary update"
run_update --yes
eq "$RC" 0 "(the update to D)"
refused "no rollback across the merge after a completed crossing"

setup_migrating "no .pre-merge"
mv "$PROJECT_ROOT.pre-merge" "$CASE_DIR/elsewhere"
refused "$(ROOTP).pre-merge"

setup_migrating ".pre-merge is a symlink"
mv "$PROJECT_ROOT.pre-merge" "$CASE_DIR/elsewhere"
ln -s "$CASE_DIR/elsewhere" "$PROJECT_ROOT.pre-merge"
refused "is not the previous checkout the crossing kept"

setup_migrating "the dump is missing"
DUMP="$(crossed_dump)"; rm -f "$DUMP"
refused "$DUMP"

setup_migrating "the dump does not verify"
DUMP="$(crossed_dump)"; echo "not gzip" > "$DUMP"
refused "$DUMP"

setup_migrating "an unresolved-deployment record"
echo "kind: started-failed" > "$DTK_TEST_STATE/backups/unresolved-deployment"
refused "unresolved-deployment"

setup_migrating "the old frontend image is not on the unit"
rm -f "$CASE_DIR/docker/known_$OLD_IMG"
refused "$OLD_IMG" "network"

setup_crossed "the old frontend image cannot be named"
rm -f "$DTK_TEST_STATE/backups/last-deployed-frontend"
refused "frontend image"

setup_crossed "rule 1: the root is not the crossing's new checkout"
REC_NEWID="test-uuid:1:1" write_record crossed
refused "identity"

setup_crossed "rule 1: the start flag is missing"
rm -f "$DTK_TEST_STATE/$FLAG_REL"
refused "start flag"

setup_crossed "rule 1: the crossing at a bridge step"
write_record exchanging
refused "exchanging"

setup_installed "a crossing record at checkpointed"
write_record checkpointed
refused "checkpointed" "no rollback across the merge after a completed crossing"

setup_crossed "--resume-after-restore with no rollback record"
: > "$CASE_DIR/log"; snapshot before
run_across --yes --resume-after-restore
eq "$RC" 1 "exit status"
has "nothing to resume"
unchanged

# The stem guard (rollback-update.sh's, copied): an image the dump records
# that is not on disk now refuses, unless --accept-lost-stems.
setup_migrating "stem guard: an image the dump records is missing"
DUMP="$(crossed_dump)"
python3 - "$DUMP" "$DTK_TEST_STATE" <<'EOF'
import gzip, sys
p, st = sys.argv[1], sys.argv[2]
t = gzip.open(p, "rt").read()
t = t.replace("COPY public.collections (id, name, description, filename_stem, created_at) FROM stdin;\n",
              "COPY public.collections (id, name, description, filename_stem, created_at) FROM stdin;\n1\tVol\t\\N\tv1\t2026\n")
t = t.replace("COPY public.record_images (id, record_id, filename, file_path, format, is_current, master_freed_at, master_freed_bytes) FROM stdin;\n",
              "COPY public.record_images (id, record_id, filename, file_path, format, is_current, master_freed_at, master_freed_bytes) FROM stdin;\n1\t1\ta.tif\t%s/gone/a.tif\ttif\tt\t\\N\t\\N\n" % st)
t = t.replace("COPY public.records (id, title, collection_id, capture_mode) FROM stdin;\n",
              "COPY public.records (id, title, collection_id, capture_mode) FROM stdin;\n1\tR\t1\tsingle\n")
gzip.open(p, "wt").write(t)
EOF
refused "--accept-lost-stems" "gone/a.tif"
CASE="stem guard: accepted"
INO="$(pre_ino)"
: > "$CASE_DIR/log"
run_across --yes --accept-lost-stems
eq "$RC" 0 "exit status"
rolled_back "$DUMP" "$INO"

# update.sh and rollback-update.sh refuse while the rollback record exists.
setup_migrating "update.sh and rollback-update.sh while a rollback is unresolved"
CAPTUA_ACROSS_FAIL_AT=restoring run_across --yes
eq "$(acr_step)" restoring "the rollback record is at restoring"
: > "$CASE_DIR/log"; snapshot before
run_update --yes
eq "$RC" 1 "update.sh: exit status"
has "rollback-across-merge"
has "--resume-after-restore"
unchanged
: > "$CASE_DIR/log"; snapshot before
run_rollback
eq "$RC" 1 "rollback-update.sh: exit status"
has "rollback-across-merge"
unchanged

# ── Each phase: a failure and a signal ──────────────────────────────────────
# stopping: retried by the next run, from the start.
for how in fail term; do
    setup_migrating "stopping: $how"
    DUMP="$(crossed_dump)"; INO="$(pre_ino)"
    if [ "$how" = fail ]; then CAPTUA_ACROSS_FAIL_AT=stopping run_across --yes; else CAPTUA_ACROSS_KILL_AT=term:stopping run_across --yes; fi
    [ "$RC" -ne 0 ] && ok "the run failed" || fail "the run succeeded"
    stopped_at stopping
    head_is "$SHA_C" C
    db_not_restored any
    unlogged "psql DROP"
    has "run this again"
    CASE="stopping: $how: next run"
    : > "$CASE_DIR/log"
    run_across --yes
    eq "$RC" 0 "exit status"
    rolled_back "$DUMP" "$INO"
done

# restoring: the next run refuses; --resume-after-restore re-checks the
# database (not the dump's: refused; restored by hand: resumed).
for how in fail term; do
    setup_migrating "restoring: $how"
    DUMP="$(crossed_dump)"; INO="$(pre_ino)"
    echo "row saved by C" >> "$CASE_DIR/db_content"
    if [ "$how" = fail ]; then CAPTUA_ACROSS_FAIL_AT=restoring run_across --yes; else CAPTUA_ACROSS_KILL_AT=term:restoring run_across --yes; fi
    [ "$RC" -ne 0 ] && ok "the run failed" || fail "the run succeeded"
    stopped_at restoring
    eq "$(acr_field dump)" "$DUMP" "the record names the dump"
    has "$DUMP"
    has "--resume-after-restore"
    head_is "$SHA_C" C
    refuses_at restoring
    CASE="restoring: $how: resumed before the restore"
    : > "$CASE_DIR/log"; snapshot before
    run_across --yes --resume-after-restore
    eq "$RC" 1 "exit status"
    has "not the dump's"
    eq "$(acr_step)" restoring "the record is still at restoring"
    unlogged "psql DROP"
    unlogged "systemctl start"
    norm_dump "$DUMP" > "$CASE_DIR/db_content"   # restored by hand
    CASE="restoring: $how, restored by hand"
    resumes "$DUMP" "$INO"
done

setup_migrating "restoring: the load fails"
DUMP="$(crossed_dump)"; INO="$(pre_ino)"
FAKE_RESTORE_FAIL=1 run_across --yes
eq "$RC" 1 "exit status"
stopped_at restoring
refuses_at restoring
norm_dump "$DUMP" > "$CASE_DIR/db_content"
resumes "$DUMP" "$INO"

# exchanging: before the exchange, and after it, before the rename.
for how in fail term exchanged; do
    setup_migrating "exchanging: $how"
    DUMP="$(crossed_dump)"; INO="$(pre_ino)"
    case "$how" in
        fail) CAPTUA_ACROSS_FAIL_AT=exchanging run_across --yes ;;
        term) CAPTUA_ACROSS_KILL_AT=term:exchanging run_across --yes ;;
        exchanged) CAPTUA_ACROSS_FAIL_AT=exchanged run_across --yes ;;
    esac
    [ "$RC" -ne 0 ] && ok "the run failed" || fail "the run succeeded"
    stopped_at exchanging
    db_is_dump "$DUMP"
    if [ "$how" = exchanged ]; then
        head_is "$SHA_A" A
        eq "$(head_of "$PROJECT_ROOT.pre-merge")" "$SHA_C" "the merged checkout is at .pre-merge, not yet renamed"
    else
        head_is "$SHA_C" C
    fi
    refuses_at exchanging
    resumes "$DUMP" "$INO"
done

for ph in reinstalling starting; do
    for how in fail term; do
        setup_migrating "$ph: $how"
        DUMP="$(crossed_dump)"; INO="$(pre_ino)"
        if [ "$how" = fail ]; then CAPTUA_ACROSS_FAIL_AT=$ph run_across --yes; else CAPTUA_ACROSS_KILL_AT=term:$ph run_across --yes; fi
        [ "$RC" -ne 0 ] && ok "the run failed" || fail "the run succeeded"
        stopped_at "$ph"
        head_is "$SHA_A" A
        db_is_dump "$DUMP"
        has "$(ROOTP).post-merge/scripts/rollback-across-merge.sh"
        refuses_at "$ph"
        resumes "$DUMP" "$INO"
    done
done

setup_migrating "reinstalling: the helper cannot be installed"
DUMP="$(crossed_dump)"; INO="$(pre_ino)"
FAKE_FAIL_SCRIPT=install-system-helper run_across --yes
eq "$RC" 1 "exit status"
stopped_at reinstalling
refuses_at reinstalling
resumes "$DUMP" "$INO"

# starting: the old version does not answer /health. Stopped again, the
# flag set again; resumed once it would.
setup_migrating "starting: no /health"
DUMP="$(crossed_dump)"; INO="$(pre_ino)"
FAKE_HEALTHY_VERSIONS="C D" run_across --yes
eq "$RC" 1 "exit status"
stopped_at starting
logged "systemctl start dtk"
eq "$(cat "$DTK_TEST_STATE/backups/last-deployed-frontend" | tr '\n' ' ')" "sha: $SHA_A image: $OLD_IMG " "last-deployed-frontend is not rewritten"
refuses_at starting
resumes "$DUMP" "$INO"

# starting: the old version saved data before failing; resuming is strict.
setup_migrating "starting: the old version saved a row"
DUMP="$(crossed_dump)"
FAKE_WRITES_ON_START=A FAKE_HEALTHY_VERSIONS="C D" run_across --yes
eq "$RC" 1 "exit status"
stopped_at starting
CASE="starting: the old version saved a row: resumed"
: > "$CASE_DIR/log"
run_across --yes --resume-after-restore
eq "$RC" 1 "exit status"
has "not the dump's"
eq "$(acr_step)" starting "the record is still at starting"
unlogged "systemctl start"

# done: the service is left running; the next run finishes.
for how in fail term; do
    setup_migrating "done: $how"
    DUMP="$(crossed_dump)"; INO="$(pre_ino)"
    if [ "$how" = fail ]; then CAPTUA_ACROSS_FAIL_AT=done run_across --yes; else CAPTUA_ACROSS_KILL_AT=term:done run_across --yes; fi
    [ "$RC" -ne 0 ] && ok "the run failed" || fail "the run succeeded"
    eq "$(acr_step)" done "the record is at done"
    active
    absent "$FLAG_REL" "the start flag"
    kept_running
    CASE="done: $how: next run"
    run_across --yes
    eq "$RC" 0 "exit status"
    rolled_back "$DUMP" "$INO"
    kept_running
done

# ── Round 2 ─────────────────────────────────────────────────────────────────
# The old checkout must be clean and on its pins, before stopping.
for how in off-pin modified staged assume-unchanged; do
    setup_migrating "old checkout: $how"
    P="$PROJECT_ROOT.pre-merge"
    case "$how" in
        off-pin)  g -C "$P/backend" checkout -q "$BACKEND_B2"; what="pin" ;;
        modified) echo "# changed" >> "$P/scripts/install-system-helper.sh"; what="modified" ;;
        staged)   echo Z > "$P/VERSION"; g -C "$P" add VERSION; echo A > "$P/VERSION"; what="modified" ;;
        assume-unchanged) g -C "$P" update-index --assume-unchanged VERSION; what="assume-unchanged" ;;
    esac
    refused "$what"
done
setup_crossed "old checkout off its pin, rule 1"
g -C "$PROJECT_ROOT.pre-merge/backend" checkout -q "$BACKEND_B2"
refused "pin"

# ... and again at every resume, before going on.
resume_refused() {  # resume_refused <expected text>
    local step
    step="$(acr_step)"
    : > "$CASE_DIR/log"
    snapshot before
    run_across --yes --resume-after-restore
    eq "$RC" 1 "exit status"
    has "$1"
    has "Nothing has been changed"
    eq "$(acr_step)" "$step" "the record is still at $step"
    unchanged
}
setup_migrating "resume: the old checkout off its pin before the exchange"
CAPTUA_ACROSS_FAIL_AT=restoring run_across --yes
g -C "$PROJECT_ROOT.pre-merge/backend" checkout -q "$BACKEND_B2"
resume_refused "pin"
setup_migrating "resume: the old checkout modified after the exchange"
CAPTUA_ACROSS_FAIL_AT=reinstalling run_across --yes
echo "# changed" >> "$PROJECT_ROOT/scripts/install-system-helper.sh"
resume_refused "modified"

# A wrong database at a resume after the restore: refused at exchanging and
# at reinstalling, as at restoring and starting.
for ph in exchanging reinstalling; do
    setup_migrating "resume at $ph: the database changed"
    CAPTUA_ACROSS_FAIL_AT=$ph run_across --yes
    echo "row saved later" >> "$CASE_DIR/db_content"
    resume_refused "not the dump's"
done

# One source for the database connection: the merged checkout's .env, as
# the first run reads it, recorded; a resume after the exchange (the old
# .env at the root) checks the same database.
export FAKE_OTHER_DB=other
setup_migrating "resume after the exchange: the recorded database"
DUMP="$(crossed_dump)"; INO="$(pre_ino)"
echo "DATABASE_NAME=other" >> "$PROJECT_ROOT/.env"
cp "$CASE_DIR/db_content" "$CASE_DIR/db_content.other"
CAPTUA_ACROSS_FAIL_AT=reinstalling run_across --yes
eq "$(acr_field dbname)" other "the record names the database other"
if cmp -s <(norm_dump "$DUMP") "$CASE_DIR/db_content.other"; then ok "the dump went into other"; else fail "the dump did not go into other"; fi
: > "$CASE_DIR/log"
run_across --yes --resume-after-restore
eq "$RC" 0 "exit status"
if cmp -s <(norm_dump "$DUMP") "$CASE_DIR/db_content.other"; then ok "other is the dump's"; else fail "other is not the dump's"; fi
eq "$(sed -n 's/^DATABASE_NAME=//p' "$PROJECT_ROOT/.env")" other "the old checkout's .env names other"
absent "$ACR_REL" "the rollback record"
active

setup_migrating "resume: the merged .env names another database since"
echo "DATABASE_NAME=other" >> "$PROJECT_ROOT/.env"
cp "$CASE_DIR/db_content" "$CASE_DIR/db_content.other"
CAPTUA_ACROSS_FAIL_AT=reinstalling run_across --yes
sed -i.bak 's/^DATABASE_NAME=.*/DATABASE_NAME=third/' "$PROJECT_ROOT.post-merge/.env"; rm -f "$PROJECT_ROOT.post-merge/.env.bak"
: > "$CASE_DIR/log"
run_across --yes --resume-after-restore
eq "$RC" 1 "exit status"
has "third"
stopped_at reinstalling
unlogged "systemctl start"
unset FAKE_OTHER_DB

# Every path the run creates is absent before it stops anything.
setup_migrating "the .env backup's name is taken"
mkdir -p "$DTK_TEST_STATE/backups"; echo old > "$DTK_TEST_STATE/backups/env-before-rollback-20990101-000000"
FAKE_STAMP=20990101-000000 refused "env-before-rollback-20990101-000000"
setup_crossed "rule 1: .post-merge exists"
mkdir "$PROJECT_ROOT.post-merge"
refused "$(ROOTP).post-merge"

# ── Round 3 ─────────────────────────────────────────────────────────────────
# Only the standard database setup: the merged .env leaves DATABASE_HOST
# unset or local and DATABASE_PORT unset or the port Compose publishes for
# the db container.
setup_migrating "database endpoint: another host"
echo "DATABASE_HOST=10.0.0.5" >> "$PROJECT_ROOT/.env"
refused "DATABASE_HOST" "10.0.0.5"
setup_migrating "database endpoint: another port"
echo "DATABASE_PORT=5433" >> "$PROJECT_ROOT/.env"
refused "DATABASE_PORT" "5433"
setup_migrating "database endpoint: localhost and the published port"
printf 'DATABASE_HOST=localhost\nDATABASE_PORT=5432\n' >> "$PROJECT_ROOT/.env"
DUMP="$(crossed_dump)"; INO="$(pre_ino)"
run_across --yes
eq "$RC" 0 "exit status"
rolled_back "$DUMP" "$INO"
setup_migrating "database endpoint: 127.0.0.1 and another published port"
printf 'DATABASE_HOST=127.0.0.1\nDATABASE_PORT=5544\n' >> "$PROJECT_ROOT/.env"
DUMP="$(crossed_dump)"; INO="$(pre_ino)"
FAKE_COMPOSE_DB_PORT=5544 run_across --yes
eq "$RC" 0 "exit status"
rolled_back "$DUMP" "$INO"
setup_migrating "database endpoint: the published port cannot be read"
FAKE_COMPOSE_DB_PORT=none refused "published"

# The root .env's database values against the record, at every entry to
# restoring and starting.
setup_migrating "entry to restoring: the .env names another database"
CAPTUA_ACROSS_FAIL_AT=stopping run_across --yes
eq "$(acr_step)" stopping "the record is at stopping"
echo "DATABASE_NAME=zzz" >> "$PROJECT_ROOT/.env"
: > "$CASE_DIR/log"
run_across --yes
eq "$RC" 1 "exit status"
has "zzz"
unlogged "psql DROP"
eq "$(acr_step)" stopping "the record is still at stopping"
setup_migrating "entry to starting, resumed: the .env names another database"
CAPTUA_ACROSS_FAIL_AT=starting run_across --yes
eq "$(acr_step)" starting "the record is at starting"
echo "DATABASE_NAME=zzz" >> "$PROJECT_ROOT/.env"
: > "$CASE_DIR/log"
run_across --yes --resume-after-restore
eq "$RC" 1 "exit status"
has "zzz"
unlogged "systemctl start"
eq "$(acr_step)" starting "the record is still at starting"
inactive

# A record at done is finished business. (a): the next run of this script,
# from .post-merge, with the old checkout at the root, healthy, deployed.
setup_migrating "done, cleared: the next run"
DUMP="$(crossed_dump)"; INO="$(pre_ino)"
CAPTUA_ACROSS_FAIL_AT=cleared run_across --yes
eq "$(acr_step)" done "the record is at done"
absent "$REC_REL" "the crossing record"
absent "backups/pre-update-SHA" "the sentinel"
active
run_across --yes
eq "$RC" 0 "exit status"
rolled_back "$DUMP" "$INO"
kept_running
setup_migrating "done, cleared: the root at another commit"
CAPTUA_ACROSS_FAIL_AT=cleared run_across --yes
g -C "$PROJECT_ROOT" checkout -q -f "$SHA_E"
: > "$CASE_DIR/log"
run_across --yes
eq "$RC" 1 "exit status"
has "done"
exists "$ACR_REL" "the rollback record"
# (b): the bridge crosses again from the restored checkout; the merged
# update.sh then removes the stale record and installs.
setup_migrating "done, cleared: the bridge crosses again"
CAPTUA_ACROSS_FAIL_AT=cleared run_across --yes
eq "$(acr_step)" done "the record is at done"
: > "$CASE_DIR/log"
run_update --yes
eq "$RC" 3 "the bridge crosses (exit 3)"
eq "$(rec_step)" crossed "the crossing record is at crossed"
exists "$ACR_REL" "the stale rollback record"
run_update --yes
eq "$RC" 0 "the merged update.sh installs"
absent "$ACR_REL" "the rollback record"
absent "$REC_REL" "the crossing record"
head_is "$SHA_C" C
eq "$(cat "$DTK_TEST_STATE/backups/last-deployed-SHA")" "$SHA_C" "last-deployed-SHA is C"
active
setup_migrating "done, cleared: a crossing whose rootid differs"
CAPTUA_ACROSS_FAIL_AT=cleared run_across --yes
run_update --yes
eq "$RC" 3 "the bridge crosses (exit 3)"
REC_ROOTID="test-uuid:1:1" write_record crossed
: > "$CASE_DIR/log"
run_update --yes
eq "$RC" 1 "exit status"
has "rollback across the merge"
has "done"
exists "$ACR_REL" "the rollback record"
unlogged "pixi run db-upgrade"

# ── Round 4 ─────────────────────────────────────────────────────────────────
# DATABASE_HOST must be set, to localhost or 127.0.0.1: unset, the backend
# uses db, which is not the published endpoint.
setup_migrating "database endpoint: DATABASE_HOST unset"
sed -i.bak '/^DATABASE_HOST=/d' "$PROJECT_ROOT/.env"; rm -f "$PROJECT_ROOT/.env.bak"
refused "DATABASE_HOST"

# The four values read as python-dotenv (the backend's reader) reads them.
# env_case <name> <expected name user host port> <lines...>: the merged
# .env's database lines replaced by <lines>; the record, written at
# stopping, names the expected values; the next run completes.
env_case() {
    local name="$1" want="$2"; shift 2
    setup_migrating "dotenv: $name"
    DUMP="$(crossed_dump)"; INO="$(pre_ino)"
    { printf '%s\n' CAPTUA_UNIT=bench DATABASE_PASSWORD=pw-1; printf '%s\n' "$@"; } > "$PROJECT_ROOT/.env"
    CAPTUA_ACROSS_FAIL_AT=stopping run_across --yes
    eq "$(acr_field dbname) $(acr_field dbuser) $(acr_field dbhost) $(acr_field dbport)" "$want" "the record names $want"
    : > "$CASE_DIR/log"
    run_across --yes
    eq "$RC" 0 "exit status"
    rolled_back "$DUMP" "$INO"
}
env_case "quoted values" "dtk#1 user localhost 5432" \
    'DATABASE_HOST="localhost"' "DATABASE_PORT='5432'" 'DATABASE_NAME="dtk#1"' "DATABASE_USER='user'"
env_case "inline comments" "digitization_toolkit user 127.0.0.1 5432" \
    'DATABASE_HOST=127.0.0.1 # the unit' 'DATABASE_PORT=5432   # published' \
    'DATABASE_NAME=digitization_toolkit # db' 'DATABASE_USER=user # role'
# (A "$" is refused: literal values only, round 6.)
env_case "spaces around =, export" 'dtk_1 user localhost 5432' \
    'DATABASE_HOST = localhost' 'DATABASE_PORT = 5432' 'DATABASE_NAME=dtk_1' 'export DATABASE_USER=user'

# ── Round 5 ─────────────────────────────────────────────────────────────────
# The database settings are what the old checkout's backend resolves: a bare
# key after a value unsets it, and the default database is the one restored.
env_case "a bare key after a value" "digitization_toolkit user localhost 5432" \
    "DATABASE_HOST=localhost  # Production native backend; Docker overrides to 'db'" \
    'DATABASE_NAME=other' 'DATABASE_NAME'
# The old checkout's environment cannot run its settings: refused before
# stopping.
setup_migrating "the old checkout's environment cannot run its settings"
rm -f "$PROJECT_ROOT.pre-merge/backend/.pixi/envs/default/bin/python"
refused "settings"

# The published port is the old checkout's: the merged checkout publishing
# another (and its .env naming it) is refused before stopping.
setup_migrating "the merged checkout publishes another port"
echo "# db-port: 5544" >> "$PROJECT_ROOT/docker-compose.yml"
echo "DATABASE_PORT=5544" >> "$PROJECT_ROOT/.env"
refused "5544" "5432"
# ... and is read again before starting.
setup_migrating "the published port changes before starting"
CAPTUA_ACROSS_FAIL_AT=reinstalling run_across --yes
: > "$CASE_DIR/log"
FAKE_COMPOSE_DB_PORT=5544 run_across --yes --resume-after-restore
eq "$RC" 1 "exit status"
has "5544"
unlogged "systemctl start"
eq "$(acr_step)" reinstalling "the record is still at reinstalling"

# Done's leftovers, settled by any of the three scripts in done's order.
# done_left <case> <fail point>: a rollback stopped at <fail point> in its
# done phase, the old version running.
done_left() {
    setup_migrating "$1"
    DUMP="$(crossed_dump)"; INO="$(pre_ino)"
    CAPTUA_ACROSS_FAIL_AT="$2" run_across --yes
    eq "$(acr_step)" done "the record is at done"
    active
}
settled() {
    absent "$REC_REL" "the crossing record"
    absent "backups/pre-update-SHA" "the sentinel"
    absent "$ACR_REL" "the rollback record"
}
POST_SCRIPTS() { echo "$PROJECT_ROOT.post-merge/scripts"; }
for fp in done uncrossed; do
    done_left "settled at $fp: rollback-across-merge.sh" "$fp"
    run_across --yes
    eq "$RC" 0 "exit status"
    settled
    rolled_back "$DUMP" "$INO"
    # rollback-update.sh, merged, for the root: it settles, then stops at
    # its own confirmation (no terminal, no --yes).
    done_left "settled at $fp: rollback-update.sh" "$fp"
    envrun "$(POST_SCRIPTS)/rollback-update.sh" --project-root="$PROJECT_ROOT"
    has "had finished"
    settled
    # update.sh, merged: it settles, then refuses --resolve-forward with
    # nothing to resolve.
    done_left "settled at $fp: update.sh" "$fp"
    envrun "$(POST_SCRIPTS)/update.sh" --resolve-forward
    has "had finished"
    settled
done

# ── Round 6 ─────────────────────────────────────────────────────────────────
# Literal values only: a "$" in a raw database line of any file the backend
# reads refuses (the service's environment, which interpolation reads, is
# not the probe's).
setup_migrating "literal values: \${USER} in the .env"
echo 'DATABASE_NAME=dtk_${USER}' >> "$PROJECT_ROOT/.env"
refused "DATABASE_NAME" "$(ROOTP)/.env" "literal"
setup_migrating "literal values: export, lower case, spaces around ="
echo 'export database_host = local$h' >> "$PROJECT_ROOT/.env"
refused "database_host" "literal"
setup_migrating "literal values: a \$ in offsite.env"
echo 'DATABASE_PORT=$PORT' > "$OFFSITE_ENV"
refused "DATABASE_PORT" "$OFFSITE_ENV" "literal"
rm -f "$OFFSITE_ENV"
setup_migrating "literal values: on entry to restoring"
CAPTUA_ACROSS_FAIL_AT=stopping run_across --yes
echo 'DATABASE_USER=u${X}' >> "$PROJECT_ROOT/.env"
: > "$CASE_DIR/log"
run_across --yes
eq "$RC" 1 "exit status"
has "DATABASE_USER"
has "literal"
unlogged "psql DROP"
eq "$(acr_step)" stopping "the record is still at stopping"

# ── Round 7 ─────────────────────────────────────────────────────────────────
# Every setting the probe returns must be literal, under every name the
# settings reader takes for it: PROJECTS_ROOT and DATA_DIR (read as
# CAPTUA_DATA_DIR and DTK_DATA_DIR) as well as the four database ones.
setup_migrating "literal values: \${USER} in PROJECTS_ROOT"
echo 'PROJECTS_ROOT=/var/lib/dtk/projects/${USER}' >> "$PROJECT_ROOT/.env"
refused "PROJECTS_ROOT" "literal"
setup_migrating "literal values: \${USER} in DTK_DATA_DIR"
echo 'DTK_DATA_DIR=/var/lib/${USER}' >> "$PROJECT_ROOT/.env"
refused "DTK_DATA_DIR" "literal"
setup_migrating "literal values: export captua_data_dir, lower case"
echo 'export captua_data_dir = /srv/$X' >> "$PROJECT_ROOT/.env"
refused "captua_data_dir" "literal"

# ── Round 8 ─────────────────────────────────────────────────────────────────
# The literal check reads complete dotenv bindings, so a multiline quoted
# value is one value: a "$" on its second line, or the newline itself,
# refuses.
setup_migrating "literal values: a multiline PROJECTS_ROOT with \${USER}"
printf '%s\n' "PROJECTS_ROOT='/srv/captures/" "\${USER}'" >> "$PROJECT_ROOT/.env"
refused "PROJECTS_ROOT" "literal"
setup_migrating "literal values: a multiline DATABASE_NAME"
printf '%s\n' "DATABASE_NAME='dtk" "other'" >> "$PROJECT_ROOT/.env"
refused "DATABASE_NAME" "literal"

# ── No probe of the old checkout writes ────────────────────────────────────
# The old checkout's own python runs its settings module and its env-file
# reader; neither may leave bytecode (a __pycache__ folder or a .pyc file) in
# the old checkout, which is kept as it was.
# pyc_list <dir>: every __pycache__ folder and .pyc file under <dir>.
pyc_list() { (cd "$1" 2>/dev/null && find . \( -name __pycache__ -o -name '*.pyc' \) -print | sort); }
no_new_pyc() {  # no_new_pyc <dir>: <dir> has no bytecode the listing before lacked
    pyc_list "$1" > "$CASE_DIR/pyc-after"
    if cmp -s "$CASE_DIR/pyc-before" "$CASE_DIR/pyc-after"; then ok "no bytecode written in the old checkout"
    else fail "bytecode written in the old checkout: $(comm -13 "$CASE_DIR/pyc-before" "$CASE_DIR/pyc-after" | tr '\n' ' ')"; fi
}
setup_migrating "no bytecode: a completed rollback"
DUMP="$(crossed_dump)"; INO="$(pre_ino)"
pyc_list "$PROJECT_ROOT.pre-merge" > "$CASE_DIR/pyc-before"
: > "$CASE_DIR/log"
run_across --yes
eq "$RC" 0 "exit status"
rolled_back "$DUMP" "$INO"
no_new_pyc "$PROJECT_ROOT"

setup_migrating "no bytecode: refused by the literal-values probe"
echo 'PROJECTS_ROOT=/var/lib/dtk/projects/${USER}' >> "$PROJECT_ROOT/.env"
pyc_list "$PROJECT_ROOT.pre-merge" > "$CASE_DIR/pyc-before"
refused "PROJECTS_ROOT" "literal"
no_new_pyc "$PROJECT_ROOT.pre-merge"

setup_migrating "no bytecode: refused after the settings probe"
echo "# db-port: 5544" >> "$PROJECT_ROOT/docker-compose.yml"
echo "DATABASE_PORT=5544" >> "$PROJECT_ROOT/.env"
pyc_list "$PROJECT_ROOT.pre-merge" > "$CASE_DIR/pyc-before"
refused "5544" "5432"
no_new_pyc "$PROJECT_ROOT.pre-merge"

echo ""
echo "rollback-across-merge: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
