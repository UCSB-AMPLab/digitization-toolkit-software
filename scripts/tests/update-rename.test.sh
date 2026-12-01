#!/bin/bash
# Tests for the rename phase of scripts/update.sh: a unit that still carries
# the dtk names moves to the captua names once, on its first update to this
# release, each row recorded so that a power cut or a failure resumes it,
# and the update then installs and starts the new version under the new
# names.
#
#   bash scripts/tests/update-rename.test.sh
#
# The fixture is one repository with a deployed commit A, whose scripts are
# 0.3.2's as released (the update.sh that hands over after its pull), and a
# newer commit B, whose scripts are this checkout's. Every system path the
# scripts name (/var/lib, /var/log, /etc, /run, /usr/local, /boot/firmware,
# the kiosk user's .bash_profile) is pointed into a fake root per case,
# CAPTUA_TEST_ROOT, laid out as a 0.3.2 unit: /var/lib/dtk with its
# backups, database and projects, /var/log/dtk, /etc/dtk, the dtk units
# and drop-ins, the installed files, the kiosk's login block, the boot
# toggle, the DTK_ settings, the dtkadmin role and the dtk compose project.
# The checkout's origin is the old GitHub URL, which git's insteadOf points
# at the fixture's remote, as it does the new one.
#
# The fakes, first on PATH:
#   systemctl  keeps each unit's enabled and active state in files; start
#              captua honours the drop-in's start flag, needs the unit file,
#              and brings up the captua project from the captua-frontend tag.
#   docker     keeps each compose project's containers, the image tags and
#              the database's roles (the first line is OID 10's) in files.
#              A project brought up whose bind-mounted data directory does not
#              exist logs "empty cluster" (Docker would create it empty).
#              psql runs as -U <role> only when that role exists; ALTER ROLE
#              ... RENAME refuses to rename the session's own role.
#   pixi       records each call and whether the two update locks are held.
#   curl       answers /health when captua is active.
#   sudo, flock, chown, sleep, ss, pkill, pgrep, journalctl  as in
#              update-restore.test.sh.
#
# Version: 0.4.0

set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(dirname "$HERE")"
REPO="$(dirname "$SCRIPTS")"
WORK="$(mktemp -d "${TMPDIR:-/tmp}"/update-rename-test.XXXXXX)"
WORK="$(cd "$WORK" && pwd)"
trap '[ -n "${KEEP_WORK:-}" ] || rm -rf "$WORK"' EXIT

PASS=0
FAIL=0
CASE=""
ok()   { PASS=$((PASS + 1)); echo "  ok    $CASE: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL  $CASE: $1"; }

OLD_IMG="sha256:$(printf 'a%.0s' $(seq 1 64))"
NEW_IMG="sha256:$(printf 'b%.0s' $(seq 1 64))"

# 0.3.2 as released: the scripts commit A carries.
REL_032="${REL_032:-2c8a331f}"
if ! git -C "$REPO" cat-file -e "$REL_032^{commit}" 2>/dev/null; then
    REL_032=""
fi

# ── Git, isolated; the GitHub URLs point at the fixture's remote ────────────
UP="$WORK/up"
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
[url "$UP/super"]
    insteadOf = https://github.com/UCSB-AMPLab/digitization-toolkit-software.git
    insteadOf = https://github.com/UCSB-AMPLab/captua.git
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
    while [[ "$1" == *=* ]]; do
        # The fakes stay first on any PATH: a unit's own ~/.pixi/bin (the
        # bench has the real pixi there) must never be reached.
        case "$1" in PATH=*) vars+=("PATH=$FAKEBIN:${1#PATH=}") ;; *) vars+=("$1") ;; esac
        shift
    done
fi
cmd="$1"; shift
[ "$(basename "$cmd")" = pixi ] && cmd="$FAKEBIN/pixi"
exec env "${vars[@]}" "$cmd" "$@"
EOF
printf '#!/bin/sh\necho "pkill $*" >> "$CASE_DIR/log"\nexit 1\n' > "$FAKEBIN/pkill"
# sync: logged, and noted in the durable log, so a case can see where it ran.
printf '#!/bin/sh\necho "sync" >> "$CASE_DIR/log"\n[ -z "${CAPTUA_TEST_DURABLE_LOG:-}" ] || echo sync >> "$CAPTUA_TEST_DURABLE_LOG"\nexit 0\n' > "$FAKEBIN/sync"
# git: the real one; each network operation is logged.
REAL_GIT="$(command -v git)"; export REAL_GIT
cat > "$FAKEBIN/git" <<'EOF'
#!/bin/bash
a=("$@")
while [ "${a[0]:-}" = -C ] || [[ "${a[0]:-}" == --git-dir=* ]]; do
    if [ "${a[0]}" = -C ]; then a=("${a[@]:2}"); else a=("${a[@]:1}"); fi
done
case "${a[0]:-}" in
    fetch|pull|clone|ls-remote|push|remote-https) [ -z "${CASE_DIR:-}" ] || echo "git ${a[*]}" >> "$CASE_DIR/log" ;;
esac
exec "$REAL_GIT" "$@"
EOF
for f in chown sleep; do printf '#!/bin/sh\nexit 0\n' > "$FAKEBIN/$f"; done
printf '#!/bin/sh\necho "LISTEN 0 4096 127.0.0.1:5432 0.0.0.0:*"\n' > "$FAKEBIN/ss"
# pgrep: no backend process, unless FAKE_PGREP_STUCK (an orphan survives).
printf '#!/bin/sh\n[ -n "${FAKE_PGREP_STUCK:-}" ] && { echo 4243; exit 0; }\nexit 1\n' > "$FAKEBIN/pgrep"
printf '#!/bin/sh\nexit 0\n' > "$FAKEBIN/journalctl"
cat > "$FAKEBIN/flock" <<'EOF'
#!/usr/bin/perl
use Fcntl qw(:flock);
my $fd = $ARGV[-1];
open(my $fh, "+<&=", $fd) or exit 2;
exit(flock($fh, LOCK_EX | LOCK_NB) ? 0 : 1);
EOF
printf '#!/bin/sh\n[ "$1" = -D ] && shift\nmkdir -p "$(dirname "$2")" && cp "$1" "$2"\n' > "$FAKEBIN/install"
# free <file>: "free" when no process holds a lock on it, else "held".
cat > "$FAKEBIN/lockstate" <<'EOF'
#!/usr/bin/perl
use Fcntl qw(:flock);
open(my $f, "+<", $ARGV[0]) or do { print "absent"; exit 0 };
print(flock($f, LOCK_EX | LOCK_NB) ? "free" : "held");
EOF

cat > "$FAKEBIN/systemctl" <<'EOF'
#!/bin/bash
echo "systemctl $*" >> "$CASE_DIR/log"
S="$CASE_DIR/sys"
U="$CAPTUA_TEST_ROOT/etc/systemd/system"
D="$CASE_DIR/docker"
cmd="$1"; shift
quiet=0
[ "${1:-}" = --quiet ] && { quiet=1; shift; }
case "$cmd" in
    is-active) [ -f "$S/active_${1%.service}" ]; exit ;;
    is-enabled)
        if { [ -n "${FAKE_ISENABLED_FAILS:-}" ] && [ "${1%.service}" = "$FAKE_ISENABLED_FAILS" ]; } \
                || { [ -n "${FAKE_ISENABLED_FAILS_AFTER_STOP:-}" ] && [ "${1%.service}" = "$FAKE_ISENABLED_FAILS_AFTER_STOP" ] && [ -e "$CASE_DIR/stopped_${1%.service}" ]; }; then
            echo "Failed to get unit file state for $1: Connection timed out" >&2; exit 1
        fi
        if [ -f "$S/enabled_${1%.service}" ]; then [ "$quiet" = 1 ] || echo enabled; exit 0; fi
        [ "$quiet" = 1 ] || echo disabled; exit 1 ;;
    enable)
        for u in "$@"; do
            [ -f "$U/${u%.service}.service" ] || { echo "Unit $u does not exist." >&2; exit 1; }
            touch "$S/enabled_${u%.service}"
        done ;;
    disable)
        for u in "$@"; do
            if [ -n "${FAKE_DISABLE_FAILS:-}" ] && [ "${u%.service}" = "$FAKE_DISABLE_FAILS" ]; then exit 1; fi
            rm -f "$S/enabled_${u%.service}"
        done ;;
    show)
        u="${1%.service}"
        if [ -n "${FAKE_SHOW_FAILS:-}" ] && [ "$u" = "$FAKE_SHOW_FAILS" ]; then exit 1; fi
        case "$*" in
            *ActiveState*) if [ -f "$S/active_$u" ]; then echo active; else echo inactive; fi ;;
            *MainPID*) if [ -f "$S/active_$u" ]; then echo 4242; else echo 0; fi ;;
        esac ;;
    stop)
        for u in "$@"; do
            u="${u%.service}"
            if [ -n "${FAKE_STOP_FAILS:-}" ] && [ "$u" = "$FAKE_STOP_FAILS" ]; then exit 1; fi
            [ -z "${FAKE_DOCKER_DOWN_ON_STOP:-}" ] || [ "$u" != dtk ] || : > "$CASE_DIR/docker_down"
            # FAKE_JOURNAL_ON_STOP=<name>: the stop interrupts an operation, whose
            # journal is left in the data directory.
            if [ -n "${FAKE_JOURNAL_ON_STOP:-}" ] && { [ "$u" = dtk ] || [ "$u" = captua ]; } && [ -d "$CAPTUA_TEST_ROOT/var/lib/$u" ]; then echo '{}' > "$CAPTUA_TEST_ROOT/var/lib/$u/$FAKE_JOURNAL_ON_STOP"; fi
            rm -f "$S/active_$u"; : > "$CASE_DIR/stopped_$u"
            case "$u" in dtk|captua) rm -f "$D/$u/db" "$D/$u/frontend" ;; esac
        done ;;
    restart) for u in "$@"; do touch "$S/active_${u%.service}"; done ;;
    start)
        u="${1%.service}"
        if [ "$u" != captua ] && [ "$u" != dtk ]; then touch "$S/active_$u"; exit 0; fi
        [ -f "$U/$u.service" ] || { echo "Unit $u.service not found." >&2; exit 5; }
        flag="$(sed -n 's/^ConditionPathExists=!//p' "$U/$u.service.d/unresolved.conf" 2>/dev/null | head -n 1)"
        if [ -n "$flag" ] && [ -e "$flag" ]; then
            echo "condition failed: start skipped" >> "$CASE_DIR/log"; exit 0
        fi
        data="$CAPTUA_TEST_ROOT/var/lib/$u/db/postgres"
        [ -f "$data/PG_VERSION" ] || { echo "empty cluster in $data" >> "$CASE_DIR/log"; mkdir -p "$data"; echo empty > "$data/PG_VERSION"; }
        wd="$(sed -n 's/^WorkingDirectory=//p' "$U/$u.service")"
        cat "$wd/VERSION" >> "$S/started"
        # The backend runs from the environment in the checkout it starts from.
        if [ "$(cat "$wd/backend/.pixi/envs/default/prefix" 2>/dev/null)" != "$(cd "$wd/backend" 2>/dev/null && pwd -P)" ]; then
            echo "backend started on a stale environment" >> "$CASE_DIR/log"
        fi
        echo "$u $(sed -n 's/^WorkingDirectory=//p' "$U/$u.service")" >> "$S/started_units"
        touch "$S/active_$u"
        mkdir -p "$D/$u"; touch "$D/$u/ctr" "$D/$u/db"
        cp "$D/tag_$u-frontend_latest" "$D/$u/frontend" 2>/dev/null
        exit 0 ;;
esac
exit 0
EOF

cat > "$FAKEBIN/curl" <<'EOF'
#!/bin/bash
# The backend's /health answers while captua or dtk is active. Any other URL
# is a package registry, which answers unless FAKE_OFFLINE is set or its host
# is FAKE_UNREACHABLE.
url="${!#}"
case "$url" in
    *127.0.0.1:8000*)
        [ -f "$CASE_DIR/sys/active_captua" ] || [ -f "$CASE_DIR/sys/active_dtk" ] || exit 7
        echo '{"status":"ok"}' ;;
    *)
        echo "curl $url" >> "$CASE_DIR/log"
        host="${url#*://}"; host="${host%%/*}"
        [ -z "${FAKE_OFFLINE:-}" ] || exit 6
        [ "$host" != "${FAKE_UNREACHABLE:-}" ] || exit 6
        # FAKE_FLAKY=<host>:<n>: that host fails its first <n> requests.
        if [ "${FAKE_FLAKY%%:*}" = "$host" ]; then
            n="$(cat "$CASE_DIR/flaky" 2>/dev/null || echo 0)"; echo $((n + 1)) > "$CASE_DIR/flaky"
            [ "$n" -ge "${FAKE_FLAKY#*:}" ] || exit 28
        fi
        printf '200' ;;
esac
EOF

