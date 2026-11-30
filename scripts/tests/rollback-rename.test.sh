#!/bin/bash
# Tests for the rollback of the rename phase: the reverse rows that take a
# unit from the captua names back to the dtk names, each recorded in the
# rename record so that a power cut or a failure resumes it.
#
#   bash scripts/tests/rollback-rename.test.sh
#
# The fixture is update-rename.test.sh's, sourced: the same repository (A,
# 0.3.2 as released; B, this checkout's scripts), the same fakes and the
# same 0.3.2 unit in a fake root per case. Each case runs the update to B
# (or stops it part-way), stops the unit, and then runs reverse rows through
# back.sh, which sources the unit's scripts/captua-rename.sh as the rollback
# does and calls rename_back with the rows it is given.
#
# Version: 0.3.3

set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RENAME_FIXTURE_ONLY=1
# shellcheck source=update-rename.test.sh
. "$HERE/update-rename.test.sh"
unset RENAME_FIXTURE_ONLY

# back.sh <checkout> <row>...: the reverse rows, with the unit's own scripts.
cat > "$WORK/back.sh" <<'EOF'
#!/bin/bash
set -e
PROJECT_ROOT="$1"; shift
SCRIPT_DIR="$PROJECT_ROOT/scripts"
# state_write and the other durable writes, as update.sh defines them.
eval "$(awk '/^STATE_PY=/ { p = 1 } p { print } p && /^state_publish\(\) \{/ { q = 1 } q && /^}/ { exit }' "$SCRIPT_DIR/update.sh")"
. "$SCRIPT_DIR/captua-names.sh"
. "$SCRIPT_DIR/captua-rename.sh"
set -a; . "$PROJECT_ROOT/.env"; set +a
COMPOSE="docker compose -f $PROJECT_ROOT/docker-compose.yml -f $PROJECT_ROOT/docker-compose.pi.yml"
RENAME_KILL_AT="${CAPTUA_RENAME_KILL_AT:-}"
cd "$PROJECT_ROOT"
rename_read
rename_back "$@"
EOF
BACK_ROWS="paths database settings docker state"

