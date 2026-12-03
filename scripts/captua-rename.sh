#!/bin/bash
# The rename record and the work both directions of the move between the
# dtk names and the captua names share: update.sh's rename phase moves a
# unit to the captua names, and rollback-update.sh moves it back. Sourced,
# never run, after scripts/captua-names.sh; the sourcing script sets
# PROJECT_ROOT, COMPOSE, DATABASE_NAME, DATABASE_USER and RENAME_KILL_AT. The
# durable writes both scripts use (state_write and the others) are defined
# here, below the record's description.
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
#   back <row> <state>   one line per reverse row (RENAME_BACK_ROWS), in
#                        order: pending, started or done; all of them, once
#                        the rollback has begun
#   backpaths <table>.<column>=<count>|skipped,...
#                        the stored paths the reverse paths row rewrites,
#                        counted before its transaction
#   backmemo removed     the reverse paths row removed the missing-records
#                        memo, which named manifests under the new directory
# The first write happens before the phase changes anything; every row is
# marked started before its work and done after it, so a power cut or a
# failure resumes at the first row not done, and a rollback reads which rows
# were done and what each found. A row that is not marked started, and finds
# both its old and its new names (or neither, where one is required),
# refuses, naming the row, and nothing further is changed; a row marked
# started finishes what it began.
#
# The way back. rollback-update.sh takes a unit from the captua names back
# to the dtk names through the reverse rows, in RENAME_BACK_ROWS's order,
# recorded on the same record's back lines with the same three states and
# the same rule for a row found mixed. A reverse row whose forward row is
# pending has nothing to reverse and is recorded done without work. The
# forward lines are kept as the phase left them; the reverse rows read them.
# The order is the forward one reversed, but for two moves: docker before
# state (the captua project's containers bind /var/lib/captua), and
# environment, systemd and files after checkout, which rollback-update.sh
# follows with the checkout of the version before, whose lockfile and
# install-system-helper.sh those rows use.
#   finish    captua disabled.
#   origin    the checkout's origin back to the record's origin line, when
#             the phase set it.
#   boot, kiosk
#             the boot toggle and the kiosk's login block back.
#   paths     the prefix /var/lib/captua/ replaced by /var/lib/dtk/ in the
#             four columns, in one transaction, as the role captua, and in
#             storage-override.json's projects_root; every value with the
#             new prefix, whether the phase rewrote it or this release's
#             backend wrote it.
#   database  the bootstrap role renamed back to the record's role line by
#             the temporary superuser's route, then DATABASE_USER in .env.
#   settings  the CAPTUA_ keys in .env and offsite.env back to DTK_, and the
#             new paths in their values back to the old ones.
#   volatile  the update page's files in /run under the new names removed.
#   docker    the captua project's containers removed.
#   state     /var/lib/captua, /var/log/captua and /etc/captua renamed back.
#             The record does not move.
#   checkout  /home/pi/captua renamed back, with git's safe.directory.
#   environment
#             the pixi environment installed again from the lockfile of the
#             version before, with the camera link and the gphoto2 build the
#             record's envpth and envgphoto2 lines name.
#   systemd, files
#             the units and installed files copied back under their old
#             names, the names in them mapped back; the new ones removed.
#   service   the old units enabled as the record's enabled line says.
#
# Version: 0.4.0

# The durable writes, shared by update.sh and rollback-update.sh (which runs
# from a copy of itself, beside which this file is kept). Each one leaves,
# after a power cut, either the old file or the new one, on disk, before the
# step it guards begins:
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
#               selectable (update.sh's take_dump).
# Non-zero on any failure.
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

RENAME_RECORD="/var/lib/captua-rename"
RENAME_ROWS="service docker checkout environment state volatile settings database paths systemd files kiosk boot origin finish"
RENAME_BACK_ROWS="finish origin boot kiosk paths database settings volatile docker state checkout environment systemd files service"
RENAME_TMP_ROLE="captua_rename_tmp"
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
RENAME_BACK_PATHS=""
RENAME_BACK_MEMO=""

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
#   env check|apply <file>... the DTK_ settings to CAPTUA_, and the paths
#                             in their values through the map on stdin;
#                             back-check|back-apply the CAPTUA_ ones to DTK_.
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
    # check|apply: DTK_ keys to CAPTUA_; back-check|back-apply: the reverse.
    src, dst = "DTK_", "CAPTUA_"
    if mode.startswith("back-"):
        mode, src, dst = mode[5:], "CAPTUA_", "DTK_"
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
            if key.startswith(src):
                todo = True
                new_key = dst + key[len(src):]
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