cat > "$FAKEBIN/pixi" <<'EOF'
#!/bin/bash
echo "pixi $* old-lock=$(lockstate "$CAPTUA_TEST_ROOT/run/dtk-update.lock") new-lock=$(lockstate "$CAPTUA_TEST_ROOT/run/captua-update.lock")" >> "$CASE_DIR/log"
case "$1" in
    --version) echo "pixi 0.0.0" ;;
    install)
        [ -z "${FAKE_PIXI_FAIL:-}" ] || exit 1
        mkdir -p .pixi/envs/default && pwd -P > .pixi/envs/default/prefix
        sp=.pixi/envs/default/lib/python3.11/site-packages
        if [ ! -e "$sp/gphoto2-2.6.4.dist-info/WHEEL" ]; then
            mkdir -p "$sp/gphoto2-2.6.4.dist-info"
            echo "Tag: cp311-cp311-manylinux_2_28_aarch64" > "$sp/gphoto2-2.6.4.dist-info/WHEEL"
        fi ;;
    run)
        sp=.pixi/envs/default/lib/python3.11/site-packages
        if [ "$2" = setup-camera-link ]; then
            [ "${FAKE_PROVISION_FAIL:-}" != camera ] || exit 1
            mkdir -p "$sp" && echo /usr/lib/python3/dist-packages > "$sp/system-packages.pth"
        fi
        if [ "$2" = python ] && [ "$4" = pip ] && [ "$5" = install ]; then
            [ "${FAKE_PROVISION_FAIL:-}" != gphoto2 ] || exit 1
            mkdir -p "$sp/gphoto2-2.6.4.dist-info"
            echo "Tag: cp311-cp311-linux_aarch64" > "$sp/gphoto2-2.6.4.dist-info/WHEEL"
        fi
        if [ "$2" = alembic ] && [ "$3" = heads ]; then echo "rev-B (head)"; fi
        if [ "$2" = db-upgrade ]; then echo migrated > "$CASE_DIR/db_state"; fi ;;
esac
exit 0
EOF

cat > "$FAKEBIN/docker" <<'EOF'
#!/bin/bash
D="$CASE_DIR/docker"
echo "docker $*" >> "$CASE_DIR/log"
if [ -e "$CASE_DIR/docker_down" ]; then
    echo "Cannot connect to the Docker daemon" >&2; exit 1
fi
norm() {
    case "$1" in sha256:*) echo "$1"; return ;; esac
    local n="$1"
    case "${n##*/}" in *:*) ;; *) n="$n:latest" ;; esac
    echo "tag_$(echo "$n" | tr ':/' '__')"
}
resolve() {
    case "$1" in sha256:*) [ -f "$D/known_$1" ] && echo "$1"; return ;; esac
    cat "$D/$(norm "$1")" 2>/dev/null
}
has_role() { grep -qx "$1" "$D/roles" 2>/dev/null; }
# sqlstr <sql>: the first string literal after "length(", '' read as one quote.
sqlstr() { printf '%s' "$1" | perl -ne "if (/length\('((?:[^']|'')*)'\)/) { (\$v = \$1) =~ s/''/'/g; print \$v; exit }"; }
# docker exec -i <container> ...: the compose exec of that container's project.
if [ "$1" = exec ]; then
    shift; [ "$1" = -i ] && shift
    cid="$1"; shift
    set -- compose -p "${cid#ctr-}" exec -T db "$@"
fi
if [ "$1" = compose ]; then
    shift
    p=""
    bind=""
    while :; do
        case "$1" in
            -f) [ -n "$p" ] || p="$(sed -n 's/^name: *//p' "$2" | head -n 1)"
                # A compose file that still binds the old data directory.
                if grep -q "bind: dtk" "$2" 2>/dev/null; then bind=dtk; fi
                shift 2 ;;
            -p) p="$2"; shift 2 ;;
            *) break ;;
        esac
    done
    sub="$1"; shift
    P="$D/$p"
    case "$sub" in
        config) if [ "${1:-}" = --images ]; then echo "$p-frontend"; else echo "name: $p"; fi ;;
        ps)
            case "$*" in
                *"--services --status running"*) [ -f "$P/db" ] && echo db; [ -f "$P/frontend" ] && echo frontend ;;
                *"-q frontend"*) [ -f "$P/frontend" ] && echo "cid-frontend-$p" ;;
            esac ;;
        build)
            [ -z "${FAKE_BUILD_FAIL:-}" ] || exit 1
            echo "$NEW_IMG" > "$D/tag_$p-frontend_latest"; touch "$D/known_$NEW_IMG" ;;
        up)
            data="$CAPTUA_TEST_ROOT/var/lib/${bind:-$p}/db/postgres"
            [ -f "$data/PG_VERSION" ] || { echo "empty cluster in $data" >> "$CASE_DIR/log"; mkdir -p "$data"; echo empty > "$data/PG_VERSION"; }
            mkdir -p "$P"; touch "$P/ctr" "$P/db" ;;
        down) [ -n "${FAKE_DOWN_KEEPS:-}" ] && [ "$p" = "$FAKE_DOWN_KEEPS" ] || rm -rf "$P" ;;
        stop) rm -f "$P/db" ;;
        exec)
            [ "$1" = -T ] && shift
            shift
            [ -f "$P/db" ] || { echo "service db is not running" >&2; exit 1; }
            tool="$1"; shift
            user=""; sql=""
            while [ $# -gt 0 ]; do
                case "$1" in
                    -U) user="$2"; shift 2 ;;
                    -Atc|-c) sql="$2"; shift 2 ;;
                    -v|-d) shift 2 ;;
                    *) shift ;;
                esac
            done
            case "$tool" in
                pg_isready) exit 0 ;;
                pg_dump)
                    has_role "$user" || { echo "pg_dump: role \"$user\" does not exist" >&2; exit 1; }
                    echo "-- dump as $user"; seq 1 300
                    # What a restore puts back: the tables' owner and the stored paths.
                    echo "ALTER TABLE public.record_images OWNER TO $user;"
                    sed 's/^/-- path /' "$D/paths" ;;
                psql)
                    has_role "$user" || { echo "psql: FATAL: role \"$user\" does not exist" >&2; exit 2; }
                    [ -n "$sql" ] || sql="$(cat)"
                    if [ -n "${FAKE_OLD_DB_FAILS:-}" ] && [ "$p" = dtk ]; then
                        case "$FAKE_OLD_DB_FAILS" in
                            3) echo "ERROR:  canceling statement due to statement timeout" >&2; exit 3 ;;
                            *) echo "psql: server closed the connection" >&2; exit 2 ;;
                        esac
                    fi
                    echo "psql -U $user $(printf '%s' "$sql" | head -n 1)" >> "$CASE_DIR/log"
                    # A dump loaded: its owner must be a role; its paths replace the table's.
                    case "$sql" in
                        "-- dump as "*)
                            owner="$(printf '%s\n' "$sql" | sed -n 's/^ALTER TABLE .* OWNER TO \(.*\);$/\1/p' | head -n 1)"
                            if [ -n "$owner" ] && ! has_role "$owner"; then
                                echo "ERROR:  role \"$owner\" does not exist" >&2; exit 3
                            fi
                            printf '%s\n' "$sql" | sed -n 's/^-- path //p' > "$D/paths"
                            echo "restored a dump owned by ${owner:-nobody}" >> "$CASE_DIR/log"
                            exit 0 ;;
                        *"FROM pg_database WHERE datname"*) echo 1; exit 0 ;;
                        *"to_regclass('public.collections')"*) echo; exit 0 ;;
                    esac
                    # The stored paths: "<table>|<column>|<value>" lines in $D/paths.
                    case "$sql" in
                        *"to_regclass('public.record_images')"*)
                            if [ -n "${FAKE_NO_CARD_TABLE:-}" ]; then echo "t|f"; else echo "t|t"; fi
                            exit 0 ;;
                        "-- captua-rename paths overflow"*)
                            # values that would pass 512 characters once rewritten
                            printf '%s\n' "$sql" | sed -n 's/^-- column //p' | while read -r t c old new; do
                                n="$(awk -F'|' -v t="$t" -v c="$c" -v p="$old" -v d=$(( ${#new} - ${#old} )) '$1 == t && $2 == c && index($3, p) == 1 && length($3) + d > 512 { n++ } END { print n + 0 }' "$D/paths")"
                                echo "$t.$c=$n"
                            done
                            exit 0 ;;
                        "-- captua-rename paths count"*)
                            pre="$(sqlstr "$sql")"
                            awk -F'|' -v p="$pre" 'index($3, p) == 1 { n++ } END { print n + 0 }' "$D/paths" 2>/dev/null
                            exit 0 ;;
                        "-- captua-rename paths update"*)
                            echo "paths transaction as $user" >> "$CASE_DIR/log"
                            if [ -n "${FAKE_KILL_IN_PATHS:-}" ]; then
                                kill -KILL "$(head -n 1 "$CAPTUA_TEST_ROOT/run/captua-update.lock")"; exit 1
                            fi
                            printf '%s\n' "$sql" | sed -n 's/^-- column //p' | while read -r t c old new; do
                                n="$(awk -F'|' -v t="$t" -v c="$c" -v p="$old" '$1 == t && $2 == c && index($3, p) == 1 { n++ } END { print n + 0 }' "$D/paths")"
                                awk -F'|' -v OFS='|' -v t="$t" -v c="$c" -v p="$old" -v q="$new" \
                                    '$1 == t && $2 == c && index($3, p) == 1 { $3 = q substr($3, length(p) + 1) } { print }' "$D/paths" > "$D/paths.new"
                                mv "$D/paths.new" "$D/paths"
                                echo "$t.$c=$n"
                            done
                            exit 0 ;;
                        "SELECT count(*) FROM "*)
                            t="$(printf '%s' "$sql" | awk '{print $4}')"; c="$(printf '%s' "$sql" | sed -n 's/.*left(\([a-z_]*\),.*/\1/p')"
                            pre="$(sqlstr "$sql")"
                            awk -F'|' -v t="$t" -v c="$c" -v p="$pre" '$1 == t && $2 == c && index($3, p) == 1 { n++ } END { print n + 0 }' "$D/paths"
                            exit 0 ;;
                    esac
                    case "$sql" in
                        *alembic_version*) echo rev-B ;;
                        *"pg_authid WHERE oid = 10"*) head -n 1 "$D/roles" ;;
                        *"FROM pg_roles WHERE rolname"*)
                            r="$(printf '%s' "$sql" | sed -n "s/.*rolname = '\([^']*\)'.*/\1/p")"
                            has_role "$r" && echo 1 ;;
                        "CREATE ROLE "*)
                            case "$sql" in *SUPERUSER*LOGIN*) ;; *) echo "fake: CREATE ROLE without SUPERUSER LOGIN" >&2; exit 1 ;; esac
                            r="$(printf '%s' "$sql" | awk '{print $3}')"
                            echo "$r" >> "$D/roles" ;;
                        "ALTER ROLE "*)
                            from="$(printf '%s' "$sql" | sed -n 's/^ALTER ROLE "\([^"]*\)" RENAME TO "\([^"]*\)"$/\1/p')"
                            to="$(printf '%s' "$sql" | sed -n 's/^ALTER ROLE "\([^"]*\)" RENAME TO "\([^"]*\)"$/\2/p')"
                            [ "$from" != "$user" ] || { echo "ERROR: session user cannot be renamed" >&2; exit 1; }
                            sed "s/^$from\$/$to/" "$D/roles" > "$D/roles.new" && mv "$D/roles.new" "$D/roles" ;;
                        "DROP ROLE "*)
                            r="$(printf '%s' "$sql" | awk '{print $3}')"
                            [ "$r" != "$user" ] || exit 1
                            grep -vx "$r" "$D/roles" > "$D/roles.new"; mv "$D/roles.new" "$D/roles" ;;
                    esac ;;
            esac ;;
    esac
    exit 0
fi
case "$1" in
    ps)
        if [ -n "${FAKE_PS_FAILS:-}" ] && printf '%s\n' "$@" | grep -q 'com.docker.compose.service=db'; then exit 1; fi
        p="$(printf '%s\n' "$@" | sed -n 's/^label=com.docker.compose.project=//p')"
        svc="$(printf '%s\n' "$@" | sed -n 's/^label=com.docker.compose.service=//p')"
        if [ -n "$p" ] && [ -f "$D/$p/ctr" ] && { [ -z "$svc" ] || [ -f "$D/$p/db" ]; }; then echo "ctr-$p"; fi ;;
    tag)
        id="$(resolve "$2")"; [ -n "$id" ] || exit 1
        echo "$id" > "$D/$(norm "$3")" ;;
    image)
        case "$2" in
            inspect) id="$(resolve "${!#}")"; [ -n "$id" ] && echo "$id" || exit 1 ;;
            ls) repo="$3"; for f in "$D"/tag_"$repo"_*; do [ -e "$f" ] && echo "${f##*/tag_"$repo"_}"; done ;;
            rm) rm -f "$D/$(norm "$3")" ;;
        esac ;;
    container)
        cid="${!#}"; p="${cid#cid-frontend-}"
        [ -f "$D/$p/frontend" ] || exit 1
        case "$*" in
            *Config.Image*) echo "$p-frontend" ;;
            *) cat "$D/$p/frontend" ;;
        esac ;;
    network) exit 1 ;;