# back [row...]: the reverse rows (all four by default); leaves OUT and RC.
back() {
    [ $# -gt 0 ] || set -- $BACK_ROWS
    OUT="$(PATH="$FAKEBIN:$PATH" bash "$WORK/back.sh" "$PROJECT_ROOT" "$@" 2>&1 </dev/null)"
    RC=$?
    echo "$OUT" >> "$CASE_DIR/out"
}
back_is() { eq "$(record | sed -n "s/^back $1 //p")" "$2" "the record's back $1 row is $2"; }

# keep_originals: FAKE_SETUP that keeps the unit's settings files as 0.3.2
# had them, to compare with after the reverse rows.
KEEP='cp "$PROJECT_ROOT/.env" "$CASE_DIR/env.orig"; cp "$CAPTUA_TEST_ROOT/var/lib/dtk/offsite.env" "$CASE_DIR/offsite.orig"; cp "$CASE_DIR/docker/paths" "$CASE_DIR/paths.orig"'

# stopped_on_b [setup]: a completed update to B, then the unit stopped and
# one image path written on B, under /var/lib/captua.
stopped_on_b() {
    FAKE_SETUP="$KEEP${1:+; $1}" run_case "$CASE" --yes
    installed >/dev/null
    PATH="$FAKEBIN:$PATH" systemctl stop captua.service
    echo "record_images|file_path|$CAPTUA_TEST_ROOT/var/lib/captua/projects/p1/written-on-b.tif" >> "$CASE_DIR/docker/paths"
    : > "$CASE_DIR/log"
}

# backed: everything the four reverse rows leave.
backed() {
    local R="$CAPTUA_TEST_ROOT"
    eq "$RC" 0 "the reverse rows succeed"
    # paths
    eq "$(grep -c "|$R/var/lib/captua/" "$CASE_DIR/docker/paths")" 0 "no stored path begins with /var/lib/captua/"
    eq "$(grep -v 'written-on-b' "$CASE_DIR/docker/paths")" "$(cat "$CASE_DIR/paths.orig")" "the stored paths are as 0.3.2 had them"
    if grep -qxF "record_images|file_path|$R/var/lib/dtk/projects/p1/written-on-b.tif" "$CASE_DIR/docker/paths"; then
        ok "a path written on B carries /var/lib/dtk/"
    else
        fail "a path written on B: $(grep written-on-b "$CASE_DIR/docker/paths")"
    fi
    eq "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["projects_root"])' "$R/var/lib/dtk/storage-override.json" 2>/dev/null)" "$R/var/lib/dtk/mounts/sda1/dtk-projects" "storage-override.json names the old mount point"
    eq "$(stat -c %a "$R/var/lib/dtk/storage-override.json" 2>/dev/null || stat -f %Lp "$R/var/lib/dtk/storage-override.json")" 640 "storage-override.json keeps its mode"
    # database
    eq "$(tr '\n' ' ' < "$CASE_DIR/docker/roles")" "dtkadmin " "the database's only role is dtkadmin (renamed, the temporary one dropped)"
    # settings
    eq "$(cat "$PROJECT_ROOT/.env")" "$(cat "$CASE_DIR/env.orig")" ".env is as 0.3.2 had it"
    eq "$(stat -c %a "$PROJECT_ROOT/.env" 2>/dev/null || stat -f %Lp "$PROJECT_ROOT/.env")" 600 ".env keeps mode 600"
    eq "$(cat "$R/var/lib/dtk/offsite.env" 2>/dev/null)" "$(cat "$CASE_DIR/offsite.orig")" "offsite.env is as 0.3.2 had it"
    eq "$(stat -c %a "$R/var/lib/dtk/offsite.env" 2>/dev/null || stat -f %Lp "$R/var/lib/dtk/offsite.env")" 640 "offsite.env keeps its mode"
    # state
    absent /var/lib/captua; absent /var/log/captua; absent /etc/captua
    eq "$(cat "$R/var/lib/dtk/db/postgres/PG_VERSION" 2>/dev/null)" "16 original" "the database's data moved back with /var/lib"
    eq "$(cat "$R/var/lib/dtk/projects/p1/img.tif" 2>/dev/null)" master "the projects moved back"
    eq "$(cat "$R/var/log/dtk/capture.log" 2>/dev/null)" capture "the logs moved back"
    exists /etc/dtk/hostname-switch
    exists /var/lib/captua-rename
    unlogged "empty cluster"
    if [ -d "$CASE_DIR/docker/captua" ]; then fail "containers of the captua project remain"; else ok "no container of the captua project"; fi
    for r in $BACK_ROWS; do back_is "$r" done; done
}

echo "── The four reverse rows, from a completed update to B ──"
CASE="from B"; stopped_on_b
back
backed
for r in service docker checkout environment state volatile settings database paths systemd files kiosk boot origin finish; do row_is "$r" done; done
eq "$(record | sed -n 's/^install //p')" done "the install line is kept"
eq "$(record | sed -n 's/^backpaths //p')" "record_images.file_path=3,record_images.thumbnail_path=1,colour_card_shots.file_path=1,colour_card_shots.preview_path=1" "the record keeps the reverse counts (one path written on B)"
logged "paths transaction as captua"
before "paths transaction as captua" "psql -U captua_rename_tmp ALTER ROLE \"captua\" RENAME TO \"dtkadmin\""
before "psql -U captua SELECT rolname FROM pg_authid WHERE oid = 10" "psql -U captua_rename_tmp ALTER ROLE"
before "ALTER ROLE" "psql -U dtkadmin DROP ROLE captua_rename_tmp"
before "psql -U dtkadmin DROP ROLE" "docker compose -f $PROJECT_ROOT/docker-compose.yml -f $PROJECT_ROOT/docker-compose.pi.yml down"
eq "$(stat -c %a "$CAPTUA_TEST_ROOT/var/lib/captua-rename" 2>/dev/null || stat -f %Lp "$CAPTUA_TEST_ROOT/var/lib/captua-rename")" 600 "the record is mode 600"

echo "── A second run changes nothing ──"
: > "$CASE_DIR/log"
back
backed
unlogged "docker"

echo "── A resume after a kill at each reverse row ──"
for row in $BACK_ROWS; do
    CASE="killed at back $row"; stopped_on_b
    CAPTUA_RENAME_KILL_AT="back:$row" back
    eq "$RC" 137 "killed at back:$row (SIGKILL)"
    back_is "$row" started
    : > "$CASE_DIR/log"
    back
    backed
done

echo "── A resume after a kill inside a row ──"
for point in paths:before role:created role:renamed state:first; do
    CASE="killed at $point"; stopped_on_b
    CAPTUA_RENAME_KILL_AT="$point" back
    eq "$RC" 137 "killed at $point (SIGKILL)"
    case "$point" in
        role:created) eq "$(tr '\n' ' ' < "$CASE_DIR/docker/roles")" "captua captua_rename_tmp " "the temporary superuser exists, the role is not renamed" ;;
        role:renamed) eq "$(tr '\n' ' ' < "$CASE_DIR/docker/roles")" "dtkadmin captua_rename_tmp " "the role is renamed back, the temporary superuser not dropped" ;;
        state:first) exists /etc/dtk; exists /var/lib/captua; exists /var/log/captua ;;
    esac
    : > "$CASE_DIR/log"
    back
    backed
