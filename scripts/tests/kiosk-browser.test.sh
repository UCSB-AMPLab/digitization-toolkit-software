#!/bin/bash
# Tests for the kiosk's Chromium command (NEH-453): scripts/start-kiosk.sh runs
# chromium-browser or chromium, whichever the system has, and stops with a
# plain message when it has neither; scripts/installkb.sh installs chromium
# where chromium-browser installs no Chromium command (Raspberry Pi OS Trixie).
#
#   bash scripts/tests/kiosk-browser.test.sh
#
# Both scripts run for real with fakes on PATH (curl, pgrep, cage, sudo, apt)
# and a PATH that holds no real Chromium; nothing is installed or started.
#
# Version: 0.4.0

set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KIOSK="$(dirname "$HERE")/start-kiosk.sh"
BASH_BIN="$(command -v bash)"
INSTALL="$(dirname "$HERE")/installkb.sh"

PASS=0
FAIL=0
CASE=""
ok()   { PASS=$((PASS + 1)); }
bad()  { FAIL=$((FAIL + 1)); echo "FAIL [$CASE] $1"; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# The real tools the two scripts use, alone in a directory, so no Chromium
# installed on this machine is found on PATH.
TOOLS="$WORK/tools"
mkdir -p "$TOOLS"
for tool in id rm dirname; do
    src="$(command -v "$tool")" || { echo "no $tool on this machine"; exit 2; }
    ln -s "$src" "$TOOLS/$tool"
done

# A fresh directory of fakes for each case; LOG records what they were asked.
new_case() {
    CASE="$1"
    BIN="$WORK/$(echo "$CASE" | tr ' /,()' '_____')"
    mkdir -p "$BIN/home"
    LOG="$BIN/log"
    : > "$LOG"
    export LOG BIN
    printf '#!/bin/sh\necho "curl $*" >> "$LOG"\nexit 0\n' > "$BIN/curl"
    printf '#!/bin/sh\necho "pgrep $*" >> "$LOG"\nexit 1\n' > "$BIN/pgrep"
    printf '#!/bin/sh\necho "cage $*" >> "$LOG"\nexit 0\n' > "$BIN/cage"
    printf '#!/bin/sh\n"$@"\n' > "$BIN/sudo"
    # apt: "install -y NAME" for chromium-browser and chromium does what
    # FAKE_CB and FAKE_C say: "command:NAME" installs a command NAME and
    # succeeds, "nothing" succeeds and installs no command, "none" fails as a
    # package with no installation candidate does.
    cat > "$BIN/apt" <<'EOF'
#!/bin/sh
echo "apt $*" >> "$LOG"
[ "$1" = install ] || exit 0
for name in "$@"; do
    case "$name" in
        chromium-browser) what="$FAKE_CB" ;;
        chromium) what="$FAKE_C" ;;
        *) continue ;;
    esac
    case "$what" in
        command:*)
            printf '#!/bin/sh\nexit 0\n' > "$BIN/${what#command:}"
            /bin/chmod +x "$BIN/${what#command:}" ;;
        nothing) ;;
        *) echo "E: Package '$name' has no installation candidate" >&2; exit 100 ;;
    esac
done
exit 0
EOF
    /bin/chmod +x "$BIN"/*
}

browser() {
    printf '#!/bin/sh\nexit 0\n' > "$BIN/$1"
    /bin/chmod +x "$BIN/$1"
}

run() {
    OUT="$(HOME="$BIN/home" PATH="$BIN:$TOOLS" FAKE_CB="${FAKE_CB:-none}" FAKE_C="${FAKE_C:-none}" \
        "$BASH_BIN" "$1" 2>&1 </dev/null)"
    RC=$?
}

logged()     { if grep -qxF -- "$1" "$LOG"; then ok; else bad "$2 (log: $(tr '\n' '|' < "$LOG"))"; fi; }
not_logged() { if grep -qF -- "$1" "$LOG"; then bad "$2 (log: $(tr '\n' '|' < "$LOG"))"; else ok; fi; }
said()       { if printf '%s' "$OUT" | grep -qF -- "$1"; then ok; else bad "$2 (output: $OUT)"; fi; }
status()     { if [ "$RC" "$1" 0 ]; then ok; else bad "exit status $RC"; fi; }

# ── start-kiosk.sh ───────────────────────────────────────────────────────────
cage_runs() {
    if grep -q "^cage -- $1 --user-data-dir=" "$LOG"; then ok; else bad "cage does not run $1 (log: $(tr '\n' '|' < "$LOG"))"; fi
}

new_case "start-kiosk, chromium-browser only (Bookworm)"
browser chromium-browser
run "$KIOSK"
status -eq
cage_runs chromium-browser

new_case "start-kiosk, chromium only (Trixie)"
browser chromium
run "$KIOSK"
status -eq
cage_runs chromium

new_case "start-kiosk, both"
browser chromium-browser
browser chromium
run "$KIOSK"
status -eq
cage_runs chromium-browser

new_case "start-kiosk, neither"
run "$KIOSK"
status -ne
not_logged "cage" "cage is run without a browser"
said "neither chromium-browser nor chromium is installed" "no plain message"

# ── installkb.sh ─────────────────────────────────────────────────────────────
new_case "installkb, chromium-browser installs chromium-browser (Bookworm)"
FAKE_CB=command:chromium-browser run "$INSTALL"
status -eq
logged "apt install -y cage" "cage is not installed"
logged "apt install -y chromium-browser" "chromium-browser is not tried"
if grep -qx "apt install -y chromium" "$LOG"; then bad "chromium is installed as well"; else ok; fi

new_case "installkb, chromium-browser transitional, installs chromium (Trixie)"
FAKE_CB=command:chromium run "$INSTALL"
status -eq
logged "apt install -y chromium-browser" "chromium-browser is not tried"
if grep -qx "apt install -y chromium" "$LOG"; then bad "chromium is installed again"; else ok; fi

new_case "installkb, chromium-browser has no installation candidate"
FAKE_CB=none FAKE_C=command:chromium run "$INSTALL"
status -eq
logged "apt install -y chromium-browser" "chromium-browser is not tried first"
logged "apt install -y chromium" "chromium is not installed"

new_case "installkb, chromium-browser installs no command"
FAKE_CB=nothing FAKE_C=command:chromium run "$INSTALL"
status -eq
logged "apt install -y chromium" "chromium is not installed"

new_case "installkb, neither can be installed"
FAKE_CB=none FAKE_C=none run "$INSTALL"
status -ne
logged "apt install -y chromium" "chromium is not tried"
said "Neither chromium-browser nor chromium is installed" "no plain message"

new_case "installkb, both install but no command appears"
FAKE_CB=nothing FAKE_C=nothing run "$INSTALL"
status -ne
said "Neither chromium-browser nor chromium is installed" "no plain message"

echo "kiosk-browser: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