esac
exit 0
EOF
chmod +x "$FAKEBIN"/*
export FAKEBIN OLD_IMG NEW_IMG

# ── The fixture's scripts ───────────────────────────────────────────────────
# Every system path into the case's fake root. captua-names.sh quotes its
# names in single quotes, which would keep the root's variable from
# expanding: they become double quotes.
TESTPATHS='s#/home/pi/#$CAPTUA_TEST_ROOT/home/pi/#g; s#^RENAME_TEMPLATE_CHECKOUT=.*#RENAME_TEMPLATE_CHECKOUT="/home/pi/captua"#; s#/var/lib/#$CAPTUA_TEST_ROOT/var/lib/#g; s#/var/log/#$CAPTUA_TEST_ROOT/var/log/#g; s#/etc/#$CAPTUA_TEST_ROOT/etc/#g; s#/run/#$CAPTUA_TEST_ROOT/run/#g; s#/usr/local/#$CAPTUA_TEST_ROOT/usr/local/#g; s#/boot/firmware#$CAPTUA_TEST_ROOT/boot/firmware#g; s#^RENAME_PROFILE=.*#RENAME_PROFILE="$CAPTUA_TEST_ROOT/home/.bash_profile"#'
stub() { printf '#!/bin/sh\necho "%s $*" >> "$CASE_DIR/log"\nexit 0\n' "$(basename "$1")" > "$1"; chmod +x "$1"; }

mkdir -p "$UP/super/scripts" "$UP/super/backend" "$UP/super/frontend"
git init -q "$UP/super"
# A: 0.3.2. Its update.sh as released when this repository has the commit;
# otherwise (a copy without history, as on the bench) a stand-in that does
# what 0.3.2's does up to the hand-over: the old lock on descriptor 9, the
# record of what runs, the pull, and the marker with its fields.
if [ -n "$REL_032" ]; then
    echo "A's update.sh: 0.3.2 as released ($REL_032)"
    git -C "$REPO" show "$REL_032:scripts/update.sh" | sed "$TESTPATHS" > "$UP/super/scripts/update.sh"
    git -C "$REPO" show "$REL_032:scripts/captua-env.sh" > "$UP/super/scripts/captua-env.sh"
else
    echo "A's update.sh: a stand-in for 0.3.2's hand-over (no 0.3.2 commit in this copy)"
    cat > "$UP/super/scripts/update.sh" <<'EOF'
#!/bin/bash
set -e
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
L="$CAPTUA_TEST_ROOT/run/dtk-update.lock"
exec 9<>"$L"
flock -n 9 || { echo "✗ Another update or rollback is running"; exit 1; }
echo "$$" > "$L"
cd "$PROJECT_ROOT"
from="$(git rev-parse HEAD)"
restore="$(cat "$CAPTUA_TEST_ROOT/var/lib/dtk/backups/last-deployed-SHA")"
saved="$(docker container inspect --format '{{.Image}}' cid-frontend-dtk 2>/dev/null || true)"
tag=""
if [ -n "$saved" ]; then
    tag="dtk-frontend:pre-update-$(date +%Y%m%d-%H%M%S)"
    docker tag "$saved" "$tag" || tag=""
fi
git fetch -q origin
git merge -q --ff-only '@{u}'
grep -qxF '# captua-update-handover: 1' scripts/update.sh || { echo "no hand-over"; exit 1; }
export CAPTUA_UPDATE_HANDOVER=1 CAPTUA_UPDATE_HANDOVER_PID="$$" \
    CAPTUA_UPDATE_HANDOVER_ROOT="$PROJECT_ROOT" CAPTUA_UPDATE_HANDOVER_FROM="$from" \
    CAPTUA_UPDATE_HANDOVER_TO="$(git rev-parse HEAD)" \
    CAPTUA_UPDATE_HANDOVER_RESTORE_SHA="$restore" \
    CAPTUA_UPDATE_HANDOVER_RESTORE_SOURCE="the last deployed version" \
    CAPTUA_UPDATE_HANDOVER_PREV_STATE=present CAPTUA_UPDATE_HANDOVER_PREV_SHA="$restore" \
    CAPTUA_UPDATE_HANDOVER_LOCK=held CAPTUA_UPDATE_HANDOVER_FRONTEND_IMAGE=dtk-frontend \
    CAPTUA_UPDATE_HANDOVER_FRONTEND_SAVED="$saved" CAPTUA_UPDATE_HANDOVER_FRONTEND_TAG="$tag" \
    CAPTUA_UPDATE_HANDOVER_TREE_TOUCHED=0 CAPTUA_UPDATE_HANDOVER_MODS_DIR=
echo "→ Handing over to the new version's update.sh"
exec "$BASH" scripts/update.sh "$@"
EOF
    cp "$SCRIPTS/captua-env.sh" "$UP/super/scripts/captua-env.sh"
fi
# old_source <file>: a unit file as 0.3.2 shipped it.
old_source() {
    if [ -n "$REL_032" ]; then
        git -C "$REPO" show "$REL_032:scripts/$1"
    else
        sed 's/captua/dtk/g' "$SCRIPTS/$(echo "$1" | sed 's/^dtk/captua/')"
    fi
}
for s in provision-chdk-usb.sh provision-rclone.sh provision-hostname.sh install-network-permissions.sh install-system-helper.sh provision-clock.sh; do
    stub "$UP/super/scripts/$s"
done
printf 'name: dtk\nservices: {}\n' > "$UP/super/docker-compose.yml"
echo "services: {}" > "$UP/super/docker-compose.pi.yml"
# A's lock names the hosts its packages come from, as a real one does.
printf '%s\n' lock-A "- conda: https://conda.anaconda.org/conda-forge/linux-aarch64/python-3.11.tar.bz2" \
    "- pypi: https://files.pythonhosted.org/packages/fastapi.whl" \
    "- pypi: git+https://github.com/UCSB-AMPLab/pychdk?tag=v0.1.4#fa747a36" > "$UP/super/backend/pixi.lock"
echo "fe-A" > "$UP/super/frontend/app"
echo "A" > "$UP/super/VERSION"
g -C "$UP/super" add -A; g -C "$UP/super" commit -m A
SHA_A="$(git -C "$UP/super" rev-parse HEAD)"

# B: this checkout's scripts.
sed "$TESTPATHS" "$SCRIPTS/update.sh" > "$UP/super/scripts/update.sh"
sed "s/'/\"/g; $TESTPATHS" "$SCRIPTS/captua-names.sh" > "$UP/super/scripts/captua-names.sh"
sed "$TESTPATHS" "$SCRIPTS/captua-rename.sh" > "$UP/super/scripts/captua-rename.sh"
sed "$TESTPATHS" "$SCRIPTS/rollback-update.sh" > "$UP/super/scripts/rollback-update.sh"
cp "$SCRIPTS/captua-env.sh" "$UP/super/scripts/captua-env.sh"
# The templates keep /home/pi/captua: the install puts the checkout's path in.
TEMPLATEPATHS="${TESTPATHS#*; }"
for s in captua.service captua-secrets.service captua-mdns-alias.service captua-unresolved.conf captua-update-page.conf; do
    sed "$TEMPLATEPATHS" "$SCRIPTS/$s" > "$UP/super/scripts/$s"
done
[ ! -f "$SCRIPTS/provision-backend-env.sh" ] || cp "$SCRIPTS/provision-backend-env.sh" "$UP/super/scripts/provision-backend-env.sh"
# install-system-helper.sh: installs what the real one does, into the root.
cat > "$UP/super/scripts/install-system-helper.sh" <<'EOF'
#!/bin/sh
echo "install-system-helper.sh" >> "$CASE_DIR/log"
R="$CAPTUA_TEST_ROOT"
mkdir -p "$R/usr/local/bin" "$R/etc/sudoers.d" "$R/usr/local/share/captua-update-page" "$R/etc/systemd/system/captua.service.d"
printf '#!/bin/sh\necho "helper $*" >> "$CASE_DIR/log"\n' > "$R/usr/local/bin/captua-system-helper"
chmod 0755 "$R/usr/local/bin/captua-system-helper"
echo "pi ALL=(root) NOPASSWD: $R/usr/local/bin/captua-system-helper" > "$R/etc/sudoers.d/captua-system-helper"
echo page > "$R/usr/local/share/captua-update-page/index.html"
cp "$(dirname "$0")/captua-update-page.conf" "$R/etc/systemd/system/captua.service.d/update-page.conf"
EOF
chmod +x "$UP/super/scripts/"*.sh
printf 'name: captua\nservices: {}\n' > "$UP/super/docker-compose.yml"
echo "lock-B" > "$UP/super/backend/pixi.lock"
echo "fe-B" > "$UP/super/frontend/app"
echo "B" > "$UP/super/VERSION"
g -C "$UP/super" add -A; g -C "$UP/super" commit -m B
SHA_B="$(git -C "$UP/super" rev-parse HEAD)"

# C: a later release on its own branch, for the update after the phase.
g -C "$UP/super" checkout -q -b later "$SHA_B"
echo "C" > "$UP/super/VERSION"
g -C "$UP/super" commit -qam C
SHA_C="$(git -C "$UP/super" rev-parse HEAD)"
g -C "$UP/super" checkout -q dev
# D: B with an update.sh that says which script ran the phase.
g -C "$UP/super" checkout -q -b newscript "$SHA_B"
awk '{ print } /^rename_phase\(\) \{$/ { print "    echo \"the phase runs in D'"'"'s update.sh\" >> \"$CASE_DIR/log\"" }' "$UP/super/scripts/update.sh" > "$WORK/d.sh"
grep -q "runs in D" "$WORK/d.sh" || { echo "fixture: could not mark D's update.sh"; exit 1; }
cp "$WORK/d.sh" "$UP/super/scripts/update.sh"
g -C "$UP/super" commit -qam D
SHA_D="$(git -C "$UP/super" rev-parse HEAD)"
g -C "$UP/super" checkout -q dev

TEMPLATE="$WORK/template"
git clone -q "$UP/super" "$TEMPLATE" 2>/dev/null
g -C "$TEMPLATE" reset --hard "$SHA_A"
g -C "$TEMPLATE" remote set-url origin https://github.com/UCSB-AMPLab/digitization-toolkit-software.git
[ "$(git -C "$TEMPLATE" rev-parse HEAD)" = "$SHA_A" ] || { echo "fixture: could not build the unit checkout"; exit 1; }

# ── A 0.3.2 unit, in the case's root ────────────────────────────────────────
old_unit() {
    local R="$CAPTUA_TEST_ROOT" U
    U="$R/etc/systemd/system"
    mkdir -p "$R/var/lib/dtk/backups" "$R/var/lib/dtk/db/postgres" "$R/var/lib/dtk/projects/p1" \
        "$R/var/log/dtk" "$R/etc/dtk" "$R/run" "$R/usr/local/bin" "$R/usr/local/sbin" \
        "$R/usr/local/share/dtk-update-page" "$R/boot/firmware" "$R/home" "$U/dtk.service.d" \
        "$U/triggerhappy.service.d" "$R/etc/sudoers.d" "$R/etc/NetworkManager/dispatcher.d" \
        "$R/etc/udev/rules.d" "$R/etc/triggerhappy/triggers.d" "$R/etc/chromium/policies/managed" \
        "$R/etc/systemd/journald.conf.d"
    chmod 0700 "$R/etc/dtk"
    echo "$SHA_A" > "$R/var/lib/dtk/backups/last-deployed-SHA"
    printf 'sha: %s\nimage: %s\n' "$SHA_A" "$OLD_IMG" > "$R/var/lib/dtk/backups/last-deployed-frontend"
    echo "16 original" > "$R/var/lib/dtk/db/postgres/PG_VERSION"
    echo "master" > "$R/var/lib/dtk/projects/p1/img.tif"
    printf 'DTK_OFFSITE_REMOTE=b2:unit\nDTK_RCLONE_CONFIG=%s/var/lib/dtk/rclone.conf\n' "$R" > "$R/var/lib/dtk/offsite.env"
    chmod 0640 "$R/var/lib/dtk/offsite.env"
    echo "capture" > "$R/var/log/dtk/capture.log"
    printf 'state=done\n' > "$R/etc/dtk/hostname-switch"
    # The units, as 0.3.2 installed them.
    old_source dtk.service | sed "$TESTPATHS" > "$U/dtk.service"
    old_source dtk-secrets.service | sed "$TESTPATHS" > "$U/dtk-secrets.service"
    old_source dtk-mdns-alias.service | sed "$TESTPATHS" > "$U/dtk-mdns-alias.service"
    printf '[Unit]\nConditionPathExists=!%s/etc/dtk/unresolved-deployment\n' "$R" > "$U/dtk.service.d/unresolved.conf"
    printf '[Service]\nExecStartPre=+-%s/usr/local/bin/dtk-system-helper update-page-stop\n' "$R" > "$U/dtk.service.d/update-page.conf"
    printf '[Service]\nExecStartPre=-%s/usr/local/sbin/dtk-mdns-alias --finish\n' "$R" > "$U/dtk.service.d/hostname.conf"
    printf '[Service]\nExecStartPost=-/usr/bin/timeout 20 %s/usr/local/sbin/dtk-thd-sync\n' "$R" > "$U/triggerhappy.service.d/run-as-root.conf"
    # The installed files.
    printf '#!/bin/sh\necho "old helper $*" >> "$CASE_DIR/log"\n' > "$R/usr/local/bin/dtk-system-helper"
    chmod 0755 "$R/usr/local/bin/dtk-system-helper"
    echo "pi ALL=(root) NOPASSWD: $R/usr/local/bin/dtk-system-helper" > "$R/etc/sudoers.d/dtk-system-helper"
    chmod 0440 "$R/etc/sudoers.d/dtk-system-helper"
    echo page > "$R/usr/local/share/dtk-update-page/index.html"
    printf '#!/bin/sh\n# dtk-mdns-alias\n' > "$R/usr/local/sbin/dtk-mdns-alias"
    printf '#!/bin/sh\n# dtk-thd-sync\n' > "$R/usr/local/sbin/dtk-thd-sync"
    printf '#!/bin/sh\nsystemd-run %s/usr/local/sbin/dtk-thd-sync "$1"\n' "$R" > "$R/usr/local/sbin/dtk-thd-enqueue"
    chmod 0755 "$R/usr/local/sbin/"*
    printf '#!/bin/sh\nsystemctl restart dtk-mdns-alias.service\n' > "$R/etc/NetworkManager/dispatcher.d/90-dtk-mdns-alias"
    chmod 0755 "$R/etc/NetworkManager/dispatcher.d/90-dtk-mdns-alias"
    printf 'RUN+="%s/usr/local/sbin/dtk-thd-enqueue $env{DEVNAME}"\n' "$R" > "$R/etc/udev/rules.d/61-dtk-triggerhappy.rules"
    echo "KEY_F2+KEY_LEFTCTRL+KEY_LEFTALT 1 /usr/bin/chvt 2" > "$R/etc/triggerhappy/triggers.d/dtk-vt-escape.conf"
    echo '{ "TranslateEnabled": false }' > "$R/etc/chromium/policies/managed/dtk-no-translate.json"
    echo '{ "PasswordManagerEnabled": false }' > "$R/etc/chromium/policies/managed/dtk-no-password-manager.json"
    printf '[Journal]\nSystemMaxUse=100M\n' > "$R/etc/systemd/journald.conf.d/dtk.conf"
    # The kiosk's login block and the boot toggle.
    cat > "$R/home/.bash_profile" <<PROFILE
if [ -f "\$HOME/.bashrc" ]; then
    . "\$HOME/.bashrc"
fi
if [[ "\$(tty)" == "/dev/tty1" ]] && [[ ! -f $R/boot/firmware/dtk-no-kiosk ]]; then
    exec $R/home/pi/dtk/scripts/start-kiosk.sh
fi
PROFILE
    : > "$R/boot/firmware/dtk-no-kiosk"
    # Running: dtk active, its containers up on the old image.
    S="$CASE_DIR/sys"; D="$CASE_DIR/docker"
    mkdir -p "$S" "$D/dtk"
    touch "$S/enabled_dtk" "$S/enabled_dtk-secrets" "$S/enabled_dtk-mdns-alias" "$S/active_dtk" "$S/active_dtk-mdns-alias"
    echo A > "$S/started"
    touch "$D/dtk/ctr" "$D/dtk/db" "$D/known_$OLD_IMG"
    echo "$OLD_IMG" > "$D/dtk/frontend"
    echo "$OLD_IMG" > "$D/tag_dtk-frontend_latest"
    echo dtkadmin > "$D/roles"
    # The stored paths: on the card, on a drive, and one under another root.
    cat > "$D/paths" <<PATHS
record_images|file_path|$R/var/lib/dtk/projects/p1/img.tif
record_images|thumbnail_path|$R/var/lib/dtk/projects/p1/thumbnails/img.jpg
record_images|file_path|$R/var/lib/dtk/mounts/sda1/dtk-projects/p2/x.tif
record_images|file_path|/media/other/y.tif
colour_card_shots|file_path|$R/var/lib/dtk/projects/p1/card.dng
colour_card_shots|preview_path|$R/var/lib/dtk/projects/p1/card.jpg
PATHS
    python3 -c 'import json, sys; open(sys.argv[1], "w").write(json.dumps({"projects_root": sys.argv[2]}, indent=2))' \
        "$R/var/lib/dtk/storage-override.json" "$R/var/lib/dtk/mounts/sda1/dtk-projects"
    chmod 0640 "$R/var/lib/dtk/storage-override.json"
}

# run_case <name> [args...]: a fresh unit, then the update as an operator
# runs it on 0.3.2 (A's update.sh, which pulls and hands over). FAKE_SETUP,
# when set, is evaluated after the unit is laid out. Leaves OUT, RC.
run_case() {
    CASE="$1"; shift
    # (The text DATA_DIR stays out of the paths: a setting holding it refuses.)
    CASE_DIR="$WORK/cases/$(echo "$CASE" | tr ' /:' '___' | sed 's/DATA_DIR/datadir/g')"
    mkdir -p "$CASE_DIR"
    export CASE_DIR
    export CAPTUA_TEST_ROOT="$CASE_DIR/root"
    OLD_CO="$CAPTUA_TEST_ROOT/home/pi/dtk"; NEW_CO="$CAPTUA_TEST_ROOT/home/pi/captua"
    PROJECT_ROOT="$OLD_CO"
    export PROJECT_ROOT
    mkdir -p "$CAPTUA_TEST_ROOT/home/pi"
    cp -R "$TEMPLATE" "$PROJECT_ROOT"
    cp "$WORK/gitconfig" "$CASE_DIR/gitconfig"
    printf '[safe]\n    directory = %s\n' "$OLD_CO" >> "$CASE_DIR/gitconfig"
    export GIT_CONFIG_GLOBAL="$CASE_DIR/gitconfig"
    # The pixi environment as 0.3.2 installs it, naming /home/pi/dtk.
    mkdir -p "$PROJECT_ROOT/backend/.pixi/envs/default"
    echo "$OLD_CO/backend" > "$PROJECT_ROOT/backend/.pixi/envs/default/prefix"
    # As on the bench: the camera link, and gphoto2 from the lock's wheel.
    # FAKE_ENV_PTH=0 drops the link; FAKE_ENV_GPHOTO2=source has the binding
    # built from source.
    sp="$PROJECT_ROOT/backend/.pixi/envs/default/lib/python3.11/site-packages"
    mkdir -p "$sp/gphoto2-2.6.4.dist-info"
    [ "${FAKE_ENV_PTH:-1}" = 0 ] || echo /usr/lib/python3/dist-packages > "$sp/system-packages.pth"
    if [ "${FAKE_ENV_GPHOTO2:-wheel}" = source ]; then
        echo "Tag: cp311-cp311-linux_aarch64" > "$sp/gphoto2-2.6.4.dist-info/WHEEL"
    else
        echo "Tag: cp311-cp311-manylinux_2_28_aarch64" > "$sp/gphoto2-2.6.4.dist-info/WHEEL"
    fi
    [ -z "${FAKE_UNIT_AT:-}" ] || g -C "$PROJECT_ROOT" reset --hard "$FAKE_UNIT_AT"
    [ -z "${FAKE_UPSTREAM:-}" ] || g -C "$PROJECT_ROOT" branch --set-upstream-to="origin/$FAKE_UPSTREAM"
    old_unit
    cat > "$PROJECT_ROOT/.env" <<ENV
DATABASE_NAME=digitoolkit
DATABASE_USER=dtkadmin
DATABASE_PASSWORD=secret
HOST_IP=captua.local
DTK_DATA_DIR=$CAPTUA_TEST_ROOT/var/lib/dtk
DTK_LOG_DIR=$CAPTUA_TEST_ROOT/var/log/dtk
# DTK_LOG_LEVEL=INFO
PROJECTS_ROOT=$CAPTUA_TEST_ROOT/var/lib/dtk/projects
DTK_EXPORTS_DIR=$CAPTUA_TEST_ROOT/var/lib/dtk/exports
DTK_OFFSITE_BWLIMIT=750k
ENV
    chmod 0600 "$PROJECT_ROOT/.env"
    [ -z "${FAKE_SETUP:-}" ] || eval "$FAKE_SETUP"
    : > "$CASE_DIR/log"
    if [ -n "${RUN_TTY_ANSWER:-}" ]; then
        run_tty "$RUN_TTY_ANSWER" "${RUN_SCRIPT:-$PROJECT_ROOT/scripts/update.sh}" "$@"
    else
        run_again "${RUN_SCRIPT:-$PROJECT_ROOT/scripts/update.sh}" "$@"
    fi
}
run_again() {
    local script="$1"; shift
    OUT="$(PATH="$FAKEBIN:$PATH" SUDO_USER="$(whoami)" CAPTUA_UPDATE_HEALTH_TIMEOUT=0 \
        bash "$script" "$@" 2>&1 </dev/null)"
    RC=$?
    echo "$OUT" >> "$CASE_DIR/out"
    follow_checkout
}
# follow_checkout: PROJECT_ROOT is the checkout where it is now.
follow_checkout() {
    if [ -d "$NEW_CO" ]; then PROJECT_ROOT="$NEW_CO"; fi
}

# run_tty <answer> <script> [args...]: run the script on a terminal, answering
# its internet prompt; replaces OUT and RC.
run_tty() {
    local answer="$1" script="$2"; shift 2
    OUT="$(PATH="$FAKEBIN:$PATH" SUDO_USER="$(whoami)" CAPTUA_UPDATE_HEALTH_TIMEOUT=0 python3 -c '
import os, pty, sys, select
answer = sys.argv[1].encode()
pid, fd = pty.fork()
if pid == 0:
    os.execvp("bash", ["bash"] + sys.argv[2:])
out, sent = b"", False
while True:
    try:
        r, _, _ = select.select([fd], [], [], 60)
        if not r:
            break
        data = os.read(fd, 4096)
    except OSError:
        break
    if not data:
        break
    out += data
    if not sent and b"Continue anyway?" in out:
        os.write(fd, answer + b"\n"); sent = True
_, status = os.waitpid(pid, 0)
sys.stdout.write(out.decode("utf-8", "replace").replace("\r", ""))
sys.exit(os.waitstatus_to_exitcode(status) if hasattr(os, "waitstatus_to_exitcode") else status >> 8)
' "$answer" "$script" "$@" 2>&1)"
    RC=$?
    echo "$OUT" >> "$CASE_DIR/out"
    follow_checkout
}
R_() { printf '%s' "$CAPTUA_TEST_ROOT$1"; }
has()     { case "$OUT" in *"$1"*) ok "says: $1" ;; *) fail "does not say: $1 (output in $CASE_DIR/out)" ;; esac; }
hasnt()   { case "$OUT" in *"$1"*) fail "says: $1" ;; *) ok "does not say: $1" ;; esac; }
eq()      { if [ "$1" = "$2" ]; then ok "$3"; else fail "$3: got '$1', expected '$2'"; fi; }
exists()  { if [ -e "$(R_ "$1")" ] || [ -L "$(R_ "$1")" ]; then ok "$1 exists"; else fail "$1 does not exist"; fi; }
absent()  { if [ -e "$(R_ "$1")" ] || [ -L "$(R_ "$1")" ]; then fail "$1 exists"; else ok "$1 is absent"; fi; }
logged()  { if grep -qF -- "$1" "$CASE_DIR/log" 2>/dev/null; then ok "ran: $1"; else fail "did not run: $1"; fi; }
unlogged(){ if grep -qF -- "$1" "$CASE_DIR/log" 2>/dev/null; then fail "ran: $1"; else ok "did not run: $1"; fi; }
line_of() { grep -n -F -- "$1" "$CASE_DIR/log" | head -n 1 | cut -d: -f1; }
before()  {
    local a b; a="$(line_of "$1")"; b="$(line_of "$2")"
    if [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]; then ok "$1 before $2"; else fail "$1 (line ${a:-none}) not before $2 (line ${b:-none})"; fi
}
record() { cat "$(R_ /var/lib/captua-rename)" 2>/dev/null; }
row_is() { eq "$(record | sed -n "s/^row $1 //p")" "$2" "the record's $1 row is $2"; }
enabled() { if [ -f "$CASE_DIR/sys/enabled_$1" ]; then ok "$1 is enabled"; else fail "$1 is not enabled"; fi; }
not_enabled() { if [ -f "$CASE_DIR/sys/enabled_$1" ]; then fail "$1 is enabled"; else ok "$1 is not enabled"; fi; }
head_is() { eq "$(git -C "$PROJECT_ROOT" rev-parse HEAD)" "$1" "checkout is on $2"; }

# renamed: everything a finished phase leaves, and the install after it.
renamed() {
    local R="$CAPTUA_TEST_ROOT"
    absent /var/lib/dtk; absent /var/log/dtk; absent /etc/dtk
    eq "$(cat "$R/var/lib/captua/db/postgres/PG_VERSION" 2>/dev/null)" "16 original" "the database's data moved with /var/lib (not a new cluster)"
    eq "$(cat "$R/var/lib/captua/projects/p1/img.tif" 2>/dev/null)" master "the projects moved"
    eq "$(cat "$R/var/log/captua/capture.log" 2>/dev/null)" capture "the logs moved"
    exists /etc/captua/hostname-switch
    unlogged "empty cluster"
    eq "$(grep -c '^DTK_' "$PROJECT_ROOT/.env")" 0 "no DTK_ key in .env"
    eq "$(sed -n 's/^CAPTUA_DATA_DIR=//p' "$PROJECT_ROOT/.env")" "$R/var/lib/captua" ".env: CAPTUA_DATA_DIR names /var/lib/captua"
    eq "$(sed -n 's/^PROJECTS_ROOT=//p' "$PROJECT_ROOT/.env")" "$R/var/lib/captua/projects" ".env: PROJECTS_ROOT names /var/lib/captua/projects"
    eq "$(sed -n 's/^CAPTUA_OFFSITE_BWLIMIT=//p' "$PROJECT_ROOT/.env")" 750k ".env: CAPTUA_OFFSITE_BWLIMIT keeps its value"
    eq "$(sed -n 's/^DATABASE_USER=//p' "$PROJECT_ROOT/.env")" captua ".env: DATABASE_USER is captua"
    eq "$(stat -c %a "$PROJECT_ROOT/.env" 2>/dev/null || stat -f %Lp "$PROJECT_ROOT/.env")" 600 ".env keeps mode 600"
    eq "$(sed -n 's/^CAPTUA_RCLONE_CONFIG=//p' "$R/var/lib/captua/offsite.env")" "$R/var/lib/captua/rclone.conf" "offsite.env rewritten"
    eq "$(stat -c %a "$R/var/lib/captua/offsite.env" 2>/dev/null || stat -f %Lp "$R/var/lib/captua/offsite.env")" 640 "offsite.env keeps its mode"
    eq "$(tr '\n' ' ' < "$CASE_DIR/docker/roles")" "captua " "the database's only role is captua (renamed, the temporary one dropped)"
    if [ -d "$CASE_DIR/docker/dtk" ]; then fail "containers of the dtk project remain"; else ok "no container of the dtk project"; fi
    eq "$(cat "$CASE_DIR/docker/tag_dtk-frontend_latest" 2>/dev/null)" "$OLD_IMG" "dtk-frontend:latest is kept"
    exists /etc/systemd/system/captua.service; absent /etc/systemd/system/dtk.service
    exists /etc/systemd/system/captua-secrets.service; absent /etc/systemd/system/dtk-secrets.service
    exists /etc/systemd/system/captua-mdns-alias.service; absent /etc/systemd/system/dtk-mdns-alias.service
    absent /etc/systemd/system/dtk.service.d
    exists /etc/systemd/system/captua.service.d/unresolved.conf
    exists /etc/systemd/system/captua.service.d/update-page.conf
    eq "$(cat "$R/etc/systemd/system/captua.service.d/hostname.conf" 2>/dev/null)" "$(printf '[Service]\nExecStartPre=-%s/usr/local/sbin/captua-mdns-alias --finish' "$R")" "a drop-in of its own is copied under captua.service.d, its names rewritten"
    eq "$(sed -n 's/^WorkingDirectory=//p' "$R/etc/systemd/system/captua.service")" "$R/home/pi/captua" "captua.service runs from /home/pi/captua"
    eq "$(sed -n 's/^ExecStart=//p' "$R/etc/systemd/system/captua-secrets.service")" "$R/home/pi/captua/scripts/generate-secrets.sh" "captua-secrets.service runs the script in /home/pi/captua"
    absent /home/pi/dtk
    if [ -L "$R/home/pi/dtk" ]; then fail "a link is left at /home/pi/dtk"; else ok "no link at /home/pi/dtk"; fi
    eq "$(git -C "$R/home/pi/captua" config --global --get-all safe.directory)" "$R/home/pi/captua" "safe.directory names the new path"
    if grep -rlF "$R/home/pi/dtk" "$R/etc" "$R/usr/local" "$R/home/.bash_profile" 2>/dev/null | grep . >/dev/null; then
        fail "an installed file still names the old checkout: $(grep -rlF "$R/home/pi/dtk" "$R/etc" "$R/usr/local" "$R/home/.bash_profile" | tr '\n' ' ')"
    else
        ok "no installed file names the old checkout"
    fi
    enabled captua; enabled captua-secrets; enabled captua-mdns-alias
    not_enabled dtk; not_enabled dtk-secrets; not_enabled dtk-mdns-alias
    exists /usr/local/bin/captua-system-helper; absent /usr/local/bin/dtk-system-helper
    exists /etc/sudoers.d/captua-system-helper; absent /etc/sudoers.d/dtk-system-helper
    exists /usr/local/share/captua-update-page/index.html; absent /usr/local/share/dtk-update-page
    absent /usr/local/sbin/dtk-mdns-alias; absent /usr/local/sbin/dtk-thd-sync; absent /usr/local/sbin/dtk-thd-enqueue
    eq "$(sed -n 2p "$R/usr/local/sbin/captua-thd-enqueue" 2>/dev/null)" "systemd-run $R/usr/local/sbin/captua-thd-sync \"\$1\"" "captua-thd-enqueue names captua-thd-sync"
    eq "$(stat -c %a "$R/usr/local/sbin/captua-thd-sync" 2>/dev/null || stat -f %Lp "$R/usr/local/sbin/captua-thd-sync")" 755 "an installed file keeps its mode"
    exists /etc/NetworkManager/dispatcher.d/90-captua-mdns-alias; absent /etc/NetworkManager/dispatcher.d/90-dtk-mdns-alias
    eq "$(sed -n 2p "$R/etc/NetworkManager/dispatcher.d/90-captua-mdns-alias")" "systemctl restart captua-mdns-alias.service" "the dispatcher restarts captua-mdns-alias"
    exists /etc/udev/rules.d/61-captua-triggerhappy.rules; absent /etc/udev/rules.d/61-dtk-triggerhappy.rules
    exists /etc/triggerhappy/triggers.d/captua-vt-escape.conf; absent /etc/triggerhappy/triggers.d/dtk-vt-escape.conf
    exists /etc/chromium/policies/managed/captua-no-translate.json; absent /etc/chromium/policies/managed/dtk-no-translate.json
    exists /etc/chromium/policies/managed/captua-no-password-manager.json
    exists /etc/systemd/journald.conf.d/captua.conf; absent /etc/systemd/journald.conf.d/dtk.conf
    if grep -qF "! -f $R/boot/firmware/captua-no-kiosk ]]" "$R/home/.bash_profile"; then ok "the kiosk's login block checks captua-no-kiosk"; else fail "the kiosk's login block: $(cat "$R/home/.bash_profile")"; fi
    if grep -qxF "    exec $R/home/pi/captua/scripts/start-kiosk.sh" "$R/home/.bash_profile"; then ok "the kiosk starts from /home/pi/captua"; else fail "the kiosk's start line: $(grep exec "$R/home/.bash_profile")"; fi
    if grep -qF "$R/usr/local/sbin/captua-thd-sync" "$R/etc/systemd/system/triggerhappy.service.d/run-as-root.conf"; then ok "triggerhappy's drop-in names captua-thd-sync"; else fail "triggerhappy's drop-in still names the old file"; fi
    exists /boot/firmware/captua-no-kiosk; absent /boot/firmware/dtk-no-kiosk
    [ -n "${RENAME_KEEP_ORIGIN:-}" ] || eq "$(git -C "$PROJECT_ROOT" config --get remote.origin.url)" https://github.com/UCSB-AMPLab/captua.git "origin is the captua repository"
    absent /run/dtk-update-page.wanted
    eq "$(grep -c "|$R/var/lib/dtk/" "$CASE_DIR/docker/paths")" 0 "no stored path begins with /var/lib/dtk/"
    eq "$(grep -c "|$R/var/lib/captua/" "$CASE_DIR/docker/paths")" 5 "five stored paths begin with /var/lib/captua/"
    if grep -qxF "record_images|file_path|/media/other/y.tif" "$CASE_DIR/docker/paths"; then ok "a path under another root is left"; else fail "a path under another root changed"; fi
    if grep -qxF "record_images|file_path|$R/var/lib/captua/mounts/sda1/dtk-projects/p2/x.tif" "$CASE_DIR/docker/paths"; then ok "a drive's path follows"; else fail "a drive's path did not follow"; fi
    eq "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["projects_root"])' "$R/var/lib/captua/storage-override.json" 2>/dev/null)" "$R/var/lib/captua/mounts/sda1/dtk-projects" "storage-override.json names the new mount point"
    eq "$(stat -c %a "$R/var/lib/captua/storage-override.json" 2>/dev/null || stat -f %Lp "$R/var/lib/captua/storage-override.json")" 640 "storage-override.json keeps its mode"
    if [ -z "${RENAME_NO_CARD_TABLE:-}" ]; then
        eq "$(record | sed -n 's/^paths //p')" "record_images.file_path=2,record_images.thumbnail_path=1,colour_card_shots.file_path=1,colour_card_shots.preview_path=1" "the record keeps the counts"
    fi
    for r in service docker checkout environment state volatile settings database paths systemd files kiosk boot origin finish; do row_is "$r" done; done
    eq "$(record | sed -n 's/^from //p')" "$SHA_A" "the record names the version before"
    eq "$(record | sed -n 's/^role //p')" dtkadmin "the record names the old role"
    [ -n "${RENAME_KEEP_ORIGIN:-}" ] || eq "$(record | sed -n 's/^origin //p')" https://github.com/UCSB-AMPLab/digitization-toolkit-software.git "the record names the old origin"
    eq "$(record | sed -n 's/^enabled //p')" "dtk-mdns-alias.service,dtk-secrets.service,dtk.service" "the record names the units that were enabled"
    if record | grep -qxF "file $R/var/lib/dtk"; then ok "the record lists what it found"; else fail "the record does not list /var/lib/dtk"; fi
    eq "$(stat -c %a "$R/var/lib/captua-rename" 2>/dev/null || stat -f %Lp "$R/var/lib/captua-rename")" 600 "the record is mode 600"
}
# installed: the update after the phase finished, under the new names.
installed() {
    eq "$RC" 0 "the update succeeds"
    has "Update complete!"
    head_is "$SHA_B" B
    eq "$(tail -n 1 "$CASE_DIR/sys/started")" B "B was started"
    eq "$(tail -n 1 "$CASE_DIR/sys/started_units")" "captua $CAPTUA_TEST_ROOT/home/pi/captua" "as captua.service, from /home/pi/captua"
    unlogged "backend started on a stale environment"
    if [ -f "$CASE_DIR/sys/active_captua" ]; then ok "captua is active"; else fail "captua is not active"; fi
    eq "$(cat "$CAPTUA_TEST_ROOT/var/lib/captua/backups/last-deployed-SHA")" "$SHA_B" "last-deployed-SHA (under /var/lib/captua) names B"
    eq "$(sed -n 's/^image: //p' "$CAPTUA_TEST_ROOT/var/lib/captua/backups/last-deployed-frontend")" "$NEW_IMG" "last-deployed-frontend names the new image"
    eq "$(cat "$CASE_DIR/docker/captua/frontend" 2>/dev/null)" "$NEW_IMG" "the frontend runs captua-frontend's new build"
    eq "$(cat "$CASE_DIR/db_state" 2>/dev/null)" migrated "the database was migrated"
    eq "$(ls "$CAPTUA_TEST_ROOT"/var/lib/captua/backups/pre-update-*.for-"$SHA_A".sql.gz 2>/dev/null | wc -l | tr -d ' ')" "${INSTALLED_DUMPS:-1}" "${INSTALLED_DUMPS:-one} dump(s), under /var/lib/captua, bound to A"
    absent /etc/captua/unresolved-deployment
    eq "$(record | sed -n 's/^install //p')" done "the record's install line is done"
    has "This update moved the unit to the captua names"
}

# rollback-rename.test.sh sources this file for its fixture and its
# helpers, and its cases start here.
if [ -n "${RENAME_FIXTURE_ONLY:-}" ]; then return 0; fi

echo "── A clean phase, handed over by 0.3.2's update.sh ──"
run_case "clean phase" --yes
installed
renamed
has "The new version's update.sh has taken over this update"
has "Moving this unit to the captua names"
before "systemctl stop dtk.service" "docker compose -p dtk down"
before "docker compose -p dtk down" "psql -U dtkadmin SELECT rolname FROM pg_authid"
before "psql -U dtkadmin SELECT rolname FROM pg_authid WHERE oid = 10" "psql -U captua_rename_tmp ALTER ROLE \"dtkadmin\" RENAME TO \"captua\""
before "ALTER ROLE" "psql -U captua DROP ROLE captua_rename_tmp"
logged "systemctl disable dtk.service"
logged "systemctl disable dtk-secrets.service"
logged "install-system-helper.sh"
logged "git fetch"
CLEAN_DIR="$CASE_DIR"

echo "── Both locks are held, old then new, through the hand-over ──"
eq "$(grep '^pixi install' "$CLEAN_DIR/log" | head -n 1 | sed 's/.* old-lock=//')" "held new-lock=held" "while B installs, both locks are held"

echo "── An update after the phase is an ordinary one ──"
g -C "$PROJECT_ROOT" branch --set-upstream-to=origin/later
: > "$CASE_DIR/log"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 0 "the update to C succeeds"
head_is "$SHA_C" C
eq "$(tail -n 1 "$CASE_DIR/sys/started")" C "C was started"
hasnt "Moving this unit to the captua names"
has "you can roll back with"
eq "$(record | sed -n 's/^install //p')" done "the record is left as it was"

echo "── A resume after a kill at each row ──"
for row in service docker checkout environment state volatile settings database paths systemd files kiosk boot origin finish; do
    CAPTUA_RENAME_KILL_AT="rename:$row" run_case "killed at $row" --yes
    eq "$RC" 137 "killed at $row (SIGKILL)"
    row_is "$row" started
    head_is "$SHA_B" "B (the checkout is not moved back)"
    if [ -f "$CASE_DIR/sys/active_dtk" ] || [ -f "$CASE_DIR/sys/active_captua" ]; then fail "a service is active"; else ok "nothing is active"; fi
    : > "$CASE_DIR/log"
    run_again "$PROJECT_ROOT/scripts/update.sh" --yes
    has "Moving this unit to the captua names, from the record"
    installed
    renamed
done

echo "── A row that fails stops the phase; the next run goes on from it ──"
FAKE_DOWN_KEEPS=dtk run_case "the docker row fails" --yes
eq "$RC" 1 "failed"
has "The containers of the dtk compose project could not all be removed"
has "THE MOVE TO THE CAPTUA NAMES STOPPED (row: docker)"
has "The next run goes on from the docker row"
row_is service done
row_is docker started
head_is "$SHA_B" "B (not moved back)"
exists /var/lib/dtk
: > "$CASE_DIR/log"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
installed
renamed

echo "── The role rename's retry ──"
for point in role:created role:renamed; do
    CAPTUA_RENAME_KILL_AT="$point" run_case "killed at $point" --yes
    eq "$RC" 137 "killed at $point"
    row_is database started
    case "$point" in
        role:created) eq "$(tr '\n' ' ' < "$CASE_DIR/docker/roles")" "dtkadmin captua_rename_tmp " "the temporary superuser exists, the role is not renamed" ;;
        role:renamed) eq "$(tr '\n' ' ' < "$CASE_DIR/docker/roles")" "captua captua_rename_tmp " "the role is renamed, the temporary superuser not dropped" ;;
    esac
    : > "$CASE_DIR/log"
    run_again "$PROJECT_ROOT/scripts/update.sh" --yes
    logged "SELECT rolname FROM pg_authid WHERE oid = 10"
    installed
    renamed
done

echo "── A mixed state refuses, naming the row, with nothing changed ──"
mixed_case() {   # mixed_case <row> <setup> <what the refusal names>
    FAKE_SETUP="$2" run_case "mixed $1" --yes
    eq "$RC" 1 "refused"
    has "cannot go on at its $1 row"
    has "$3"
    absent /var/lib/captua-rename
    head_is "$SHA_A" "A (put back: nothing had changed)"
    has "The service was not restarted and is still serving the previous"
    exists /var/lib/dtk
    if [ -f "$CASE_DIR/sys/active_dtk" ]; then ok "dtk is still active"; else fail "dtk is not active"; fi
    eq "$(cat "$CASE_DIR/docker/roles")" dtkadmin "the role is untouched"
    eq "$(grep -c '^DTK_' "$PROJECT_ROOT/.env")" 4 ".env is untouched"
    exists /etc/systemd/system/dtk.service
}
mixed_case docker 'mkdir -p "$CASE_DIR/docker/captua"; touch "$CASE_DIR/docker/captua/ctr"' "containers of both the dtk and the captua compose projects exist"
mixed_case state 'mkdir -p "$CAPTUA_TEST_ROOT/var/lib/captua"' "root/var/lib/dtk and "
mixed_case systemd 'cp "$CAPTUA_TEST_ROOT/etc/systemd/system/dtk.service" "$CAPTUA_TEST_ROOT/etc/systemd/system/captua.service"' "captua.service exist"
mixed_case files 'cp "$CAPTUA_TEST_ROOT/usr/local/bin/dtk-system-helper" "$CAPTUA_TEST_ROOT/usr/local/bin/captua-system-helper"' "captua-system-helper exist"
mixed_case boot ': > "$CAPTUA_TEST_ROOT/boot/firmware/captua-no-kiosk"' "captua-no-kiosk exist"
# Without /var/lib/dtk there is no record of the deployed version either: a
# direct run refuses on that first, before the phase.
FAKE_UNIT_AT="$SHA_B" FAKE_SETUP='rm -rf "$CAPTUA_TEST_ROOT/var/lib/dtk"' run_case "mixed state: neither" --no-pull --yes
eq "$RC" 1 "refused"
has "There is no record of which version this unit is running"
absent /var/lib/captua-rename

echo "── A setting under both names ──"
FAKE_SETUP='echo "DTK_LOG_LEVEL=INFO" >> "$PROJECT_ROOT/.env"; echo "CAPTUA_LOG_LEVEL=INFO" >> "$PROJECT_ROOT/.env"; echo "CAPTUA_DATA_DIR=$CAPTUA_TEST_ROOT/var/lib/captua" >> "$PROJECT_ROOT/.env"' \
    run_case "both keys, equal values" --yes
installed
eq "$(grep -c '^[A-Z_]*_LOG_LEVEL=' "$PROJECT_ROOT/.env")" 1 "one LOG_LEVEL setting is left"
eq "$(sed -n 's/^CAPTUA_LOG_LEVEL=//p' "$PROJECT_ROOT/.env")" INFO "it is CAPTUA_LOG_LEVEL=INFO"
eq "$(grep -c '^[A-Z_]*_DATA_DIR=' "$PROJECT_ROOT/.env")" 1 "one DATA_DIR line is left (equal once the old path is rewritten)"
FAKE_SETUP='echo "DTK_LOG_LEVEL=INFO" >> "$PROJECT_ROOT/.env"; echo "CAPTUA_LOG_LEVEL=DEBUG" >> "$PROJECT_ROOT/.env"' \
    run_case "both keys, different values" --yes
eq "$RC" 1 "refused"
has "cannot go on at its settings row"
has "CAPTUA_LOG_LEVEL (in $PROJECT_ROOT/.env: DTK_LOG_LEVEL and CAPTUA_LOG_LEVEL differ)"
has "delete one of the two lines by hand"
absent /var/lib/captua-rename
exists /var/lib/dtk
eq "$(sed -n 's/^DTK_LOG_LEVEL=//p' "$PROJECT_ROOT/.env")" INFO ".env is untouched"
FAKE_SETUP='echo "CAPTUA_OFFSITE_REMOTE=b2:other" >> "$CAPTUA_TEST_ROOT/var/lib/dtk/offsite.env"' \
    run_case "both keys in offsite.env, different values" --yes
eq "$RC" 1 "refused"
has "CAPTUA_OFFSITE_REMOTE (in $CASE_DIR/root/var/lib/dtk/offsite.env"
exists /var/lib/dtk

echo "── Offline: the rebuild of the environment needs the network ──"
for how in --offline unreachable; do
    if [ "$how" = --offline ]; then
        FAKE_UNIT_AT="$SHA_B" run_case "offline, $how" --no-pull --offline --yes
    else
        FAKE_UNIT_AT="$SHA_B" FAKE_SETUP='g -C "$PROJECT_ROOT" remote set-url origin "$WORK/nonexistent"' \
            run_case "offline, $how" --no-pull --yes
    fi
    eq "$RC" 1 "refused"
    has "needs the internet"
    absent /var/lib/captua-rename
    exists /home/pi/dtk
    exists /var/lib/dtk
    if [ -f "$CASE_DIR/sys/active_dtk" ]; then ok "dtk is still active"; else fail "dtk is not active"; fi
done
echo "── An origin that is not the old GitHub URL is left as it is ──"
FAKE_UNIT_AT="$SHA_B" FAKE_SETUP='g -C "$PROJECT_ROOT" remote set-url origin "$UP/super"' run_case "another origin" --no-pull --yes
installed
RENAME_KEEP_ORIGIN=1 renamed
eq "$(git -C "$PROJECT_ROOT" config --get remote.origin.url)" "$UP/super" "the origin is left as it is"
has "origin left as it is"

echo "── Refused before the phase: a crossing record, a rollback across the merge ──"
FAKE_UNIT_AT="$SHA_B" FAKE_SETUP='printf "captua-crossing 6\nstep crossed\n" > "$CAPTUA_TEST_ROOT/etc/dtk/crossing"; chmod 600 "$CAPTUA_TEST_ROOT/etc/dtk/crossing"' \
    run_case "crossing record" --no-pull --yes
eq "$RC" 1 "refused"
has "This unit takes 0.3.1 first"
absent /var/lib/captua-rename
exists /var/lib/dtk
if [ -f "$CASE_DIR/sys/active_dtk" ]; then ok "dtk is still active"; else fail "dtk is not active"; fi
FAKE_UNIT_AT="$SHA_B" FAKE_SETUP='printf "captua-rollback-across-merge 1\nstep restoring\n" > "$CAPTUA_TEST_ROOT/etc/dtk/rollback-across-merge"' \
    run_case "rollback across the merge not done" --no-pull --yes
eq "$RC" 1 "refused"
has "a rollback across the merge that has not finished"
absent /var/lib/captua-rename
exists /var/lib/dtk
FAKE_UNIT_AT="$SHA_B" FAKE_SETUP='printf "kind: started-failed\n" > "$CAPTUA_TEST_ROOT/var/lib/dtk/backups/unresolved-deployment"' \
    run_case "an unresolved update under the old names" --no-pull --yes
eq "$RC" 1 "refused"
has "an earlier update was left unresolved"
absent /var/lib/captua-rename

echo "── Locks: either one held by another run refuses ──"
for which in dtk-update.lock captua-update.lock; do
    FAKE_UNIT_AT="$SHA_B" FAKE_SETUP="perl -e 'use Fcntl qw(:flock); open(my \$f, \">>\", \$ARGV[0]) or die; flock(\$f, LOCK_EX) or die; sleep 30' \"\$CAPTUA_TEST_ROOT/run/$which\" & LOCKER=\$!; perl -e 'select(undef,undef,undef,0.3)'" \
        run_case "held: $which" --no-pull --yes
    kill "$LOCKER" 2>/dev/null; wait "$LOCKER" 2>/dev/null
    eq "$RC" 1 "refused"
    has "Another update or rollback is running"
    absent /var/lib/captua-rename
done

echo "── A failure after the phase: the code stays, the next run installs again ──"
CAPTUA_UPDATE_FAIL_AT=build run_case "failure at the build" --yes
eq "$RC" 1 "failed"
has "THE UPDATE AFTER THE MOVE TO THE CAPTUA NAMES FAILED (step: installing)"
head_is "$SHA_B" "B (not moved back)"
exists /etc/captua/unresolved-deployment
if [ -f "$CASE_DIR/sys/active_captua" ] || [ -f "$CASE_DIR/sys/active_dtk" ]; then fail "a service is active"; else ok "nothing is active"; fi
eq "$(record | sed -n 's/^install //p')" installing "the record's install line is installing"
: > "$CASE_DIR/log"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
unlogged "docker compose -p dtk down"
installed
CAPTUA_UPDATE_FAIL_AT=migrate run_case "failure after the migration" --yes
eq "$RC" 1 "failed"
eq "$(record | sed -n 's/^install //p')" migrating "the record's install line is migrating"
if record | grep -q "^dump $CASE_DIR/root/var/lib/captua/backups/pre-update-"; then ok "the record names the dump"; else fail "the record names no dump"; fi
: > "$CASE_DIR/log"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 1 "the next run refuses"
has "recorded as deployed (step: migrating)"
head_is "$SHA_B" B


echo "── Round 1: the boot guard comes before captua is enabled ──"
CAPTUA_RENAME_KILL_AT=finish:between run_case "killed inside finish" --yes
eq "$RC" 137 "killed inside finish"
if [ -f "$CASE_DIR/sys/enabled_captua" ] && [ ! -e "$CAPTUA_TEST_ROOT/etc/captua/unresolved-deployment" ]; then
    fail "captua is enabled with no start flag: it starts on a reboot"
else
    ok "nothing starts captua on a reboot"
fi

echo "── Round 1: Docker unavailable at the docker row ──"
FAKE_DOCKER_DOWN_ON_STOP=1 run_case "docker unavailable" --yes
eq "$RC" 1 "failed"
has "Docker does not answer"
if [ "$(record | sed -n 's/^row docker //p')" != done ]; then ok "the docker row is not done"; else fail "the docker row is done"; fi
row_is state pending
exists /var/lib/dtk
absent /var/lib/captua

echo "── Round 1: a begun record arms the rename recovery at once ──"
CAPTUA_RENAME_KILL_AT=state:first run_case "partly renamed, then the record write fails" --yes
eq "$RC" 137 "killed after the state row's first rename"
exists /etc/captua; exists /var/lib/dtk
g -C "$PROJECT_ROOT" reset --hard "$SHA_A"
: > "$CASE_DIR/log"
CAPTUA_TEST_FSYNC_FAIL="row state started" run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 1 "failed"
head_is "$SHA_B" "B (0.3.2's code is not put back over a half-renamed unit)"
has "THE MOVE TO THE CAPTUA NAMES STOPPED (row: state)"

echo "── Round 1: a row is durable before it is recorded done ──"
CAPTUA_TEST_DURABLE_LOG="$WORK/durable-sync" run_case "sync before done" --yes
eq "$RC" 0 "the update succeeds"
eq "$(awk -v r="durable write $CAPTUA_TEST_ROOT/var/lib/captua-rename" 'prev == "sync" && $0 == r { n++ } { prev = $0 } END { print n + 0 }' "$WORK/durable-sync")" 15 "each of the 15 rows is synced before the record says done"

echo "── Round 1: the exit text says what was verified ──"
# A failure in the service row is before any row that starting the previous
# version cannot undo: its code is put back, its units are enabled and
# started as they were, and the record starts again from the beginning.
service_row_failure() {
    eq "$RC" 1 "failed"
    head_is "$SHA_A" "A (put back)"
    row_is service pending
    enabled dtk; enabled dtk-secrets
    exists /var/lib/dtk; exists /home/pi/dtk
    hasnt "THE MOVE TO THE CAPTUA NAMES STOPPED"
}
FAKE_STOP_FAILS=dtk run_case "the stop fails" --yes
service_row_failure
has "The backend did not stop"
FAKE_DISABLE_FAILS=dtk run_case "the disable fails" --yes
service_row_failure
has "Could not disable dtk.service"
has "The unit runs the previous version again"

echo "── Round 1: a direct run refuses before the phase ──"
direct_refusal() {   # direct_refusal <name> <setup> <what it says> [args]
    local name="$1" setup="$2" says="$3"; shift 3
    FAKE_UNIT_AT="$SHA_B" FAKE_SETUP="$setup" run_case "$name" "$@"
    eq "$RC" 1 "refused"
    has "$says"
    absent /var/lib/captua-rename
    exists /var/lib/dtk
    if [ -f "$CASE_DIR/sys/active_dtk" ]; then ok "dtk is still active"; else fail "dtk is not active"; fi
    eq "$(cat "$CASE_DIR/docker/roles")" dtkadmin "the role is untouched"
}
direct_refusal "--no-pull, a modified tracked file" 'echo edit >> "$PROJECT_ROOT/VERSION"' "the checkout has modified tracked files" --no-pull --yes
direct_refusal "--no-pull, no deployed record" 'rm -f "$CAPTUA_TEST_ROOT/var/lib/dtk/backups/last-deployed-SHA"' "There is no record of which version this unit is running" --no-pull --yes
direct_refusal "--no-pull, not a descendant" 'echo "$SHA_C" > "$CAPTUA_TEST_ROOT/var/lib/dtk/backups/last-deployed-SHA"' "does not descend from the version" --no-pull --yes
direct_refusal "pull, remote unreachable" 'g -C "$PROJECT_ROOT" remote set-url origin "$WORK/nonexistent"' "Could not reach the remote" --yes

echo "── Round 1: DATABASE_USER as .env gives it ──"
# set_dbuser <line>: the .env's DATABASE_USER line replaced by <line>.
set_dbuser() {
    python3 -c 'import sys
p, line = sys.argv[1], sys.argv[2]
t = open(p).read().replace("DATABASE_USER=dtkadmin\n", line + "\n")
open(p, "w").write(t)' "$PROJECT_ROOT/.env" "$1"
}
for FORM in 'DATABASE_USER="dtkadmin"' "export DATABASE_USER='dtkadmin'"; do
    # (No "=" in a case's name: the fake sudo reads a word with one as a setting.)
    FAKE_SETUP='set_dbuser "$FORM"' run_case "DATABASE_USER as ${FORM//=/ set to }" --yes
    installed
done
FAKE_SETUP='set_dbuser DATABASE_USER=someone' run_case "DATABASE_USER names another role" --yes
eq "$RC" 1 "refused"
has "DATABASE_USER"
absent /var/lib/captua-rename
exists /var/lib/dtk

echo "── Round 1: both names, values compared as .env gives them ──"
FAKE_SETUP='printf "%s\n" "DTK_LOG_LEVEL=\"INFO\"" "CAPTUA_LOG_LEVEL=INFO" "export DTK_TH_CMD='"'"'th'"'"'" "CAPTUA_TH_CMD=\"th\"" >> "$PROJECT_ROOT/.env"' \
    run_case "both keys, quoted and exported" --yes
installed
eq "$(grep -c '^[a-z ]*[A-Z_]*_LOG_LEVEL=' "$PROJECT_ROOT/.env")" 1 "one LOG_LEVEL setting is left"
eq "$(grep -c '_TH_CMD=' "$PROJECT_ROOT/.env")" 1 "one TH_CMD setting is left"
FAKE_SETUP='printf "%s\n" "DTK_LOG_LEVEL=INF\"O\"" "CAPTUA_LOG_LEVEL=INFO" >> "$PROJECT_ROOT/.env"' \
    run_case "both keys, a value the simple parsing does not read" --yes
eq "$RC" 1 "refused"
has "CAPTUA_LOG_LEVEL"
absent /var/lib/captua-rename

echo "── Round 2: in a direct pull run the phase runs on the installed, clean checkout ──"
FAKE_UNIT_AT="$SHA_B" FAKE_SETUP='echo "# bind: dtk" >> "$PROJECT_ROOT/docker-compose.pi.yml"' run_case "direct pull, a modified compose file" --yes
installed
unlogged "empty cluster"
eq "$(cat "$CASE_DIR/docker/roles")" captua "the original cluster's role is renamed"
if ls "$CAPTUA_TEST_ROOT"/var/lib/captua/local-mods-*/checkout/files/docker-compose.pi.yml >/dev/null 2>&1; then
    ok "the modification was saved (and moved with /var/lib)"
