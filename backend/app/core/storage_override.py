"""
Persistent override for the active projects storage path.

Stored in /var/lib/captua/storage-override.json so it survives backend restarts
without requiring an env var change or service restart.

A missing override file means "no override" and is normal. An override file that
exists but cannot be read raises StorageOverrideError from the low-level reader;
callers use get_storage_override_or_fallback to log it and revert to internal
storage rather than let one corrupt file 500 the whole app.

An override file that can be read is kept as the projects root even when the
path it names is not usable (the drive is not mounted, or the directory is
gone). Falling back to internal storage then would put new work on the SD card
while the rest of the project is on the drive. Instead, everything that writes
into the projects tree gets its root from writable_projects_dir, which raises
StorageUnavailableError for such a root.

Version: 0.3.1
"""
import json
import logging
import os
import stat
from pathlib import Path
from typing import Optional

logger = logging.getLogger(__name__)

_OVERRIDE_FILE = Path("/var/lib/captua/storage-override.json")


class StorageOverrideError(RuntimeError):
    """Raised when the storage override file exists but cannot be read or parsed (e.g. a power-cut truncation), so a corrupt file surfaces as an error instead of a silent fallback to the internal SD."""


def get_storage_override() -> str | None:
    """Return the persisted projects_root path, or None if no override is set"""
    if not _OVERRIDE_FILE.exists():
        return None
    try:
        data = json.loads(_OVERRIDE_FILE.read_text(encoding="utf-8"))
        value = data.get("projects_root")
    except Exception as e:
        logger.error("Storage override file %s is unreadable: %s", _OVERRIDE_FILE, e)
        raise StorageOverrideError(
            f"[ERROR] Storage override file '{_OVERRIDE_FILE}' exists but is unreadable; the active storage path is unknown. Re-activate the storage drive or clear the override."
        ) from e
    return str(value) if value else None


def get_storage_override_or_fallback() -> tuple[str | None, bool]:
    """Return (override_path_or_None, corrupt). Never raises: a corrupt override file is logged and reported as corrupt=True so callers fall back to internal storage instead of turning every request into a 500."""
    try:
        return get_storage_override(), False
    except StorageOverrideError:
        logger.error("[ERROR] Storage override unreadable; falling back to internal storage")
        return None, True


def set_storage_override(projects_root: str) -> None:
    """Persist projects_root as the active storage path, durably.

    Writes via temp file + fsync + atomic replace so a power cut mid-write leaves either the old file or the complete new one, never a truncated one.
    """
    from capture.utils import atomic_write  # lazy import avoids an import cycle via config

    _OVERRIDE_FILE.parent.mkdir(parents=True, exist_ok=True)
    payload = json.dumps({"projects_root": projects_root}, indent=2)
    atomic_write(_OVERRIDE_FILE, lambda tmp: Path(tmp).write_text(payload, encoding="utf-8"))


def clear_storage_override() -> None:
    """Remove the override - app reverts to default DATA_DIR/projects path."""
    try:
        _OVERRIDE_FILE.unlink(missing_ok=True)
    except Exception:
        logger.exception("[ERROR] Failed to clear storage override")


# ---------------------------------------------------------------------------
# The projects folder on a drive
# ---------------------------------------------------------------------------
#
# A drive's projects folder is named captua-projects or dtk-projects. A drive
# with neither gets captua-projects; a drive with both is refused, because which
# of the two holds the drive's projects cannot be told. scripts/captua-system-helper
# (prepare-projects) applies the same rule and holds the same two names.

PROJECTS_DIR_NAMES = ("captua-projects", "dtk-projects")
NEW_PROJECTS_DIR_NAME = PROJECTS_DIR_NAMES[0]

PROJECTS_DIR_CONFLICT_MESSAGE = (
    "The drive has both a captua-projects folder and a dtk-projects folder, so the folder that holds "
    "its projects cannot be told. Keep one of the two, then activate the drive again."
)


PROJECTS_DIR_CHANGED_MESSAGE = (
    "The drive's projects folder changed while the drive was being activated. Activate the drive again."
)