done

echo "── A mixed state refuses, naming the row ──"
# back_mixed <row> <setup after the update> <what the refusal names>: the
# setup and the text are evaluated in the case, once its unit is laid out.
back_mixed() {
    CASE="mixed back $1"; stopped_on_b
    eval "$2"
    back
    eq "$RC" 1 "refused"
    has "The move back to the dtk names stopped at its $1 row"
    has "$(eval "printf '%s' \"$3\"")"
    back_is "$1" pending
}
back_mixed state 'mkdir -p "$CAPTUA_TEST_ROOT/var/lib/dtk"' 'both $CAPTUA_TEST_ROOT/var/lib/captua and $CAPTUA_TEST_ROOT/var/lib/dtk exist'
exists /var/lib/captua/db/postgres/PG_VERSION
back_mixed settings 'echo "DTK_LOG_LEVEL=INFO" >> "$PROJECT_ROOT/.env"; echo "CAPTUA_LOG_LEVEL=DEBUG" >> "$PROJECT_ROOT/.env"' \
    'DTK_LOG_LEVEL (in $PROJECT_ROOT/.env: CAPTUA_LOG_LEVEL and DTK_LOG_LEVEL differ)'
eq "$(sed -n 's/^CAPTUA_DATA_DIR=//p' "$PROJECT_ROOT/.env")" "$CAPTUA_TEST_ROOT/var/lib/captua" ".env is untouched"
# The paths and database rows read the database itself: what they cannot
# reverse stops them, before they change anything.
CASE="back paths: a path under the checkout"; stopped_on_b
echo "record_images|file_path|$CAPTUA_TEST_ROOT/home/pi/captua/stray.tif" >> "$CASE_DIR/docker/paths"
back
eq "$RC" 1 "refused"
has "stored image path(s) begin with $CAPTUA_TEST_ROOT/home/pi/captua/, which this rollback does"
back_is paths started
eq "$(grep -c "|$CAPTUA_TEST_ROOT/var/lib/captua/" "$CASE_DIR/docker/paths")" 6 "no stored path was rewritten"
CASE="back database: another bootstrap role"; stopped_on_b
back paths
echo someone > "$CASE_DIR/docker/roles.new"; cat "$CASE_DIR/docker/roles" >> "$CASE_DIR/docker/roles.new"; mv "$CASE_DIR/docker/roles.new" "$CASE_DIR/docker/roles"
back database
eq "$RC" 1 "refused"
has "The move back to the dtk names stopped at its database row"
has "bootstrap role is someone, neither captua nor dtkadmin"