else
    fail "the modified compose file was not saved under /var/lib/captua/local-mods-*"
fi
FAKE_UNIT_AT="$SHA_B" FAKE_UPSTREAM=newscript run_case "direct pull, a new update.sh" --yes
eq "$RC" 0 "the update succeeds"
head_is "$SHA_D" D
if grep -q "the phase runs in D's update.sh" "$CASE_DIR/log"; then ok "the phase runs in the fetched update.sh"; else fail "the phase did not run in D's update.sh"; fi
eq "$(grep -c '^  • service$' "$CASE_DIR/out")" 1 "the service row runs once"

echo "── Round 2: the finish row syncs before it enables captua ──"
run_case "sync before enable" --yes
n="$(line_of "systemctl enable captua.service")"
eq "$(sed -n "$((n - 1))p" "$CASE_DIR/log")" sync "the line before enabling captua is a sync"

echo "── Round 2: an orphan backend stops the service row ──"
FAKE_PGREP_STUCK=1 run_case "an orphan backend" --yes
service_row_failure
has "a uvicorn process"

echo "── Round 2: declining the internet prompt after the phase ──"
for mode in pull no-pull; do
    if [ "$mode" = no-pull ]; then set -- --no-pull; else set --; fi
    FAKE_UNIT_AT="$SHA_B" RUN_TTY_ANSWER=n run_case "decline, $mode" "$@"
    eq "$RC" 1 "aborted"
    has "Aborted by operator"
    hasnt "Putting the code back"
    hasnt "as they were"
    has "THE UPDATE AFTER THE MOVE TO THE CAPTUA NAMES FAILED"
    head_is "$SHA_B" "B (not moved back)"
