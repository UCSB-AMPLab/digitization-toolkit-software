#!/bin/bash
# Tests for scripts/provision-clock.sh: the drop-in that keeps fake-hwclock's
# clock-restore unit (fake-hwclock-load.service, Raspberry Pi OS Trixie) from
# being started again after it has run, and its calls from setup.sh and
# update.sh (NEH-453).
#
#   bash scripts/tests/provision-clock.test.sh
#
# Each case runs the real script under --prefix against a fresh temporary
# root, with a fake systemctl on PATH. Nothing touches the machine's own /etc
# or systemd.
#
# Version: 0.4.0

set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(dirname "$HERE")"
SCRIPT="$SCRIPTS/provision-clock.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/provision-clock-test.XXXXXX")"
trap '[ -n "${KEEP_WORK:-}" ] || rm -rf "$WORK"' EXIT

PASS=0
FAIL=0
CASE=""
ok()   { PASS=$((PASS + 1)); echo "  ok    $CASE: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL  $CASE: $1"; }
eq()   { if [ "$1" = "$2" ]; then ok "$3"; else fail "$3: got '$1', expected '$2'"; fi; }
has()  { case "$OUT" in *"$1"*) ok "says: $1" ;; *) fail "does not say: $1 (output: $OUT)" ;; esac; }

mode_of() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
stamp_of() { stat -c '%i %Y' "$1" 2>/dev/null || stat -f '%i %m' "$1"; }

UNIT="fake-hwclock-load.service"
EXPECTED="$WORK/expected.conf"
printf '[Service]\nRemainAfterExit=yes\n' > "$EXPECTED"

# systemctl: "cat <unit>" succeeds when FAKE_LISTED names the unit; every call
# is logged.
FAKES="$WORK/fakes"
mkdir -p "$FAKES"
cat > "$FAKES/systemctl" <<'EOF'
#!/bin/sh
echo "systemctl $*" >> "$CALL_LOG"
if [ "$1" = cat ]; then
    [ -n "${FAKE_LISTED:-}" ] && [ "$2" = "$FAKE_LISTED" ] && { echo "# /usr/lib/systemd/system/$2"; exit 0; }
    echo "No files found for $2." >&2
    exit 1
fi
exit 0
EOF
chmod +x "$FAKES/systemctl"

# new_root <name> [unit file path under the root]
new_root() {
    R="$WORK/root.$1"
    rm -rf "$R"
    mkdir -p "$R/etc/systemd/system"
    if [ -n "${2:-}" ]; then
        mkdir -p "$R/$(dirname "$2")"
        printf '[Service]\nType=oneshot\n' > "$R/$2"
    fi
    DROPIN="$R/etc/systemd/system/$UNIT.d/captua.conf"
    LOG="$WORK/log.$1"
    : > "$LOG"
}
run() {
    OUT="$(CALL_LOG="$LOG" PATH="$FAKES:/usr/bin:/bin" bash "$SCRIPT" --prefix "$R" 2>&1)"
    RC=$?
}
reloads() { grep -c '^systemctl daemon-reload$' "$LOG"; }
lines()   { printf '%s\n' "$OUT" | grep -c .; }

# ── 1. systemctl shows the unit: the drop-in is written ─────────────────────
CASE="unit shown by systemctl"
new_root listed
FAKE_LISTED="$UNIT" run
eq "$RC" 0 "exits 0"
if cmp -s "$DROPIN" "$EXPECTED"; then ok "the drop-in holds [Service] RemainAfterExit=yes"; else fail "the drop-in is missing or differs"; fi
eq "$(mode_of "$DROPIN" 2>/dev/null)" 644 "mode is 644"
eq "$(ls -A "$(dirname "$DROPIN")")" "captua.conf" "the drop-in directory holds captua.conf alone"
eq "$(reloads)" 1 "systemd is reloaded once"
eq "$(lines)" 1 "prints one line"

# ── 2. A second run leaves the file as it is ────────────────────────────────
CASE="second run"
BEFORE="$(stamp_of "$DROPIN")"
: > "$LOG"
sleep 1
FAKE_LISTED="$UNIT" run
eq "$RC" 0 "exits 0"
eq "$(stamp_of "$DROPIN")" "$BEFORE" "the file is not rewritten"
if cmp -s "$DROPIN" "$EXPECTED"; then ok "contents unchanged"; else fail "contents changed"; fi
eq "$(reloads)" 0 "systemd is not reloaded"
eq "$(lines)" 1 "prints one line"
has "already in place"