echo "── A phase stopped part-way: only what it did is reversed ──"
# Killed at the settings row: settings started, database and paths pending.
CASE="phase killed at settings"
CAPTUA_RENAME_KILL_AT="rename:settings" FAKE_SETUP="$KEEP" run_case "$CASE" --yes
eq "$RC" 137 "the phase was killed at its settings row"
: > "$CASE_DIR/log"
back
eq "$RC" 0 "the reverse rows succeed"
unlogged "up -d db"
eq "$(cat "$PROJECT_ROOT/.env")" "$(cat "$CASE_DIR/env.orig")" ".env is as 0.3.2 had it"
eq "$(cat "$CAPTUA_TEST_ROOT/var/lib/dtk/offsite.env" 2>/dev/null)" "$(cat "$CASE_DIR/offsite.orig")" "offsite.env is as 0.3.2 had it"
eq "$(cat "$CASE_DIR/docker/paths")" "$(cat "$CASE_DIR/paths.orig")" "the stored paths are untouched"
eq "$(cat "$CASE_DIR/docker/roles")" dtkadmin "the role is untouched"
exists /var/lib/dtk; absent /var/lib/captua; exists /var/log/dtk; exists /etc/dtk
for r in $BACK_ROWS; do back_is "$r" done; done
# Killed at the state row's first rename: /etc moved, /var/lib not.
CASE="phase killed at state:first"
CAPTUA_RENAME_KILL_AT="state:first" FAKE_SETUP="$KEEP" run_case "$CASE" --yes
eq "$RC" 137 "the phase was killed inside its state row"
exists /etc/captua; exists /var/lib/dtk
: > "$CASE_DIR/log"
back
eq "$RC" 0 "the reverse rows succeed"
exists /etc/dtk; absent /etc/captua; exists /var/lib/dtk; absent /var/lib/captua; exists /var/log/dtk; absent /var/log/captua
eq "$(cat "$CAPTUA_TEST_ROOT/var/lib/dtk/db/postgres/PG_VERSION" 2>/dev/null)" "16 original" "the database's data is under /var/lib/dtk"
# Killed at the paths row, after its transaction: everything up to it done.
CASE="phase killed at paths"
CAPTUA_RENAME_KILL_AT="rename:paths" FAKE_SETUP="$KEEP" run_case "$CASE" --yes
eq "$RC" 137 "the phase was killed at its paths row"
: > "$CASE_DIR/log"
echo "record_images|file_path|$CAPTUA_TEST_ROOT/var/lib/captua/projects/p1/written-on-b.tif" >> "$CASE_DIR/docker/paths"
back
backed

# ── rollback-update.sh ──────────────────────────────────────────────────────
# co_now: the checkout where it is now; copy_now: the kept copy of the
# rollback, under the name the state directory has now.
co_now() { if [ -d "$NEW_CO" ]; then printf '%s' "$NEW_CO"; else printf '%s' "$OLD_CO"; fi; }
copy_now() {
    if [ -d "$CAPTUA_TEST_ROOT/var/lib/captua" ]; then
        printf '%s' "$CAPTUA_TEST_ROOT/var/lib/captua/rollback-update.sh"
    else
        printf '%s' "$CAPTUA_TEST_ROOT/var/lib/dtk/rollback-update.sh"
    fi
}
# rollback [args]: the operator's first run, from the checkout's scripts/.
rollback() {
    run_again "$PROJECT_ROOT/scripts/rollback-update.sh" --yes "$@"
    PROJECT_ROOT="$(co_now)"
}
# resume [args]: a later run, from the kept copy, as the messages say.
resume() {
    PROJECT_ROOT="$(co_now)"
    run_again "$(copy_now)" --project-root="$PROJECT_ROOT" --yes "$@"
    PROJECT_ROOT="$(co_now)"
}
active()     { if [ -f "$CASE_DIR/sys/active_$1" ]; then ok "$1 is active"; else fail "$1 is not active"; fi; }
not_active() { if [ -f "$CASE_DIR/sys/active_$1" ]; then fail "$1 is active"; else ok "$1 is not active"; fi; }