done
set --

echo "── Round 3: the phase starts only on a clean checkout, whoever enters it ──"
HIDDEN='echo "# bind: dtk" >> "$PROJECT_ROOT/docker-compose.pi.yml"; g -C "$PROJECT_ROOT" update-index --assume-unchanged docker-compose.pi.yml'
for how in direct handover; do
    if [ "$how" = direct ]; then
        FAKE_UNIT_AT="$SHA_B" FAKE_SETUP="$HIDDEN" run_case "hidden modification, $how" --yes
    else
        FAKE_SETUP="$HIDDEN" run_case "hidden modification, $how" --yes
    fi
    eq "$RC" 1 "refused"
    has "docker-compose.pi.yml"
    has "assume-unchanged"
    absent /var/lib/captua-rename
    exists /var/lib/dtk
    unlogged "empty cluster"
done

echo "── Round 3: an unreadable unit stops the service row ──"
FAKE_SHOW_FAILS=dtk FAKE_PGREP_STUCK=1 run_case "dtk unreadable, a backend survives" --yes
service_row_failure

echo "── Round 3: the backups directory is checked before the phase ──"
FAKE_UNIT_AT="$SHA_B" FAKE_SETUP='mv "$CAPTUA_TEST_ROOT/var/lib/dtk/backups" "$CAPTUA_TEST_ROOT/elsewhere"; ln -s "$CAPTUA_TEST_ROOT/elsewhere" "$CAPTUA_TEST_ROOT/var/lib/dtk/backups"' \
    run_case "backups is a symbolic link" --no-pull --yes