PROJECTS_DIR_UNWRITABLE_MESSAGE = (
    "The drive's projects folder cannot be written. Make the folder writable, or use another drive, "
    "then activate the drive again."
)


class ProjectsDirConflict(RuntimeError):
    """The drive has a projects folder under both names. The message is meant for the operator."""


def projects_dir_on_drive(mount: Path) -> Path:
    """The projects folder on the drive at `mount`: `<mount>/<name>`.

    The name is the one of PROJECTS_DIR_NAMES that exists in `mount`, or
    NEW_PROJECTS_DIR_NAME when neither does. An entry of either name counts,
    a symlink included, dangling or not. Raises ProjectsDirConflict when
    both exist. Nothing is created here.
    """
    mount = Path(mount)
    present = [name for name in PROJECTS_DIR_NAMES if os.path.lexists(mount / name)]
    if len(present) > 1:
        raise ProjectsDirConflict(PROJECTS_DIR_CONFLICT_MESSAGE)
    return mount / (present[0] if present else NEW_PROJECTS_DIR_NAME)


class StorageUnavailableError(RuntimeError):
    """The storage override names a projects root that cannot be written to.

    The message is meant for the operator. The app answers it with 503.
    """


def _internal_device() -> int:
    """Device number of the root filesystem, which holds the internal SD card's storage."""
    return os.stat("/").st_dev


def _same_device_as_internal(st: os.stat_result) -> bool:
    return st.st_dev == _internal_device()


def override_root_problem(root: Path) -> Optional[str]:
    """Why an override root cannot take writes, or None if it can.

    The root must be an existing directory on a filesystem other than the root
    one. The check compares device numbers rather than calling
    os.path.ismount: activation stores `<mount point>/<projects folder>`
    (projects_dir_on_drive), and
    accepts any existing directory as the mount point, so the root itself is
    never a mount point and its parent need not be one either. A directory with
    the root filesystem's device number is on the SD card, whatever its path,
    which is the case of a mount point with no drive mounted on it.

    The root is resolved first, so a root reached through a symlink is judged
    by the directory it leads to.
    """
    root = Path(root).resolve()
    try:
        st = os.stat(root)
    except OSError:
        return "The storage drive set for projects is not available. Connect and activate the drive, or revert to internal storage, then try again."
    if not stat.S_ISDIR(st.st_mode):
        return "The storage path set for projects is not a directory. Activate the drive again, or revert to internal storage, then try again."
    if _same_device_as_internal(st):
        return "The storage path set for projects is not on a mounted drive. Connect and activate the drive, or revert to internal storage, then try again."
    return None


def projects_root_refusal(settings=None) -> Optional[str]:
    """Why the active projects root cannot take writes, or None if it can.

    None with no override (or an unreadable one); otherwise
    override_root_problem of the override's root."""
    override, _corrupt = get_storage_override_or_fallback()
    if not override:
        return None
    return override_root_problem(Path(override))


def refuse_writes_under_unusable_root(paths) -> None:
    """Raise StorageUnavailableError if any of `paths` lies under an override
    root that cannot take writes.

    For writers that work beside an existing file (a thumbnail next to its
    source) rather than building a path through
    writable_projects_dir. A path outside the override root, such as an upload
    under the data directory, is not affected. Containment is judged on
    resolved paths, the root's and each path's, so a symlink on either side
    cannot place a file outside the root that is inside it on disk (callers
    often pass a path already resolved by resolve_within_storage).
    """
    override, _corrupt = get_storage_override_or_fallback()
    if not override:
        return
    root = Path(override).resolve()
    for p in paths:
        if Path(p).resolve().is_relative_to(root):
            problem = override_root_problem(root)
            if problem:
                logger.error("Storage override root %s refused for writing beside %s: %s", root, p, problem)
                raise StorageUnavailableError(problem)
            return