# names_back: everything a unit back on the dtk names holds, A's code
# included, whatever the database holds.
names_back() {
    local R="$CAPTUA_TEST_ROOT"
    PROJECT_ROOT="$OLD_CO"
    absent /home/pi/captua; exists /home/pi/dtk
    head_is "$SHA_A" A
    eq "$(cat "$OLD_CO/backend/.pixi/envs/default/prefix" 2>/dev/null)" "$(cd "$OLD_CO/backend" 2>/dev/null && pwd -P)" "the environment is installed at /home/pi/dtk"
    exists /home/pi/dtk/backend/.pixi/envs/default/lib/python3.11/site-packages/system-packages.pth
    eq "$(cat "$PROJECT_ROOT/.env")" "$(cat "$CASE_DIR/env.orig")" ".env is as 0.3.2 had it"
    eq "$(cat "$R/var/lib/dtk/offsite.env" 2>/dev/null)" "$(cat "$CASE_DIR/offsite.orig")" "offsite.env is as 0.3.2 had it"
    eq "$(tr '\n' ' ' < "$CASE_DIR/docker/roles")" "dtkadmin " "the database's only role is dtkadmin"
    eq "$(grep -c "|$R/var/lib/captua/" "$CASE_DIR/docker/paths")" 0 "no stored path begins with /var/lib/captua/"
    eq "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["projects_root"])' "$R/var/lib/dtk/storage-override.json" 2>/dev/null)" "$R/var/lib/dtk/mounts/sda1/dtk-projects" "storage-override.json names the old mount point"
    absent /var/lib/captua; absent /var/log/captua; absent /etc/captua
    exists /var/lib/dtk; exists /var/log/dtk; exists /etc/dtk/hostname-switch
    eq "$(cat "$R/var/lib/dtk/db/postgres/PG_VERSION" 2>/dev/null)" "16 original" "the database's data is back under /var/lib/dtk"
    unlogged "empty cluster"
    exists /etc/systemd/system/dtk.service; absent /etc/systemd/system/captua.service
    exists /etc/systemd/system/dtk-secrets.service; absent /etc/systemd/system/captua-secrets.service
    exists /etc/systemd/system/dtk-mdns-alias.service; absent /etc/systemd/system/captua-mdns-alias.service
    exists /etc/systemd/system/dtk.service.d/unresolved.conf; absent /etc/systemd/system/captua.service.d
    eq "$(sed -n 's/^WorkingDirectory=//p' "$R/etc/systemd/system/dtk.service")" "$R/home/pi/dtk" "dtk.service runs from /home/pi/dtk"
    eq "$(cat "$R/etc/systemd/system/dtk.service.d/hostname.conf" 2>/dev/null)" "$(printf '[Service]\nExecStartPre=-%s/usr/local/sbin/dtk-mdns-alias --finish' "$R")" "a drop-in of its own is back under dtk.service.d"
    enabled dtk; enabled dtk-secrets; enabled dtk-mdns-alias
    not_enabled captua; not_enabled captua-secrets; not_enabled captua-mdns-alias
    exists /usr/local/bin/dtk-system-helper; absent /usr/local/bin/captua-system-helper
    exists /etc/sudoers.d/dtk-system-helper; absent /etc/sudoers.d/captua-system-helper
    exists /usr/local/share/dtk-update-page/index.html; absent /usr/local/share/captua-update-page
    exists /usr/local/sbin/dtk-thd-sync; absent /usr/local/sbin/captua-thd-sync
    eq "$(sed -n 2p "$R/usr/local/sbin/dtk-thd-enqueue" 2>/dev/null)" "systemd-run $R/usr/local/sbin/dtk-thd-sync \"\$1\"" "dtk-thd-enqueue names dtk-thd-sync"
    exists /etc/NetworkManager/dispatcher.d/90-dtk-mdns-alias; absent /etc/NetworkManager/dispatcher.d/90-captua-mdns-alias
    exists /etc/systemd/journald.conf.d/dtk.conf; absent /etc/systemd/journald.conf.d/captua.conf
    if grep -qF "! -f $R/boot/firmware/dtk-no-kiosk ]]" "$R/home/.bash_profile"; then ok "the kiosk's login block checks dtk-no-kiosk"; else fail "the kiosk's login block: $(cat "$R/home/.bash_profile")"; fi
    if grep -qxF "    exec $R/home/pi/dtk/scripts/start-kiosk.sh" "$R/home/.bash_profile"; then ok "the kiosk starts from /home/pi/dtk"; else fail "the kiosk's start line: $(grep exec "$R/home/.bash_profile")"; fi
    if grep -qF "$R/usr/local/sbin/dtk-thd-sync" "$R/etc/systemd/system/triggerhappy.service.d/run-as-root.conf"; then ok "triggerhappy's drop-in names dtk-thd-sync"; else fail "triggerhappy's drop-in: $(cat "$R/etc/systemd/system/triggerhappy.service.d/run-as-root.conf")"; fi
    exists /boot/firmware/dtk-no-kiosk; absent /boot/firmware/captua-no-kiosk
    eq "$(git -C "$OLD_CO" config --get remote.origin.url)" https://github.com/UCSB-AMPLab/digitization-toolkit-software.git "origin is the old repository"
    eq "$(git -C "$OLD_CO" config --global --get-all safe.directory)" "$OLD_CO" "safe.directory names /home/pi/dtk"
    absent /var/lib/captua-rename
    if [ -d "$CASE_DIR/docker/captua" ]; then fail "containers of the captua project remain"; else ok "no container of the captua project"; fi
}
# served: the old version runs, as dtk.service, from /home/pi/dtk.
served() {
    eq "$RC" 0 "the rollback succeeds"
    eq "$(tail -n 1 "$CASE_DIR/sys/started")" A "A was started"
    eq "$(tail -n 1 "$CASE_DIR/sys/started_units")" "dtk $CAPTUA_TEST_ROOT/home/pi/dtk" "as dtk.service, from /home/pi/dtk"
    unlogged "backend started on a stale environment"
    active dtk; not_active captua
    eq "$(cat "$CAPTUA_TEST_ROOT/var/lib/dtk/backups/last-deployed-SHA" 2>/dev/null)" "$SHA_A" "last-deployed-SHA (under /var/lib/dtk) names A"
}