eq "$RC" 1 "refused"
has "is a symbolic link"
absent /var/lib/captua-rename
exists /var/lib/dtk
if [ -f "$CASE_DIR/sys/active_dtk" ]; then ok "dtk is still active"; else fail "dtk is not active"; fi

echo "── R2b: the checkout's move ──"
CAPTUA_RENAME_KILL_AT=environment:removed run_case "killed with the environment removed" --yes
eq "$RC" 137 "killed with the environment removed"
exists /home/pi/captua; absent /home/pi/dtk
if [ -e "$NEW_CO/backend/.pixi/envs" ]; then fail "the old environment is still there"; else ok "the old environment is removed"; fi
if [ -f "$CASE_DIR/sys/enabled_captua" ] || [ -f "$CASE_DIR/sys/enabled_dtk" ]; then fail "a unit would start on a reboot"; else ok "nothing starts on a reboot"; fi
: > "$CASE_DIR/log"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
installed
renamed
FAKE_SETUP='mkdir -p "$NEW_CO"' run_case "mixed checkout: both" --yes
eq "$RC" 1 "refused"
has "cannot go on at its checkout row"
absent /var/lib/captua-rename
exists /home/pi/dtk
FAKE_UNIT_AT="$SHA_B" FAKE_SETUP='export CAPTUA_TEST_OTHER_FS="$OLD_CO"' run_case "checkout: a different filesystem" --no-pull --yes
unset CAPTUA_TEST_OTHER_FS
eq "$RC" 1 "refused"
has "not on the filesystem of"
absent /var/lib/captua-rename
exists /home/pi/dtk
CAPTUA_RENAME_KILL_AT=rename:checkout run_case "killed right after the move" --yes
eq "$RC" 137 "killed after the move"
exists /home/pi/captua; absent /home/pi/dtk
: > "$CASE_DIR/log"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
installed
renamed
FAKE_PIXI_FAIL=1 run_case "the rebuild fails" --yes
eq "$RC" 1 "failed"
has "THE MOVE TO THE CAPTUA NAMES STOPPED (row: environment)"
has "sudo $CAPTUA_TEST_ROOT/home/pi/captua/scripts/update.sh"
hasnt "sudo $CAPTUA_TEST_ROOT/home/pi/dtk/scripts/update.sh"
echo "── R2b: the re-exec's marker, refused for one reason at a time ──"
# A moved checkout with the checkout row done: every other check passes.
CAPTUA_RENAME_KILL_AT=environment:removed run_case "re-exec marker" --yes
row_is checkout done
absent /home/pi/dtk
for which in forged stale path; do
    CASE="re-exec marker, $which"
    : > "$CASE_DIR/log"
    case "$which" in
        forged) OUT="$(PATH="$FAKEBIN:$PATH" SUDO_USER="$(whoami)" CAPTUA_UPDATE_HANDOVER=1 CAPTUA_RENAME_REEXEC="$NEW_CO" CAPTUA_RENAME_REEXEC_PID=1 bash "$NEW_CO/scripts/update.sh" --yes 2>&1 </dev/null)"; RC=$? ;;
        stale)  OUT="$(PATH="$FAKEBIN:$PATH" SUDO_USER="$(whoami)" CAPTUA_UPDATE_HANDOVER=1 CAPTUA_RENAME_REEXEC="$NEW_CO" CAPTUA_RENAME_REEXEC_PID=999999 bash "$NEW_CO/scripts/update.sh" --yes 2>&1 </dev/null)"; RC=$? ;;
        path)   OUT="$(PATH="$FAKEBIN:$PATH" SUDO_USER="$(whoami)" CAPTUA_UPDATE_HANDOVER=1 CAPTUA_RENAME_REEXEC="$CASE_DIR/elsewhere" bash -c 'export CAPTUA_RENAME_REEXEC_PID=$$; exec bash "$1" --yes' _ "$NEW_CO/scripts/update.sh" 2>&1 </dev/null)"; RC=$? ;;
    esac
    eq "$RC" 1 "refused"
    has "not a re-exec of this update"
    case "$which" in
        forged|stale) has "the marker names process"; hasnt "the marker names the checkout" ;;
        path) has "the marker names the checkout"; hasnt "the marker names process" ;;
    esac
    row_is environment started