def writable_projects_dir(settings=None) -> Path:
    """The projects root to write into; raises StorageUnavailableError if it is not usable.

    With no override (or an unreadable override file, which falls back to
    internal storage as get_storage_override_or_fallback describes) this is the
    default root of `settings` (the app's settings when not given), unchecked.
    With an override, the override's root is returned only if
    override_root_problem finds nothing wrong with it. Nothing is created here.
    """
    if settings is None:
        from app.core.config import settings

    override, _corrupt = get_storage_override_or_fallback()
    if not override:
        return settings.default_projects_dir
    root = Path(override)
    problem = override_root_problem(root)
    if problem:
        logger.error("Storage override root %s refused for writing: %s", root, problem)
        raise StorageUnavailableError(problem)
    return root


def projects_root_usage(settings=None):
    """The disk usage of the file system that holds the active projects root: (usage, None), or (None, reason).

    `usage` is shutil.disk_usage's answer for settings.projects_dir. The
    default root is created when it is missing; an override root never is,
    and one that override_root_problem refuses is not read. A root that
    cannot be read answers its reason. GET /system/storage and the testing
    space's reserve (app.core.testing_space.free_bytes) read free space here.
    """
    import shutil

    if settings is None:
        from app.core.config import settings

    override, _corrupt = get_storage_override_or_fallback()
    root = settings.projects_dir
    if override is not None:
        problem = override_root_problem(root)
        if problem:
            return None, problem
    try:
        if override is None:
            root.mkdir(parents=True, exist_ok=True)
        return shutil.disk_usage(root), None
    except OSError:
        return None, "The storage path for projects cannot be read."


# ---------------------------------------------------------------------------
# The storage reserve
# ---------------------------------------------------------------------------
#
# Free space Captua keeps for its own work (settings.STORAGE_RESERVE_GB): its
# logs, its database, a restore's staging files, the export. The testing
# space keeps a reserve of its own for real work (app.core.testing_space, set
# in the unit's testing settings, at least 1 GB). A testing capture is refused
# while free space is below the larger of the two reserves (code
# `testing_reserve`), so the testing account never uses space real work is
# refused; a real capture while free space is below the storage reserve (code
# `storage_reserve`). Each caller is checked against exactly one rule: the
# testing account early, with its other refusals; every other caller last,
# just before the camera is triggered or the file written
# (app.api.cameras._refuse_a_real_capture_below_the_storage_reserve, and the
# image upload in app.api.records).

STORAGE_RESERVE = "storage_reserve"
STORAGE_RESERVE_MESSAGE = (
    "The unit's storage is nearly full, and the space left is kept for Captua's own work. Captures "
    "are refused until space is freed on the unit."
)
BYTES_PER_GB = 10 ** 9


def storage_reserve_bytes(settings=None) -> int:
    """The storage reserve in bytes; 0 when none is kept."""
    if settings is None:
        from app.core.config import settings
    return max(0, int(settings.STORAGE_RESERVE_GB)) * BYTES_PER_GB


def refuse_below_storage_reserve(destination) -> None:
    """HTTPException 507 `storage_reserve` when free space where the write goes is below the reserve.

    `destination` is the path the capture or upload retained for its write
    (the projects root it read, or the volume's folder under it); its file
    system is measured, never the active root read again here, so a drive
    activated after the destination was retained does not change the answer.

    Free space that cannot be read refuses nothing: the refusal always
    states a figure. An override root that is not usable is refused by the
    writer that comes before this check (writable_projects_dir, 503 or the
    capture's success false). A reserve of 0 refuses nothing and reads
    nothing. The detail carries `free_gb` (rounded down to one decimal,
    testing_space.free_gb) and `reserve_gb`; the message names no figure.
    """
    from fastapi import HTTPException
    from app.core.config import settings
    from app.core.testing_space import free_gb

    reserve = storage_reserve_bytes(settings)
    if reserve == 0:
        return
    import shutil

    try:
        free = shutil.disk_usage(destination).free
    except OSError:
        return
    if free >= reserve:
        return
    raise HTTPException(status_code=507, detail={
        "code": STORAGE_RESERVE, "message": STORAGE_RESERVE_MESSAGE,
        "free_gb": free_gb(free, read=False), "reserve_gb": int(settings.STORAGE_RESERVE_GB),
    })