echo "── rollback-update.sh: from a completed update to B ──"
CASE="rollback from B"
FAKE_SETUP="$KEEP" run_case "$CASE" --yes
installed >/dev/null
cp "$CASE_DIR/docker/paths" "$CASE_DIR/paths.b"
has "rollback-update.sh moves it back to the dtk names and restores the database"
hasnt "does not move it back"
# The old units, their files gone, are cleared from systemd's memory; the
# secrets oneshot's state is stopped, nothing that runs.
before "systemctl daemon-reload" "systemctl reset-failed dtk.service"
logged "systemctl stop dtk-secrets.service"
logged "systemctl reset-failed dtk-secrets.service"
unlogged "systemctl stop captua-secrets.service"
echo "record_images|file_path|$CAPTUA_TEST_ROOT/var/lib/captua/projects/p1/written-on-b.tif" >> "$CASE_DIR/docker/paths"
: > "$CASE_DIR/log"; : > "$CASE_DIR/durable"
CAPTUA_TEST_DURABLE_LOG="$CASE_DIR/durable" rollback
served
names_back
logged "systemctl stop captua-secrets.service"
logged "systemctl reset-failed captua.service"
before "systemctl reset-failed captua.service" "systemctl start dtk"
unlogged "systemctl stop dtk-secrets.service"
eq "$(cat "$CASE_DIR/docker/paths")" "$(cat "$CASE_DIR/paths.orig")" "the stored paths are the pre-update dump's, under /var/lib/dtk/"
logged "restored a dump owned by captua"
before "systemctl stop captua" "paths transaction as captua"
before "systemctl stop captua" "systemctl disable captua.service"
RB_LAST="$(grep -n 'RENAME TO "dtkadmin"' "$CASE_DIR/log" | tail -n 1 | cut -d: -f1)"
if [ "${RB_LAST:-0}" -gt "$(line_of "restored a dump owned by captua")" ]; then ok "the role goes back to dtkadmin after the restore"; else fail "the role does not go back to dtkadmin after the restore"; fi
if [ "${RB_LAST:-0}" -lt "$(line_of "systemctl start dtk")" ]; then ok "the role is dtkadmin before dtk starts"; else fail "the role goes back after dtk starts"; fi
before "pixi install" "systemctl start dtk"
eq "$(grep '^durable' "$CASE_DIR/durable" | tail -n 1)" "durable remove $CAPTUA_TEST_ROOT/var/lib/captua-rename" "the record is removed last"
eq "$(grep '^pixi install' "$CASE_DIR/log" | head -n 1 | sed 's/.* old-lock=//')" "held new-lock=held" "both locks are held"
logged "curl https://conda.anaconda.org/"
logged "curl https://pypi.org/"
ROLLED_DIR="$CASE_DIR"

echo "── An update to B after the rollback runs the phase from the beginning ──"
: > "$CASE_DIR/log"
run_again "$PROJECT_ROOT/scripts/update.sh" --yes
has "Moving this unit to the captua names (record:"
# The first update's dump is kept, moved back and forth with /var/lib.
INSTALLED_DUMPS=2 installed
renamed

echo "── A resume after a kill at each reverse row ──"
for row in finish origin boot kiosk paths database settings volatile docker state checkout environment systemd files service; do
    CASE="rollback killed at $row"
    FAKE_SETUP="$KEEP" run_case "$CASE" --yes
    installed >/dev/null
    : > "$CASE_DIR/log"
    CAPTUA_RENAME_KILL_AT="back:$row" rollback
    eq "$RC" 137 "killed at back:$row (SIGKILL)"
    back_is "$row" started
    not_active dtk; not_active captua
    # Nothing may start on a reboot meanwhile.
    not_enabled captua
    [ "$row" = service ] || not_enabled dtk
    : > "$CASE_DIR/log"
    resume
    served
    names_back
done