# ── 3. The unit file alone, under /usr/lib or /lib ──────────────────────────
for where in usr/lib lib; do
    CASE="unit file under /$where/systemd/system"
    new_root "file-${where//\//-}" "$where/systemd/system/$UNIT"
    run
    eq "$RC" 0 "exits 0"
    if cmp -s "$DROPIN" "$EXPECTED"; then ok "the drop-in is written"; else fail "the drop-in is missing or differs"; fi
done

# ── 4. No such unit (Bookworm: fake-hwclock.service): nothing is written ────
CASE="no fake-hwclock-load.service"
new_root absent "usr/lib/systemd/system/fake-hwclock.service"
FAKE_LISTED="fake-hwclock.service" run
eq "$RC" 0 "exits 0"
if [ -e "$(dirname "$DROPIN")" ]; then fail "a drop-in directory was made"; else ok "no drop-in directory"; fi
eq "$(reloads)" 0 "systemd is not reloaded"
eq "$(lines)" 1 "prints one line"

# ── 5. A drop-in with other contents is replaced ────────────────────────────
CASE="other contents"
new_root other
mkdir -p "$(dirname "$DROPIN")"
printf '[Service]\nRemainAfterExit=no\n' > "$DROPIN"
FAKE_LISTED="$UNIT" run
eq "$RC" 0 "exits 0"
if cmp -s "$DROPIN" "$EXPECTED"; then ok "the drop-in is replaced"; else fail "the drop-in is not replaced"; fi
eq "$(reloads)" 1 "systemd is reloaded once"
if [ -e "$DROPIN.new" ]; then fail "captua.conf.new left behind"; else ok "no captua.conf.new left behind"; fi

# ── 6. A drop-in that cannot be written fails ───────────────────────────────
CASE="cannot write"
if [ "$(id -u)" -eq 0 ]; then
    ok "skipped as root (permissions do not stop root)"
else
    new_root ro
    mkdir -p "$(dirname "$DROPIN")"
    chmod 0555 "$(dirname "$DROPIN")"
    FAKE_LISTED="$UNIT" run
    chmod 0755 "$(dirname "$DROPIN")"
    if [ "$RC" -ne 0 ]; then ok "exits non-zero"; else fail "exits 0"; fi
    has "could not be written"
fi

# ── 7. Unknown argument ─────────────────────────────────────────────────────
CASE="unknown argument"
OUT="$(bash "$SCRIPT" --nope 2>&1)"; RC=$?
if [ "$RC" -ne 0 ]; then ok "exits non-zero"; else fail "exits 0"; fi

# ── 8. setup.sh and update.sh call it ───────────────────────────────────────
CASE="setup.sh"
SETUP="$SCRIPTS/setup.sh"
call="$(grep -n '^[[:space:]]*"\$SCRIPT_DIR/provision-clock\.sh"$' "$SETUP" | head -n 1 | cut -d: -f1)"
apt="$(grep -n 'apt install -y fake-hwclock chrony' "$SETUP" | head -n 1 | cut -d: -f1)"
firewall="$(grep -n '^# 6c\.' "$SETUP" | head -n 1 | cut -d: -f1)"
if [ -n "$call" ] && [ -n "$apt" ] && [ -n "$firewall" ] && [ "$apt" -lt "$call" ] && [ "$call" -lt "$firewall" ]; then
    ok "calls provision-clock.sh in 6b, after the clock packages are installed"
else
    fail "no call to provision-clock.sh in 6b after the apt install (call=$call apt=$apt 6c=$firewall)"
fi
if grep -q '^[[:space:]]*systemctl enable fake-hwclock ' "$SETUP"; then ok "keeps systemctl enable fake-hwclock (Bookworm)"; else fail "systemctl enable fake-hwclock is gone"; fi

CASE="update.sh"
UPDATE="$SCRIPTS/update.sh"
call="$(grep -n '"\$SCRIPT_DIR/provision-clock\.sh"' "$UPDATE" | grep -v '^[0-9]*:[[:space:]]*#' | head -n 1 | cut -d: -f1)"
helper="$(grep -n '^"\$SCRIPT_DIR/install-system-helper\.sh"$' "$UPDATE" | head -n 1 | cut -d: -f1)"
backup="$(grep -n '^# 5\. Trial backup' "$UPDATE" | head -n 1 | cut -d: -f1)"
if [ -n "$call" ] && [ -n "$helper" ] && [ -n "$backup" ] && [ "$helper" -lt "$call" ] && [ "$call" -lt "$backup" ]; then
    ok "calls provision-clock.sh among the provisioning steps, before the trial backup"
else
    fail "no call to provision-clock.sh between install-system-helper.sh and step 5 (call=$call helper=$helper step5=$backup)"
fi

echo ""
echo "provision-clock: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