done

echo "── R2b round 1: what the environment needs beyond its lockfile ──"
# envfile <file>: the file in the rebuilt environment.
envfile() { printf '%s' "$PROJECT_ROOT/backend/.pixi/envs/default/lib/python3.11/site-packages/$1"; }
FAKE_ENV_GPHOTO2=source run_case "both provisioned" --yes
installed
if [ -f "$(envfile system-packages.pth)" ]; then ok "the camera link is in the rebuilt environment"; else fail "no camera link after the rebuild"; fi
eq "$(cat "$(envfile gphoto2-2.6.4.dist-info/WHEEL)")" "Tag: cp311-cp311-linux_aarch64" "gphoto2 is built from source again"
before "pixi run setup-camera-link" "systemctl start captua"
before "pixi run python -m pip install" "systemctl start captua"
run_case "the bench's environment" --yes
installed
if [ -f "$(envfile system-packages.pth)" ]; then ok "the camera link is restored"; else fail "no camera link after the rebuild"; fi
eq "$(cat "$(envfile gphoto2-2.6.4.dist-info/WHEEL)")" "Tag: cp311-cp311-manylinux_2_28_aarch64" "gphoto2 stays the lock's wheel"
unlogged "pixi run python -m pip install"
FAKE_ENV_PTH=0 run_case "neither provisioned" --yes
installed
if [ -e "$(envfile system-packages.pth)" ]; then fail "a camera link was added"; else ok "no camera link is added"; fi
unlogged "pixi run setup-camera-link"
unlogged "pixi run python -m pip install"
for what in camera gphoto2; do
    FAKE_ENV_GPHOTO2=source FAKE_PROVISION_FAIL="$what" run_case "provisioning fails: $what" --yes
    eq "$RC" 1 "failed"
    has "THE MOVE TO THE CAPTUA NAMES STOPPED (row: environment)"
    row_is environment started
    unlogged "systemctl start captua"
done
FAKE_ENV_GPHOTO2=source CAPTUA_RENAME_KILL_AT=environment:installed run_case "killed before the provisioning" --yes
eq "$RC" 137 "killed after the install"
: > "$CASE_DIR/log"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
installed
if [ -f "$(envfile system-packages.pth)" ]; then ok "the resume adds the camera link"; else fail "the resume did not add the camera link"; fi
eq "$(cat "$(envfile gphoto2-2.6.4.dist-info/WHEEL)")" "Tag: cp311-cp311-linux_aarch64" "the resume builds gphoto2 from source"

echo "── R2b round 1: a cut inside the safe.directory replacement ──"
CAPTUA_RENAME_KILL_AT=safe:between run_case "killed inside safe.directory" --yes
eq "$RC" 137 "killed inside the replacement"
: > "$CASE_DIR/log"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
installed
eq "$(git -C "$NEW_CO" config --global --get-all safe.directory)" "$NEW_CO" "safe.directory names the new path after the resume"

echo "── R2b round 1: a retry's disk check uses the recorded size ──"
FAKE_SETUP='dd if=/dev/zero of="$PROJECT_ROOT/backend/.pixi/envs/default/big" bs=1024 count=20480 2>/dev/null' \
    CAPTUA_RENAME_KILL_AT=environment:removed run_case "a partial environment on retry" --yes
eq "$RC" 137 "killed with the environment removed"
mkdir -p "$NEW_CO/backend/.pixi/envs/default"; echo partial > "$NEW_CO/backend/.pixi/envs/default/partial"
: > "$CASE_DIR/log"
CAPTUA_TEST_DF_AVAIL_KB=$((2097152 + 30720)) run_again "$PROJECT_ROOT/scripts/update.sh" --yes
eq "$RC" 1 "refused"
has "needs about"
row_is state pending

echo "── R2c: the stored paths ──"
run_case "paths row order" --yes
installed
renamed
before 'ALTER ROLE "dtkadmin" RENAME TO "captua"' "paths transaction as captua"
eq "$(grep -c "paths transaction" "$CASE_DIR/log")" 1 "the paths are rewritten in one transaction"
for point in paths:before inside rename:paths; do
    if [ "$point" = inside ]; then
        FAKE_KILL_IN_PATHS=1 run_case "killed inside the paths transaction" --yes
    else
        CAPTUA_RENAME_KILL_AT="$point" run_case "killed at $point" --yes
    fi
    eq "$RC" 137 "killed"
    row_is paths started
    : > "$CASE_DIR/log"
    run_again "$PROJECT_ROOT/scripts/update.sh" --yes
    installed
    renamed
