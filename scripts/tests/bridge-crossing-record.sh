#!/bin/bash
# The bridge release's own writer of the crossing record, for the suites
# that build crossed-state fixtures (update-crossed.test.sh), so that a
# fixture has the bytes a unit has after a real crossing: no rewrite of the
# body, no added or missing newline. Sourced, not run.
#
# Everything below the marker is copied verbatim from the bridge release,
#   git show 0f4b969:scripts/update.sh, lines 945-1004
# (CROSS_PY_CHECK, crossing_record_ok, crossing_record and
# crossing_record_remove). It reads CROSS_RECORD and the CROSS_* variables
# the bridge sets (CROSS_ROOT, CROSS_ROOT_ID, CROSS_NEW, CROSS_NEW_ID,
# CROSS_PRE_DIR, CROSS_OLD, CROSS_TARGET, CROSS_FLAG, CROSS_SERVICE); the
# caller sets them. Do not edit the copied part: refresh it from the bridge
# commit instead.
#
# Version: 0.4.0

# ---- verbatim from 0f4b969:scripts/update.sh:945-1004 ----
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

# crossing_record <step>: write the record at <step> from the CROSS_*
# variables, durably: a fresh temporary file in the record's directory
# (created exclusively, 0600), fsynced, renamed over the record, then the
# directory fsynced. crossing_record_remove removes it the same way.
crossing_record() {
    python3 -c "$CROSS_PY_CHECK"'
path, body = sys.argv[1], sys.argv[2]
d = os.path.dirname(path)
dir_ok(d, True)
if os.path.lexists(path):
    file_ok(path)
tmp = path + ".tmp"
if os.path.lexists(tmp):
    os.unlink(tmp)
fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
try:
    os.fchmod(fd, 0o600)
    os.write(fd, body.encode())
    os.fsync(fd)
finally:
    os.close(fd)
os.rename(tmp, path)
dfd = os.open(d, os.O_RDONLY)
os.fsync(dfd)
os.close(dfd)
' "$CROSS_RECORD" "$(printf 'captua-crossing 6\nstep %s\nroot %s\nrootid %s\nnew %s\nnewid %s\npre %s\nold %s\ntarget %s\nflag %s\nservice %s\n' \
        "$1" "$CROSS_ROOT" "$CROSS_ROOT_ID" "$CROSS_NEW" "$CROSS_NEW_ID" "$CROSS_PRE_DIR" "$CROSS_OLD" "$CROSS_TARGET" "${CROSS_FLAG:-none}" "${CROSS_SERVICE:-untouched}")"
}
crossing_record_remove() {
    python3 -c "$CROSS_PY_CHECK"'
path = sys.argv[1]
dir_ok(os.path.dirname(path), False)
if os.path.lexists(path):
    file_ok(path)
    os.unlink(path)
dfd = os.open(os.path.dirname(path), os.O_RDONLY)
os.fsync(dfd)
os.close(dfd)
' "$CROSS_RECORD"
}
# ---- end of the verbatim copy ----