# rename_record_ok: the record is a regular file (lstat: not a symlink) of
# this user, mode 0600.
rename_record_ok() {
    python3 -c '
import os, stat, sys
st = os.lstat(sys.argv[1])
sys.exit(0 if stat.S_ISREG(st.st_mode) and st.st_uid == os.geteuid() and stat.S_IMODE(st.st_mode) == 0o600 else 1)' "$RENAME_RECORD" 2>/dev/null
}
rename_row_state() {
    local v="RENAME_ROW_$1"
    printf '%s' "${!v:-pending}"
}
rename_back_row() {
    local v="RENAME_BACK_$1"
    printf '%s' "${!v:-pending}"
}
# rename_read: the record, which exists, read into the RENAME_ variables;
# non-zero, with the reason printed, when it is not one this script reads.
rename_read() {
    local key rest
    if ! rename_record_ok || [ "$(head -n 1 "$RENAME_RECORD" 2>/dev/null)" != "captua-rename 1" ]; then
        echo "✗ $RENAME_RECORD, the record of the move to the captua names, is not one"
        echo "  this script reads (a regular file of this user, mode 0600, whose first"
        echo "  line is 'captua-rename 1'). Nothing has been changed. See:"
        echo "      sudo cat $RENAME_RECORD"
        return 1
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
            back)
                case " $RENAME_BACK_ROWS " in *" ${rest%% *} "*) ;; *) continue ;; esac
                printf -v "RENAME_BACK_${rest%% *}" '%s' "${rest#* }" ;;
            install) RENAME_INSTALL="$rest" ;;
            dump) RENAME_DUMP="$rest" ;;
            envkb) RENAME_ENV_KB="$rest" ;;
            envpth) RENAME_ENV_PTH="$rest" ;;
            envgphoto2) RENAME_ENV_GPHOTO2="$rest" ;;
            safedir) RENAME_SAFEDIR="$rest" ;;
            paths) RENAME_PATHS="$rest" ;;
            memo) RENAME_MEMO="$rest" ;;
            backpaths) RENAME_BACK_PATHS="$rest" ;;
            backmemo) RENAME_BACK_MEMO="$rest" ;;
        esac
    done < <(tail -n +2 "$RENAME_RECORD")
}
# rename_back_begun: a reverse row is not pending.
rename_back_begun() {
    local row
    for row in $RENAME_BACK_ROWS; do
        [ "$(rename_back_row "$row")" = pending ] || return 0
    done
    return 1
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
    if rename_back_begun; then
        for row in $RENAME_BACK_ROWS; do
            echo "back $row $(rename_back_row "$row")"
        done
    fi
    [ -z "$RENAME_BACK_PATHS" ] || echo "backpaths $RENAME_BACK_PATHS"
    [ -z "$RENAME_BACK_MEMO" ] || echo "backmemo $RENAME_BACK_MEMO"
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
rename_set_back() {
    local was
    was="$(rename_back_row "$1")"
    printf -v "RENAME_BACK_$1" '%s' "$2"
    if ! rename_write; then
        printf -v "RENAME_BACK_$1" '%s' "$was"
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

rename_docker() {
    # "old-project new-project old-image new-image"
    local p i
    p="$(names_of docker | sed -n 's/^name: \([^|]*\)|name: \(.*\)$/\1 \2/p' | head -n 1)"
    i="$(names_of docker | grep -v '^name: ' | head -n 1)"
    printf '%s %s %s\n' "$p" "${i%%|*}" "${i#*|}"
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

# rename_checkout_paths_count before|row [<prefix>]: the stored values under
# the old checkout path (or <prefix>). before: from the old stack's database,
# when it runs (exit 3 when it does not); row: from the captua project's.
rename_checkout_paths_count() {
    local side=old tables rc prefix="${2:-$(captua_name_old /home/pi/captua)/}"
    [ "$1" = before ] || side=new
    if [ "$side" = old ]; then
        [ "$(rename_row_state database)" != done ] || return 3
        rc=0; RENAME_OLD_DB="$(rename_old_db)" || rc=$?
        [ "$rc" -eq 0 ] || return "$rc"
    fi
    tables="$(rename_paths_tables "$side")" || return 5
    # shellcheck disable=SC2086
    rename_paths_sql count "$prefix" - $tables | rename_db_psql "$side" || return 5
}

# rename_paths_overflow before|row [<from> <to>]: "<table>.<column>: <rows>"
# for each column holding values that would not fit once rewritten from the
# old data directory's prefix to the new one's (or <from> to <to>); exit
# statuses as rename_checkout_paths_count: 3 the database row done or no old
# database running (from the listing), 4 the listing failed, 5 a query
# failed.
rename_paths_overflow() {
    local side=old tables out rc from="${2:-$(captua_name_old /var/lib/captua)/}" to="${3:-/var/lib/captua/}"
    [ "$1" = before ] || side=new
    if [ "$side" = old ]; then
        [ "$(rename_row_state database)" != done ] || return 3
        rc=0; RENAME_OLD_DB="$(rename_old_db)" || rc=$?
        [ "$rc" -eq 0 ] || return "$rc"
    fi
    tables="$(rename_paths_tables "$side")" || return 5
    # shellcheck disable=SC2086
    out="$(rename_paths_sql overflow "$from" "$to" $tables | rename_db_psql "$side")" || return 5
    printf '%s\n' "$out" | awk -F= '$2 != "" && $2 != 0 { print $1 ": " $2 }'
}
# ── The rows both directions run. ──────────────────────────────────────────
# rename_forget_units <unit>...: units whose files the systemd row removed,
# cleared from systemd's memory once it has reloaded: the secrets oneshot's
# remaining state stopped (nothing of it runs), then any failed state reset.
# A failure leaves only a listing, and is ignored.
rename_forget_units() {
    local u
    for u in "$@"; do
        case "$u" in *-secrets.service) systemctl stop "$u" >/dev/null 2>&1 || true ;; esac
        systemctl reset-failed "$u" >/dev/null 2>&1 || true
    done
}
# The names, the units and the checks both directions read. rename_refuse,
# which rename_disk_check calls, is the sourcing script's: it prints its
# lines and ends the run with nothing changed.
RENAME_ORIGIN="https://github.com/UCSB-AMPLab/captua.git"
RENAME_THD_DROPIN="/etc/systemd/system/triggerhappy.service.d/run-as-root.conf"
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
rename_boot_pair() {
    printf '%s|%s\n' "$(captua_name_old /boot/firmware/captua-no-kiosk)" /boot/firmware/captua-no-kiosk
}
rename_unit_pairs() { names_of unit --abs; }
rename_unit_names() { names_of unit | grep -v '^/'; }
rename_helper_new() {
    case "$1" in
        /usr/local/bin/captua-system-helper|/etc/sudoers.d/captua-system-helper|/usr/local/share/captua-update-page) return 0 ;;
    esac
    return 1
}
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
rename_origin_is_old() {
    printf '%s\n' "$1" | grep -Eqx '(https://github\.com/|git@github\.com:|ssh://git@github\.com/)UCSB-AMPLab/digitization-toolkit-software(\.git)?/?'
}
# rename_checkout_pair: "<old> <new>", the checkout's two paths.
rename_checkout_pair() {
    printf '%s %s\n' "$(captua_name_old /home/pi/captua)" /home/pi/captua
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
# rename_dir_pairs fwd|back: "old|new" pairs on stdin as "from|to" for the
# direction: unchanged forward, swapped back.
rename_dir_pairs() {
    if [ "$1" = back ]; then
        sed 's/^\([^|]*\)|\([^|]*\)$/\2|\1/'
    else
        cat
    fi
}
# rename_move_state fwd|back: the state directories renamed, each in one
# rename on its own filesystem, from one set of names to the other.
rename_move_state() {
    local pair o n
    while IFS= read -r pair; do
        o="${pair%%|*}"; n="${pair#*|}"
        rename_present "$o" || continue
        rename_absent "$n" || { echo "✗ Both $o and $n exist."; return 1; }
        rename_py rename "$o" "$n" || { echo "✗ Could not rename $o to $n."; return 1; }
        echo "    $o → $n"
        rename_kill_point state:first
    done < <(rename_state_pairs | rename_dir_pairs "$1")
}
# rename_roles: "<old> <new>", the bootstrap role before the phase (the
# record's role line, else the map's) and after it.
rename_roles() {
    local pair old
    pair="$(names_of db-role | head -n 1)"
    old="${RENAME_ROLE:-}"
    [ -n "$old" ] && [ "$old" != - ] || old="${pair%%|*}"
    printf '%s %s\n' "$old" "${pair#*|}"
}
# rename_db_up: the database container up under COMPOSE's project, ready.
rename_db_up() {
    local i
    $COMPOSE up -d db
    for i in $(seq 1 30); do
        $COMPOSE exec -T db pg_isready -d "$DATABASE_NAME" >/dev/null 2>&1 && return 0
        if [ "$i" -eq 30 ]; then echo "✗ The database did not become ready after 60s."; return 1; fi
        sleep 2
    done
}
# rename_role_move <from> <to>: the database's bootstrap role (pg_authid OID
# 10) renamed from <from> to <to> by ALTER ROLE through a temporary
# superuser, since a session cannot rename its own role; then the temporary
# superuser dropped and DATABASE_USER in .env set to <to>. A run cut at any
# point is resumed: OID 10 is read again as whichever of the roles answers.
rename_role_move() {
    local from="$1" to="$2" as role env_user tmp_exists
    # As this run read it from .env (sourced), not as the file spells it.
    env_user="$DATABASE_USER"
    if ! read -r as role < <(rename_oid10 "$env_user" "$from" "$to" "$RENAME_TMP_ROLE"); then
        echo "✗ Could not connect to the database as $env_user, $from, $to or $RENAME_TMP_ROLE."
        return 1
    fi
    if [ "$role" = "$from" ] && [ "$from" != "$to" ]; then
        if [ "$env_user" != "$from" ]; then
            echo "✗ The database's bootstrap role is $from, and .env names $env_user."
            return 1
        fi
        tmp_exists="$(rename_psql "$as" "SELECT 1 FROM pg_roles WHERE rolname = '$RENAME_TMP_ROLE'")" || return 1
        if [ "$tmp_exists" != 1 ]; then
            rename_psql "$as" "CREATE ROLE $RENAME_TMP_ROLE WITH SUPERUSER LOGIN" >/dev/null || return 1
        fi
        rename_kill_point role:created
        rename_psql "$RENAME_TMP_ROLE" "ALTER ROLE \"$from\" RENAME TO \"$to\"" >/dev/null || return 1
        rename_kill_point role:renamed
        read -r as role < <(rename_oid10 "$to" "$RENAME_TMP_ROLE") || return 1
    fi
    if [ "$role" != "$to" ]; then
        echo "✗ The database's bootstrap role is $role, neither $from nor $to."
        return 1
    fi
    tmp_exists="$(rename_psql "$to" "SELECT 1 FROM pg_roles WHERE rolname = '$RENAME_TMP_ROLE'")" || return 1
    if [ "$tmp_exists" = 1 ]; then
        rename_psql "$to" "DROP ROLE $RENAME_TMP_ROLE" >/dev/null || return 1
    fi
    if [ "$env_user" != "$to" ]; then
        rename_py envset "$PROJECT_ROOT/.env" DATABASE_USER "$to" || return 1
    fi
    DATABASE_USER="$to"
    echo "    role $from → $to"
}
# rename_paths_move fwd|back: the stored paths from one data directory's
# prefix to the other's, with the data directory at /var/lib/captua (after
# the state row forward, before it back): the four columns in one
# transaction as DATABASE_USER, then storage-override.json's projects_root,
# then the missing-records memo removed when it names the prefix left. A
# value under the checkout's path (forward the old one, back the new one) is
# not rewritten, and refuses: the checkout moves at another row.
rename_paths_move() {
    local dir="$1" tables pairs out c old new co f d who where
    if [ "$dir" = back ]; then
        old=/var/lib/captua/; new="$(captua_name_old /var/lib/captua)/"
        co=/home/pi/captua/; who="this rollback"; where=new
    else
        old="$(captua_name_old /var/lib/captua)/"; new=/var/lib/captua/
        co="$(captua_name_old /home/pi/captua)/"; who="this update"; where=old
    fi
    tables="$(rename_paths_tables new)" || { echo "✗ Could not read the database's tables."; return 1; }
    c="$(rename_checkout_paths_count row "$co")" || { echo "✗ Could not count the stored paths under the $where checkout."; return 1; }
    if [ "$c" != 0 ]; then
        echo "✗ $c stored image path(s) begin with $co, which $who does"
        echo "  not rewrite. Find out where those files are before going on."
        return 1
    fi
    c="$(rename_paths_overflow row "$old" "$new")" || { echo "✗ Could not check the stored paths' lengths."; return 1; }
    if [ -n "$c" ]; then
        echo "✗ Stored image paths would pass their column's length once rewritten:"
        printf '%s\n' "$c" | sed 's/^/      /'
        echo "  Shorten those paths (rename the project or volume) before going on."
        return 1
    fi
    # The counts, before the transaction, once: a run cut after the commit
    # finds nothing to change and keeps them.
    if { [ "$dir" = fwd ] && [ -z "$RENAME_PATHS" ]; } || { [ "$dir" = back ] && [ -z "$RENAME_BACK_PATHS" ]; }; then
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
        if [ "$dir" = back ]; then RENAME_BACK_PATHS="$pairs"; else RENAME_PATHS="$pairs"; fi
        rename_write || return 1
    fi
    rename_kill_point paths:before
    # shellcheck disable=SC2086
    out="$(rename_paths_sql update "$old" "$new" $tables | rename_db_psql new)" \
        || { echo "✗ The transaction that rewrites the stored paths failed; nothing in it was changed."; return 1; }
    printf '%s\n' "$out" | sed 's/^/    /'
    # The data directory under whichever name it has: the paths row runs with
    # it at /var/lib/captua, and the rollback again after a restore, at
    # /var/lib/dtk.
    d=/var/lib/captua
    rename_present "$d" || d="$(captua_name_old /var/lib/captua)"
    f="$d/storage-override.json"
    if rename_present "$f"; then
        rename_py jsonprefix "$f" projects_root "${old%/}" "${new%/}" \
            || { echo "✗ Could not rewrite $f."; return 1; }
    fi
    # The backend's memo of captures found in no manifest holds each
    # manifest's absolute path in its fingerprint (app/core/volume_layout.py,
    # _manifest_fingerprint), which no longer matches once the paths move; the
    # backend searches every manifest again when the memo is absent. One that
    # names the prefix left is removed, and the record says so.
    f="$d/volume-layout.missing-records"
    if rename_present "$f" && grep -qF "$old" "$f" 2>/dev/null; then
        state_remove "$f" || { echo "✗ Could not remove $f."; return 1; }
        if [ "$dir" = back ]; then RENAME_BACK_MEMO=removed; else RENAME_MEMO=removed; fi
        rename_write || return 1
        echo "    $f removed (it named manifests under $old)"
    fi
}

# ── The reverse rows. ──────────────────────────────────────────────────────
# The forward functions with their pairs swapped where they serve; the
# installed files and units are copied back through the name map reversed.
# rename_text_map_back: rename_text_map with each pair swapped; of the old
# names that share one new name (dtk-storage and dtk-system-helper), the one
# spelled as the new name is.
rename_text_map_back() {
    local pair o n f
    rename_text_map | while IFS='|' read -r o n f; do
        case "$o" in *dtk-storage*) continue ;; esac
        printf '%s|%s%s\n' "$n" "$o" "${f:+|$f}"
    done
}
# rename_copy_back <new> <old>: <old> written from <new>, its names mapped back.
rename_copy_back() {
    rename_text_map_back | rename_py copymap "$1" "$2"
}
# rename_was_present <old>: the record lists <old> as present before the phase.
rename_was_present() {
    printf '%s' "$RENAME_FILES" | grep -qxF -- "$1"
}
rename_volatile_new() {
    printf '%s\n' /run/captua-update-page /run/captua-update-page.lock /run/captua-update-page.wanted
}
# rename_back_detect <row>: done, todo, or "mixed: <why>", for the way back.
rename_back_detect() {
    local row="$1" started st rc o n
    started="$(rename_back_row "$row")"
    case "$row" in
        finish|origin|kiosk|paths|database|volatile|environment|service) echo todo ;;
        boot) rename_boot_pair | rename_dir_pairs back | rename_pairs_state "$started" ;;
        settings)
            rc=0; st="$(rename_path_map | rename_dir_pairs back | rename_py env back-check "$PROJECT_ROOT/.env" \
                    /var/lib/captua/offsite.env "$(captua_name_old /var/lib/captua)/offsite.env" 2>&1)" || rc=$?
            if [ "$rc" -eq 3 ]; then
                echo "mixed: a setting is under both its CAPTUA_ and its DTK_ name, with different values: $st"
            elif [ "$rc" -ne 0 ]; then
                echo "mixed: the settings files could not be read ($(printf '%s' "$st" | tail -n 1))"
            else
                echo "$st"
            fi ;;
        docker)
            if ! docker image inspect "$(rename_docker | cut -d' ' -f3):latest" >/dev/null 2>&1; then
                echo "mixed: $(rename_docker | cut -d' ' -f3):latest, the image the old version runs, is not on this unit"
            else
                echo todo
            fi ;;
        state) rename_state_pairs | rename_dir_pairs back | rename_pairs_state "$started" /var/lib/captua ;;
        checkout)
            read -r o n < <(rename_checkout_pair)
            if rename_present "$o" && rename_present "$n"; then
                echo "mixed: both $o and $n exist"
            elif rename_present "$n"; then
                echo todo
            elif rename_present "$o"; then
                echo done
            else
                echo "mixed: neither $o nor $n exists"
            fi ;;
        systemd) rename_unit_pairs | rename_dir_pairs back | rename_pairs_state "$started" ;;
        files) names_of installed-file --abs | grep -v dtk-storage | rename_dir_pairs back | rename_pairs_state "$started" ;;
    esac
}
rename_back_finish() {
    [ "$(rename_unit_enabled captua.service)" != enabled ] || systemctl disable captua.service >/dev/null 2>&1 \
        || { echo "✗ Could not disable captua.service."; return 1; }
}
rename_back_origin() {
    local url
    url="$(run_as_repo_owner git -C "$PROJECT_ROOT" config --get remote.origin.url 2>/dev/null || true)"
    if [ "$url" = "$RENAME_ORIGIN" ] && rename_origin_is_old "$RENAME_ORIGIN_OLD"; then
        run_as_repo_owner git -C "$PROJECT_ROOT" remote set-url origin "$RENAME_ORIGIN_OLD" \
            || { echo "✗ Could not set the checkout's origin back to $RENAME_ORIGIN_OLD."; return 1; }
    fi
}
rename_back_boot() {
    local o
    o="$(captua_name_old /boot/firmware/captua-no-kiosk)"
    rename_present /boot/firmware/captua-no-kiosk || return 0
    rename_py rename /boot/firmware/captua-no-kiosk "$o"
}
rename_back_kiosk() {
    if [ -f "$RENAME_PROFILE" ]; then
        rename_py sub "$RENAME_PROFILE" /boot/firmware/captua-no-kiosk "$(captua_name_old /boot/firmware/captua-no-kiosk)" || return 1
        rename_py sub "$RENAME_PROFILE" /home/pi/captua/ "$(captua_name_old /home/pi/captua)/" || return 1
    fi
    if [ -f "$RENAME_THD_DROPIN" ]; then
        rename_py sub "$RENAME_THD_DROPIN" /usr/local/sbin/captua-thd-sync "$(captua_name_old /usr/local/sbin/captua-thd-sync)" || return 1
    fi
}
rename_back_paths() {
    rename_db_up || return 1
    rename_paths_move back
}
rename_back_database() {
    local old new
    read -r old new < <(rename_roles)
    rename_db_up || return 1
    rename_role_move "$new" "$old"
}
rename_back_settings() {
    rename_path_map | rename_dir_pairs back | rename_py env back-apply "$PROJECT_ROOT/.env" /var/lib/captua/offsite.env
}
rename_back_volatile() {
    local f
    while IFS= read -r f; do
        rename_present "$f" || continue
        rm -rf "$f" || { echo "✗ Could not remove $f."; return 1; }
    done < <(rename_volatile_new)
}
# The captua project's containers removed (they bind /var/lib/captua), and
# the captua-frontend:latest tag (the forward docker row refuses it beside a
# different dtk-frontend:latest); the dtk-frontend tags the phase kept serve
# the old version.
rename_back_docker() {
    local new_p new_i left
    read -r _ new_p _ new_i < <(rename_docker)
    $COMPOSE down --remove-orphans >/dev/null 2>&1 || true
    if ! left="$(docker ps -aq --filter "label=com.docker.compose.project=$new_p" 2>/dev/null)"; then
        echo "✗ Docker does not answer (docker ps failed) after removing the $new_p containers."
        return 1
    fi
    if [ -n "$left" ]; then
        echo "✗ The containers of the $new_p compose project could not all be removed."
        return 1
    fi
    if docker image inspect "$new_i:latest" >/dev/null 2>&1; then
        docker image rm "$new_i:latest" >/dev/null 2>&1 || { echo "✗ Could not remove the tag $new_i:latest."; return 1; }
    fi
}
rename_back_state() { rename_move_state back; }
# The checkout renamed back, and git's safe.directory entries with it; the
# caller goes on from the old path.
rename_back_checkout() {
    local o n root=0 owner=0
    read -r o n < <(rename_checkout_pair)
    if rename_present "$n"; then
        rename_absent "$o" || { echo "✗ Both $o and $n exist."; return 1; }
        rename_py rename "$n" "$o" || { echo "✗ Could not rename $n to $o."; return 1; }
        echo "    $n → $o"
    fi
    case ",$RENAME_SAFEDIR," in *",root=1,"*) root=1 ;; esac
    case ",$RENAME_SAFEDIR," in *",owner=1,"*) owner=1 ;; esac
    rename_safe_directory "$root" "$n" "$o" || { echo "✗ Could not update git's safe.directory for root."; return 1; }
    rename_safe_directory "$owner" "$n" "$o" run_as_repo_owner || { echo "✗ Could not update git's safe.directory for the checkout's owner."; return 1; }
}
# The backend's environment installed from the lockfile of the code checked
# out, as the checkout's owner, as an update installs it: this reverse row,
# and an ordinary rollback whose restored lock differs from the one the
# update installed (rollback-update.sh). It needs the network for any
# package missing from pixi's cache.
install_backend_env() {
    ( cd "$PROJECT_ROOT/backend" && run_as_user "$PIXI_BIN" install --locked )
}
# The environment installed again from the lockfile of the code checked out
# (the version before the phase), with what the record says it held beyond
# the lockfile: the same commands as scripts/provision-backend-env.sh, which
# that version's checkout does not carry.
rename_back_environment() {
    local envs="$PROJECT_ROOT/backend/.pixi/envs"
    if rename_present "$envs"; then
        rm -rf "$envs" || { echo "✗ Could not remove $envs."; return 1; }
    fi
    echo "    installing the backend's environment at $PROJECT_ROOT/backend..."
    install_backend_env || { echo "✗ pixi install failed at $PROJECT_ROOT/backend."; return 1; }
    if [ "$RENAME_ENV_PTH" = yes ]; then
        ( cd "$PROJECT_ROOT/backend" && run_as_user "$PIXI_BIN" run setup-camera-link ) \
            || { echo "✗ Could not link the system camera libraries into the environment."; return 1; }
    fi
    if [ "$RENAME_ENV_GPHOTO2" = source ]; then
        ( cd "$PROJECT_ROOT/backend" && run_as_user "$PIXI_BIN" run python -m pip install \
            --no-deps --no-binary gphoto2 --force-reinstall "gphoto2==2.6.4" ) \
            || { echo "✗ Could not build python-gphoto2 from source in the environment."; return 1; }
    fi
}
# The units back under their old names (copied, names mapped back), the new
# ones disabled and removed. Enabling the old ones is the service row's.
rename_back_systemd() {
    local pair o n
    while IFS= read -r pair; do
        o="${pair%%|*}"; n="${pair#*|}"
        rename_present "$n" || continue
        if rename_absent "$o"; then
            rename_copy_back "$n" "$o" || { echo "✗ Could not install $o."; return 1; }
        fi
    done < <(rename_unit_pairs)
    while IFS= read -r pair; do
        systemctl disable "${pair#*|}" >/dev/null 2>&1 || true
    done < <(rename_unit_names)
    while IFS= read -r pair; do
        n="${pair#*|}"
        rename_present "$n" || continue
        rm -rf "$n" || { echo "✗ Could not remove $n."; return 1; }
        echo "    $n → ${pair%%|*}"
    done < <(rename_unit_pairs)
    systemctl daemon-reload
    # shellcheck disable=SC2046
    rename_forget_units $(rename_unit_names | cut -d'|' -f2)
}
# The installed files back: the version's own install-system-helper.sh when
# its checkout has one, then a copy, names mapped back, of each file the
# record lists and that is still missing; the new ones removed.
rename_back_files() {
    local pair o n
    if [ -x "$PROJECT_ROOT/scripts/install-system-helper.sh" ] && rename_present /usr/local/bin/captua-system-helper; then
        "$PROJECT_ROOT/scripts/install-system-helper.sh" || { echo "✗ install-system-helper.sh failed."; return 1; }
    fi
    while IFS= read -r pair; do
        o="${pair%%|*}"; n="${pair#*|}"
        rename_present "$n" && rename_absent "$o" && rename_was_present "$o" || continue
        rename_copy_back "$n" "$o" || { echo "✗ Could not install $o."; return 1; }
    done < <(names_of installed-file --abs)
    while IFS= read -r pair; do
        n="${pair#*|}"
        rename_present "$n" || continue
        rm -rf "$n" || { echo "✗ Could not remove $n."; return 1; }
        echo "    $n → ${pair%%|*}"
    done < <(names_of installed-file --abs | sort -t '|' -k2,2 -u)
}
# The old units enabled as the record says they were, the mDNS alias started
# again where it ran; the old main unit is started by the rollback.
rename_back_service() {
    local pair o
    while IFS= read -r pair; do
        o="${pair%%|*}"
        case ",$RENAME_ENABLED," in *",$o,"*) ;; *) continue ;; esac
        systemctl enable "$o" >/dev/null 2>&1 || { echo "✗ Could not enable $o."; return 1; }
    done < <(rename_unit_names)
    o="$(captua_name_old captua-mdns-alias.service)"
    case ",$RENAME_ACTIVE," in *",$o,"*) systemctl restart "$o" >/dev/null 2>&1 || true ;; esac
}
# rename_back <row>...: the reverse rows named, in the order given, from
# the first not done; each marked started before its work and done after
# it, its writes synced first. A row whose forward row is pending is
# recorded done. Non-zero, the row named, when one is found mixed or fails.
rename_back() {
    local row st
    for row in "$@"; do
        [ "$(rename_back_row "$row")" != done ] || continue
        if [ "$(rename_row_state "$row")" = pending ]; then
            rename_set_back "$row" done || return 1
            continue
        fi
        st="$(rename_back_detect "$row")"
        case "$st" in
            mixed:*) echo "✗ The move back to the dtk names stopped at its $row row: ${st#mixed: }."; return 1 ;;
        esac
        rename_set_back "$row" started || return 1
        echo "  • $row"
        if ! "rename_back_$row"; then
            echo "✗ The move back to the dtk names stopped at its $row row."
            return 1
        fi
        rename_kill_point "back:$row"
        sync
        rename_set_back "$row" done || return 1
    done
}
# rename_back_mixed: "<row>: <why>" for the first reverse row not done that
# is found mixed now; non-zero when there is none. The rollback asks before
# its first change.
rename_back_mixed() {
    local row st
    for row in $RENAME_BACK_ROWS; do
        [ "$(rename_back_row "$row")" != done ] || continue
        [ "$(rename_row_state "$row")" != pending ] || continue
        st="$(rename_back_detect "$row")"
        case "$st" in mixed:*) printf '%s: %s\n' "$row" "${st#mixed: }"; return 0 ;; esac
    done
    return 1
}