done
FAKE_NO_CARD_TABLE=1 run_case "no colour_card_shots table" --yes
installed
eq "$(record | sed -n 's/^paths //p')" "record_images.file_path=2,record_images.thumbnail_path=1,colour_card_shots.file_path=skipped,colour_card_shots.preview_path=skipped" "the record says the table was skipped"
eq "$(grep -c "^colour_card_shots|.*|$CAPTUA_TEST_ROOT/var/lib/dtk/" "$CASE_DIR/docker/paths")" 2 "the shots' rows (no such table at this schema) are not touched"
FAKE_SETUP='rm -f "$CAPTUA_TEST_ROOT/var/lib/dtk/storage-override.json"' run_case "no storage override" --yes
installed
absent /var/lib/captua/storage-override.json
for j in project-rename.journal adopt-captures.journal volume-layout.journal volume-layout.sidecars; do
    FAKE_SETUP="echo '{}' > \"\$CAPTUA_TEST_ROOT/var/lib/dtk/$j\"" run_case "journal $j" --yes
    eq "$RC" 1 "refused"
    has "var/lib/dtk/$j exists"
    absent /var/lib/captua-rename
    exists /var/lib/dtk
    if [ -f "$CASE_DIR/sys/active_dtk" ]; then ok "dtk is still active"; else fail "dtk is not active"; fi
done
# The missing-records memo: no refusal. One naming manifests under the old
# data directory is removed by the paths row; one that names none is kept.
FAKE_SETUP='printf "{\"version\": 1, \"missing\": {\"3\": [\"c1\"]}, \"fingerprint\": [[\"%s\", 10, 1]]}" "$CAPTUA_TEST_ROOT/var/lib/dtk/projects/p1/metadata/manifest.jsonl" > "$CAPTUA_TEST_ROOT/var/lib/dtk/volume-layout.missing-records"' \
    run_case "a missing-records memo naming the old directory" --yes
installed
absent /var/lib/captua/volume-layout.missing-records
absent /var/lib/dtk/volume-layout.missing-records
if record | grep -qx "memo removed"; then ok "the record says the memo was removed"; else fail "the record does not say the memo was removed"; fi
FAKE_SETUP='printf "{\"version\": 1, \"missing\": {}, \"fingerprint\": []}" > "$CAPTUA_TEST_ROOT/var/lib/dtk/volume-layout.missing-records"' \
    run_case "a missing-records memo naming no path" --yes
installed
exists /var/lib/captua/volume-layout.missing-records
if record | grep -qx "memo removed"; then fail "the record says a memo was removed"; else ok "the record says no memo was removed"; fi
FAKE_SETUP='echo "record_images|file_path|$CAPTUA_TEST_ROOT/home/pi/dtk/stray.tif" >> "$CASE_DIR/docker/paths"' run_case "a stored path under the old checkout" --yes
eq "$RC" 1 "refused"
has "1 stored image path(s) in the database begin with the checkout's path"
absent /var/lib/captua-rename
exists /var/lib/dtk

echo "── R2c round 1: a journal written while the backend stops ──"
FAKE_JOURNAL_ON_STOP=adopt-captures.journal run_case "a journal left by the stop, handed over" --yes
eq "$RC" 1 "refused"
has "adopt-captures.journal exists"
has "The unit runs the previous version again"
has "run the update again"
head_is "$SHA_A" "A (put back)"
if [ -f "$CASE_DIR/sys/active_dtk" ]; then ok "dtk is active again"; else fail "dtk is not active"; fi
enabled dtk; enabled dtk-secrets
exists /var/lib/dtk; exists /home/pi/dtk; absent /home/pi/captua
eq "$(record | sed -n 's/^row //p' | grep -vc ' pending$')" 0 "no row of the record counts as begun"
rm -f "$CAPTUA_TEST_ROOT/var/lib/dtk/adopt-captures.journal"
: > "$CASE_DIR/log"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
installed
renamed
FAKE_UNIT_AT="$SHA_B" FAKE_JOURNAL_ON_STOP=project-rename.journal run_case "a journal left by the stop, direct" --no-pull --yes
eq "$RC" 1 "refused"
has "project-rename.journal exists"
has "cannot be started from this checkout"
hasnt "The unit runs the previous version again"
hasnt "clears the journal when it starts"
exists /var/lib/dtk; exists /home/pi/dtk
eq "$(record | sed -n 's/^row //p' | grep -vc ' pending$')" 0 "no row of the record counts as begun"
rm -f "$CAPTUA_TEST_ROOT/var/lib/dtk/project-rename.journal"
: > "$CASE_DIR/log"
run_again "$PROJECT_ROOT/scripts/update.sh" --no-pull --yes
installed
renamed

echo "── R2c round 2: the phase supports the standard data directory only ──"
datadir_refused() {   # datadir_refused <name> <setup> <file it names>
    FAKE_SETUP="$2" run_case "$1" --yes
    eq "$RC" 1 "refused"
    has "$3"
    hasnt "/var/lib/dtk/site"
    absent /var/lib/captua-rename
    exists /var/lib/dtk
}
datadir_refused "DTK_DATA_DIR elsewhere in .env" \
    'sed -i.bak "s#^DTK_DATA_DIR=.*#DTK_DATA_DIR=$CAPTUA_TEST_ROOT/var/lib/dtk/site#" "$PROJECT_ROOT/.env"' "home/pi/dtk/.env, line "
datadir_refused "DTK_DATA_DIR elsewhere in offsite.env" \
    'echo "DTK_DATA_DIR=$CAPTUA_TEST_ROOT/var/lib/dtk/site" >> "$CAPTUA_TEST_ROOT/var/lib/dtk/offsite.env"' "var/lib/dtk/offsite.env"
FAKE_SETUP='echo "DTK_DATA_DIR=$CAPTUA_TEST_ROOT/var/lib/dtk" >> "$CAPTUA_TEST_ROOT/var/lib/dtk/offsite.env"; echo "CAPTUA_DATA_DIR=$CAPTUA_TEST_ROOT/var/lib/captua" >> "$PROJECT_ROOT/.env"' \
    run_case "DATA_DIR the standard directory in either file" --yes
installed

echo "── R2c round 1: a path that would not fit its column ──"
FAKE_SETUP='echo "record_images|thumbnail_path|$CAPTUA_TEST_ROOT/var/lib/dtk/$(printf "x%.0s" $(seq 1 520))" >> "$CASE_DIR/docker/paths"' \
    run_case "a path too long once rewritten" --yes
eq "$RC" 1 "refused"
has "record_images.thumbnail_path: 1"
absent /var/lib/captua-rename
exists /var/lib/dtk

echo "── R2c round 1: the old database must answer, or be verified absent ──"
for st in 2 3; do
FAKE_OLD_DB_FAILS=$st run_case "the old database fails with $st" --yes
eq "$RC" 1 "refused"
has "Could not count the stored paths"
absent /var/lib/captua-rename
exists /var/lib/dtk
done
FAKE_PS_FAILS=1 run_case "the containers cannot be listed" --yes
eq "$RC" 1 "refused"
has "Could not list the containers"
absent /var/lib/captua-rename
exists /var/lib/dtk

echo "── R2c round 2: the direct run's advice restarts the backend ──"
FAKE_UNIT_AT="$SHA_B" FAKE_SETUP='echo "{}" > "$CAPTUA_TEST_ROOT/var/lib/dtk/adopt-captures.journal"' run_case "a journal before the stop, direct" --no-pull --yes
eq "$RC" 1 "refused"
if [ -f "$CASE_DIR/sys/active_dtk" ]; then ok "dtk is still active"; else fail "dtk is not active"; fi
has "sudo systemctl restart dtk"
hasnt "enable --now"

echo "── R2c round 2: a failed record write at docker:started takes the abandon route ──"
CAPTUA_TEST_FSYNC_FAIL="row docker started" run_case "the docker row's record write fails" --yes
eq "$RC" 1 "failed"
head_is "$SHA_A" "A (put back)"
enabled dtk; enabled dtk-secrets
if [ -f "$CASE_DIR/sys/active_dtk" ]; then ok "dtk is started again"; else fail "dtk is not active"; fi
has "The unit runs the previous version again"
hasnt "was not stopped"

echo "── R2c round 2: the direct run's abandon reports what it verified ──"
FAKE_UNIT_AT="$SHA_B" FAKE_DISABLE_FAILS=dtk run_case "direct, the disable fails" --no-pull --yes
eq "$RC" 1 "failed"
has "dtk.service is enabled: it starts on a reboot"
hasnt "nothing starts it on a reboot"
FAKE_UNIT_AT="$SHA_B" FAKE_STOP_FAILS=dtk run_case "direct, the stop fails" --no-pull --yes
eq "$RC" 1 "failed"
has "dtk.service is still active"
hasnt "dtk is stopped"

echo "── R2c round 3: DATA_DIR lines, a positive rule ──"
# add_dd_line: DD_LINE (with @R@ for the case's root) into .env, in place of
# its DTK_DATA_DIR line, or appended to offsite.env with DD_FILE=offsite.
add_dd_line() {
    local line="${DD_LINE//@R@/$CAPTUA_TEST_ROOT}"
    if [ "${DD_FILE:-env}" = offsite ]; then
        printf '%s
' "$line" >> "$CAPTUA_TEST_ROOT/var/lib/dtk/offsite.env"
    else
        grep -v '^DTK_DATA_DIR=' "$PROJECT_ROOT/.env" > "$CASE_DIR/env.new"
        printf '%s
' "$line" >> "$CASE_DIR/env.new"
        cp "$CASE_DIR/env.new" "$PROJECT_ROOT/.env"
    fi
}
dd_line() {   # dd_line <name> <line> refused|accepted [offsite]
    DD_LINE="$2" DD_FILE="${4:-env}" FAKE_SETUP='add_dd_line' run_case "$1" --yes
    if [ "$3" = refused ]; then
        eq "$RC" 1 "refused"
        has "DATA_DIR"
        absent /var/lib/captua-rename
        exists /var/lib/dtk
    else
        installed
    fi
}
# (In offsite.env: update.sh sources .env, where bash reads this line as a command.)
dd_line "spaces around =" "CAPTUA_DATA_DIR = @R@/var/lib/dtk" refused offsite
has "var/lib/dtk/offsite.env, line 3"
dd_line "a trailing comment, in .env" "DTK_DATA_DIR=@R@/var/lib/dtk # the card" refused
has "home/pi/dtk/.env, line "
dd_line "another key holding DATA_DIR" "OFFSITE_DATA_DIR_X=1" refused offsite
has "var/lib/dtk/offsite.env, line 3"
dd_line "a value elsewhere" "DTK_DATA_DIR=@R@/var/lib/dtk/site" refused offsite
hasnt "/var/lib/dtk/site"
dd_line "accepted: plain" "DTK_DATA_DIR=@R@/var/lib/dtk" accepted
dd_line "accepted: export, double quotes, slash" 'export CAPTUA_DATA_DIR="@R@/var/lib/captua/"' accepted
dd_line "accepted: single quotes" "DTK_DATA_DIR='@R@/var/lib/dtk'" accepted offsite
dd_line "a commented-out line" "# DTK_DATA_DIR=/somewhere/else" accepted offsite
FAKE_SETUP='chmod 000 "$CAPTUA_TEST_ROOT/var/lib/dtk/offsite.env"' run_case "offsite.env cannot be read" --yes
eq "$RC" 1 "refused"
has "could not be read"
absent /var/lib/captua-rename
exists /var/lib/dtk
chmod 600 "$CAPTUA_TEST_ROOT/var/lib/dtk/offsite.env" 2>/dev/null

echo "── R2c round 3: a failed is-enabled query is not a disabled unit ──"
FAKE_UNIT_AT="$SHA_B" FAKE_ISENABLED_FAILS=dtk run_case "is-enabled fails before the phase" --no-pull --yes
eq "$RC" 1 "refused"
has "Could not read whether dtk.service is enabled"
absent /var/lib/captua-rename
exists /var/lib/dtk
FAKE_UNIT_AT="$SHA_B" FAKE_ISENABLED_FAILS_AFTER_STOP=dtk run_case "direct, is-enabled fails after the stop" --no-pull --yes
eq "$RC" 1 "failed"
has "Could not read whether dtk.service is enabled"
has "it is unknown whether dtk.service starts on a reboot"
hasnt "nothing starts it on a reboot"

echo "── R2c round 4: an offsite.env whose status cannot be read ──"
FAKE_SETUP='export CAPTUA_TEST_LSTAT_EIO="$CAPTUA_TEST_ROOT/var/lib/dtk/offsite.env"' run_case "lstat fails on offsite.env" --yes
unset CAPTUA_TEST_LSTAT_EIO
eq "$RC" 1 "refused"
has "var/lib/dtk/offsite.env could not be read"
absent /var/lib/captua-rename
exists /var/lib/dtk
FAKE_SETUP='rm -f "$CAPTUA_TEST_ROOT/var/lib/dtk/offsite.env"' run_case "no offsite.env" --yes
installed

echo "── R2c round 4: an early refusal reports the unit that serves ──"
FAKE_ISENABLED_FAILS=dtk run_case "is-enabled fails, handed over" --yes
eq "$RC" 1 "refused"
has "Could not read whether dtk.service is enabled"
head_is "$SHA_A" "A (put back)"
if [ -f "$CASE_DIR/sys/active_dtk" ]; then ok "dtk is still active"; else fail "dtk is not active"; fi
has "is still serving the previous"
hasnt "systemctl status captua"
absent /var/lib/captua-rename

echo ""
echo "Passed: $PASS  Failed: $FAIL"
[ "$FAIL" -eq 0 ]