echo "── Refused before any change ──"
# refused_clean <what it says>: nothing changed, B still serving.
refused_clean() {
    eq "$RC" 1 "refused"
    has "$1"
    has "Nothing has been changed"
    exists /home/pi/captua; exists /var/lib/captua
    active captua
    eq "$(record | grep -c '^back ')" 0 "no reverse row is begun"
    eq "$(cat "$CASE_DIR/docker/roles")" captua "the role is untouched"
    head_is "$SHA_B" B
}
CASE="rollback offline"
FAKE_SETUP="$KEEP" run_case "$CASE" --yes
installed >/dev/null
FAKE_UNREACHABLE=pypi.org rollback
refused_clean "pypi.org did not answer"
CASE="rollback: a host that answers on its third try"
FAKE_SETUP="$KEEP" run_case "$CASE" --yes
installed >/dev/null
: > "$CASE_DIR/log"
FAKE_FLAKY=pypi.org:2 rollback
served
eq "$(grep -c '^curl https://pypi.org/' "$CASE_DIR/log")" 3 "pypi.org was asked three times"
CASE="rollback: a host that fails three tries"
FAKE_SETUP="$KEEP" run_case "$CASE" --yes
installed >/dev/null
FAKE_FLAKY=pypi.org:3 rollback
refused_clean "pypi.org did not answer (three tries)"
CASE="rollback: a stored path under the checkout"
FAKE_SETUP="$KEEP" run_case "$CASE" --yes
installed >/dev/null
echo "record_images|file_path|$NEW_CO/stray.tif" >> "$CASE_DIR/docker/paths"
rollback
refused_clean "stored image path(s) begin with $NEW_CO/"
for m in state checkout settings; do
    CASE="rollback mixed $m"
    FAKE_SETUP="$KEEP" run_case "$CASE" --yes
    installed >/dev/null
    R="$CAPTUA_TEST_ROOT"
    case "$m" in
        state) mkdir -p "$R/var/log/dtk" ;;
        checkout) mkdir -p "$OLD_CO" ;;
        settings) echo "DTK_LOG_LEVEL=INFO" >> "$PROJECT_ROOT/.env"; echo "CAPTUA_LOG_LEVEL=DEBUG" >> "$PROJECT_ROOT/.env" ;;
    esac
    rollback
    refused_clean "cannot go back at its $m row"
done
for which in dtk-update.lock captua-update.lock; do
    CASE="rollback held: $which"
    FAKE_SETUP="$KEEP" run_case "$CASE" --yes
    installed >/dev/null
    perl -e 'use Fcntl qw(:flock); open(my $f, ">>", $ARGV[0]) or die; flock($f, LOCK_EX) or die; sleep 30' "$CAPTUA_TEST_ROOT/run/$which" & LOCKER=$!
    perl -e 'select(undef,undef,undef,0.3)'
    rollback
    kill "$LOCKER" 2>/dev/null; wait "$LOCKER" 2>/dev/null
    eq "$RC" 1 "refused"
    has "Another update or rollback is running"
    active captua
done

echo "── update.sh refuses while a rollback of the rename is part-way ──"
CASE="update after a cut rollback"
FAKE_SETUP="$KEEP" run_case "$CASE" --yes
installed >/dev/null
CAPTUA_RENAME_KILL_AT="back:state" rollback
eq "$RC" 137 "the rollback was killed"
: > "$CASE_DIR/log"
run_again "$(co_now)/scripts/update.sh" --no-pull --yes
eq "$RC" 1 "update.sh refuses"
has "A rollback of the move to the captua names is part-way"
has "sudo $CAPTUA_TEST_ROOT/var/lib/dtk/rollback-update.sh --project-root=$(co_now)"
back_is state started
unlogged "systemctl stop"

echo "── rollback-across-merge.sh refuses while a rename record exists ──"
CASE="across the merge"
FAKE_SETUP="$KEEP" run_case "$CASE" --yes
installed >/dev/null
sed "$TESTPATHS" "$SCRIPTS/rollback-across-merge.sh" > "$PROJECT_ROOT/scripts/rollback-across-merge.sh"
run_again "$PROJECT_ROOT/scripts/rollback-across-merge.sh"
eq "$RC" 1 "refused"
has "roll 0.3.3 back first"
active captua

echo ""
echo "Passed: $PASS  Failed: $FAIL"
[ "$FAIL" -eq 0 ]
