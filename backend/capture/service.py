# Version: 0.4.0

import sys
from pathlib import Path
import time
import threading
import tempfile
import shutil
import concurrent.futures
from typing import Optional

# Fixed temp-file paths for live preview frames (one per camera).
# Using stable names rather than mkstemp prevents unbounded accumulation when
# the process is killed before the finally-block cleanup runs.
_PREVIEW_TMP_DIR = Path("/tmp")
_PREVIEW_PREFIX = "captua_preview_c"
# The earlier name of these files. A unit updated from an earlier release can
# still have such files in /tmp, so the flush removes them too.
_OLD_PREVIEW_PREFIX = "dtk_preview_c"

# Per-camera locks so concurrent polling requests serialise writes to the
# shared fixed-path temp file.
_preview_locks: dict = {}
_preview_locks_mutex = threading.Lock()

def _get_preview_lock(camera_index: int) -> threading.Lock:
    """Return (creating if necessary) the per-camera lock for preview writes."""
    with _preview_locks_mutex:
        if camera_index not in _preview_locks:
            _preview_locks[camera_index] = threading.Lock()
        return _preview_locks[camera_index]

backend_dir = Path(__file__).parent.parent
if str(backend_dir) not in sys.path:
    sys.path.insert(0, str(backend_dir))

from .utils import setup_rotating_logger, atomic_write
from .camera import CameraConfig, IMG_SIZES
from .backends.base import preview_request
from .backends.errors import CameraNotConnectedError
from .manifestHandler import generate_manifest_record, append_manifest_record
from .backends import (
    CameraBackend,
    ChdkBackend,
    GPhoto2Backend,
    Picamera2Backend,
    RpicamBackend,
)
from .project_manager import capture_manifest_root, ensure_volume_dirs, image_output_dir, projects_root

from app.core.config import settings
from app.core.capture_naming import capture_filename_index, capture_name_taken, files_carrying  # noqa: F401 (re-exported)
from app.core.paths import is_raw_suffix, preview_sidecar_of

LOG_FILE = settings.log_dir / "capture_service.log"
LOG_FILE.parent.mkdir(parents=True, exist_ok=True)

subprocess_logger = setup_rotating_logger(
    log_file=str(LOG_FILE),
    logger_name="capture_service"
)

# Route picamera2's own log output into the same rotating log file.
# picamera2 uses Python's standard logging under the "picamera2" namespace,
# so we attach a single RotatingFileHandler from the existing logger.
import logging as _logging
from logging.handlers import RotatingFileHandler as _RFH
_picamera2_logger = _logging.getLogger("picamera2")
if not _picamera2_logger.handlers:
    _rfh = next((h for h in subprocess_logger.handlers if isinstance(h, _RFH)), None)
    if _rfh:
        _picamera2_logger.setLevel(_logging.DEBUG)
        _picamera2_logger.addHandler(_rfh)

class UnknownCameraBackend(RuntimeError):
    """CAMERA_BACKEND names a backend this build cannot serve."""


# The backends this build has, and the ONE place the list exists. Both the
# dispatch and the startup assertion read this mapping, so a backend cannot be
# added to one list and forgotten in a conditional elsewhere.
_BACKEND_CONSTRUCTORS = {
    "picamera2": Picamera2Backend,
    "subprocess": RpicamBackend,
    "gphoto2": GPhoto2Backend,
    "chdk": ChdkBackend,
}
KNOWN_CAMERA_BACKENDS = tuple(sorted(_BACKEND_CONSTRUCTORS))


def canonical_backend_name(value: str) -> str:
    """The one definition of how a CAMERA_BACKEND value is read.

    What is shared here is the RULE, not the source. If the startup assertion
    tolerated surrounding whitespace while camera_registry.py did a bare
    `.lower()`, `" gphoto2 "` would pass startup and then select the
    picamera2 path, so a DSLR rig would detect no cameras -- a worse failure
    than the one the tolerance prevents.

    It deliberately does NOT read `settings` itself. There are two live
    settings objects in a test run: conftest.py's set_camera_backend fixture
    calls importlib.reload(app.core.config), which rebinds that module's
    `settings` while every module holding `from app.core.config import
    settings` keeps the one it imported. Existing tests patch both --
    test_chdk_wiring.py patches this module's, the registry's tests patch
    config's -- so a function that picked one of them would silently move
    which object a caller consults. Each site reads its own object, and they
    agree because they normalise the same way.
    """
    if value is None:
        return ""
    return value.strip().lower()


def assert_camera_backend_configured() -> str:
    """Return the configured backend's canonical name, or refuse.

    There is no fallback. Defaulting to another backend (RpicamBackend, say)
    gives a backend that is neither the one configured nor the one intended.
    On a DSLR rig that yields no cameras and presents as a hardware fault, on
    the machine furthest from help, so a typo in one line of .env would be
    indistinguishable from a dead camera (NEH-268).

    Called from the application's lifespan, after camera_kind.apply_at_startup
    has set an unknown explicit value aside (NEH-405), as well as from the
    dispatch below.
    The dispatch alone is not enough: the backend is constructed lazily on the
    first capture, so a check that lived only here would let the service start,
    answer /health, and fail at the moment someone tried to photograph
    something.
    """
    if settings.CAMERA_BACKEND is None:
        # Unset and not yet resolved: the backend is being built without the
        # lifespan (a hardware test, a script). The same order of choice is
        # applied here, and writes the kind to this `settings`.
        from app.core import camera_kind

        camera_kind.apply_at_startup()
    configured = canonical_backend_name(settings.CAMERA_BACKEND)
    if configured not in _BACKEND_CONSTRUCTORS:
        # The RAW value, from THE SAME object the check above read. A freshly
        # imported `settings` can be the other live instance, whose value
        # would name a backend nobody configured.
        raise UnknownCameraBackend(
            f"CAMERA_BACKEND is set to {settings.CAMERA_BACKEND!r}, which is not "
            f"a backend this build has. Valid values: "
            f"{', '.join(KNOWN_CAMERA_BACKENDS)}. Correct it in .env. No other "
            f"backend is built in its place, because a fallback to another "
            f"backend presents as a dead camera."
        )
    return configured


def driver_for(value) -> str:
    """The driver a CAMERA_BACKEND value is served by: its canonical name, except for picamera2.

    Pi cameras are driven by picamera2 where it can be imported, and by
    rpicam-still ("subprocess") where it cannot and rpicam-still is present
    (Trixie, NEH-455). The kind stays picamera2; camera_kind.pi_camera_driver
    is the one place that decides. With neither, it is picamera2, whose
    driver fails as before, saying that picamera2 cannot be imported. Reads
    no settings, so each caller passes the value from its own object
    (canonical_backend_name explains why).
    """
    configured = canonical_backend_name(value)
    if configured == "picamera2":
        from app.core import camera_kind

        return camera_kind.pi_camera_driver() or configured
    return configured


def get_camera_backend() -> CameraBackend:
    """
    Get the configured camera backend instance.
    
    Returns:
        CameraBackend: The active camera backend implementation.
    """
    return _BACKEND_CONSTRUCTORS[driver_for(assert_camera_backend_configured())](subprocess_logger)

# Global backend instance (lazy initialization)
_backend: Optional[CameraBackend] = None
_backend_lock = threading.Lock()

def get_backend() -> CameraBackend:
    """Get or initialize the global camera backend.

    The lock covers the whole check-and-construct so two first callers on the
    thread pool cannot each build their own instance. Stays lazy: nothing is
    constructed until the first call, and a failed construction leaves the
    global unset so the next call retries.
    """
    global _backend
    with _backend_lock:
        if _backend is None:
            _backend = get_camera_backend()
            subprocess_logger.info(f"Initialized camera backend: {_backend.get_backend_name()}")
            # Only a driver that was built is remembered as the kind last
            # used, the fallback of a later start (app.core.camera_kind).
            try:
                from app.core import camera_kind

                camera_kind.driver_built(settings.CAMERA_BACKEND)
            except Exception as exc:
                subprocess_logger.warning(f"The camera kind in use could not be remembered ({exc!r})")
        return _backend


def shutdown_backend() -> None:
    """Close the camera backend, if one was ever built.

    The DSLR and CHDK backends hold their bodies for the life of the process:
    a PTP claim per camera, opened on first use and kept. cleanup() is what
    waits for whatever is running on them and releases them, so it has to be
    called when the application stops - see app/main.py's lifespan, which is
    the only caller in production.

    Never builds a backend: opening the cameras in order to close them would
    be absurd, and on a machine with none attached it would fail the
    shutdown. Never raises either - a backend that cannot be closed cleanly
    is logged and let go, because the process is leaving anyway and a
    shutdown that fails is worse than a session the kernel reclaims.

    The global is cleared, so a process that keeps running after this (a test,
    or a backend switch) builds a fresh one on the next call rather than
    handing out the closed one - but only once the close has finished. The
    lock is held across the cleanup for that reason: a camera is not free
    until the close that releases it returns, and clearing the global first
    would let a request arriving in that window build a backend that claimed
    the same bodies while the old one was still closing them. So get_backend
    waits here, which is the cost of never handing out a camera twice.
    """
    global _backend
    with _backend_lock:
        backend = _backend
        if backend is None:
            return
        try:
            backend.cleanup()
            subprocess_logger.info(
                f"Closed camera backend: {backend.get_backend_name()}"
            )
        except Exception as exc:
            subprocess_logger.warning(
                f"Error while closing the camera backend: {exc!r}"
            )
        finally:
            _backend = None


def is_camera_connected(camera_index: int = 0) -> bool:
    """
    Check if the camera is connected, through the configured backend.
    
    Args:
        camera_index (int): The index of the camera to check (default is 0).
    Returns:
        bool: True if the camera is connected, False otherwise.
    """
    backend = get_backend()
    return backend.is_camera_connected(camera_index)


def camera_model(camera_index: int) -> Optional[str]:
    """The model of the camera at this index, for CameraSettings, or None.

    Asks the backend the capture just used and never constructs one: with no
    backend there is no camera to name. Never raises - a lookup that fails is
    logged and is None, so recording the model cannot fail a capture.
    """
    from .backends.base import normalise_camera_model

    backend = _backend
    if backend is None:
        return None
    try:
        return normalise_camera_model(backend.camera_model(camera_index))
    except Exception as exc:
        subprocess_logger.warning(
            f"Could not read the model of camera {camera_index}: {exc!r}"
        )
        return None


# EXIF Orientation tag values for clockwise rotations.
# The pixel data is never modified; viewers that honour EXIF display the page upright.
_EXIF_ORIENTATION_FOR_DEG = {
    90: 6,    # 90 deg CW  > EXIF "rotated 90 CW"
    180: 3,   # 180 deg    > EXIF "rotated 180"
    270: 8,   # 270 deg CW > EXIF "rotated 90 CCW"
}

# The EXIF Orientation tag, 0x0112 = 274 decimal.
_EXIF_ORIENTATION_TAG = 0x0112


def _apply_rotation(file_path: Path, rotate_deg: int) -> None:
    """Record a clockwise rotation losslessly in a JPEG's EXIF Orientation tag.

    Applies to a JPEG master and to a RAW master's `_preview.jpg`: the pixel
    data is never re-encoded, only the orientation tag is set. A RAW master
    (`.cr2`, `.dng`, `.raw`) is a preservation master and is left as the
    camera wrote it; piexif can insert only into a JPEG in any case. Its
    rotation is recorded beside it instead
    (capture.camera.recorded_rotation). Skips 0 deg
    and every file that is not a JPEG, silently.
    """
    deg = rotate_deg % 360
    if deg == 0:
        return

    exif_val = _EXIF_ORIENTATION_FOR_DEG.get(deg)
    if exif_val is None:
        return
    if file_path.suffix.lower() not in (".jpg", ".jpeg"):
        return

    try:
        import piexif
        exif_dict = piexif.load(str(file_path))
        exif_dict["0th"][_EXIF_ORIENTATION_TAG] = exif_val
        exif_bytes = piexif.dump(exif_dict)
        # Durable: write the tag into a temp copy, then atomically replace the file
        atomic_write(file_path, lambda tmp: piexif.insert(exif_bytes, str(file_path), tmp))
    except Exception as e:
        # piexif raises some errors with no message (InvalidImageDataError), so name the type.
        subprocess_logger.warning(
            f"Could not set EXIF orientation on {file_path.name}: {type(e).__name__}: {e}")


def _capture_paths(actual_path) -> list[Path]:
    """Every file a backend reports for one capture, as Paths.

    A multi-format capture (Picamera2Backend with raw) reports a
    (jpeg_path, raw_path) tuple; each element is a file, and the tuple's
    string form names none.
    """
    if isinstance(actual_path, (tuple, list)):
        return [Path(str(p)) for p in actual_path]
    return [Path(str(actual_path))]


def _image_of(actual_path) -> str:
    """The path a capture's callers record as its image: the JPEG of a multi-format capture.

    A multi-format capture reports (jpeg_path, raw_path). The JPEG is the
    record's image and the raw file its sidecar, found again from the JPEG by
    app.core.paths.raw_sidecar_of, so the tuple goes no further than the
    manifest record and single_capture_image and dual_capture_image hand
    their callers one path (NEH-261).
    """
    return str(_capture_paths(actual_path)[0])


def _rotate_capture_files(paths: list[Path], rotate_deg: int) -> None:
    """Record rotate_deg on every JPEG of a capture.

    Each JPEG master gets the tag, and so does the `_preview.jpg` extracted
    from a RAW master. The RAW master itself is passed to _apply_rotation
    too, which leaves it as the camera wrote it.
    """
    if not rotate_deg:
        return
    for p in paths:
        _apply_rotation(p, rotate_deg)
        preview = preview_sidecar_of(p)
        if is_raw_suffix(p) and preview.exists():
            _apply_rotation(preview, rotate_deg)


def image_filename(
    camera_index: int,
    index: str,
    img_size: tuple = None,
    image_encoding: str = "jpg") -> str:
    """
    The file name of one camera's image of a capture event.

    Examples:
        - co-ahr-con-t055-img_0001_c1.jpg  (index "co-ahr-con-t055-img_0001")
        - co-ahr-con-t055-img_0001_c1_4624x3472.jpg  (with resolution)

    Args:
        camera_index (int): The camera index, appended as `_c<n>` on every capture.
        index (str): The event's filename index (capture_filename_index). Required:
            there is no timestamp fallback (exchange contract 1.1, section 3).
        img_size (tuple): The image size as (width, height), appended when given.
        image_encoding (str): The file suffix requested from the backend.
    Returns:
        str: The generated image filename.
    """
    if not index:
        raise ValueError("A capture's file name needs a filename index")

    filename = f"{index}_c{camera_index}"

    if img_size:
        width, height = img_size
        filename += f"_{width}x{height}"

    filename += image_encoding if image_encoding.startswith('.') else f".{image_encoding}"
    return filename


def _capture_with_body_rotation(backend, output_path, camera_config, *args, **kwargs):
    """Capture through backend.capture_image, with the rotation of the body that took the picture.

    For a page capture whose camera_config has rotation_from_body True (its
    rotate_deg was resolved for the body at the index when the request was
    read, not named by the caller; CameraConfig.rotation_from_body), and for
    every colour card shot and test capture. *args and **kwargs are passed
    to backend.capture_image as given.

    A backend that tells bodies apart (its class sets
    identifies_bodies_at_capture = True: gphoto2, CHDK) calls body_identified
    under the camera lock with the hardware id of the body it holds, or None
    and the registry id of the position when it cannot identify the body.
    The rotation is read there (project_manager.body_rotation, which states
    the rule) and set on camera_config, so the EXIF tag, the manifest record
    and the caller's row all carry it. A capture that returns without
    reporting a body is given the rotation of an unknown body, 90. The
    rotation resolved before the lock is never kept on these backends: a
    rescan in between can have put another body at the index (NEH-404).

    Any other backend (picamera2, subprocess) has fixed bodies at fixed
    indices, and camera_config keeps the rotation it was built with.
    """
    # The class, not the instance: getattr on a mock instance is truthy.
    if getattr(type(backend), "identifies_bodies_at_capture", False) is not True:
        return backend.capture_image(output_path, camera_config, *args, **kwargs)

    from .project_manager import body_rotation

    reported = []

    def body_identified(hardware_id, position_id=None):
        camera_config.rotate_deg = body_rotation(hardware_id, position_id)
        reported.append(hardware_id)
        subprocess_logger.info(
            f"Camera {camera_config.camera_index}: rotate_deg={camera_config.rotate_deg} "
            f"for the body that took the picture "
            f"({hardware_id or f'identity unknown, position {position_id}'})"
        )

    result = backend.capture_image(
        output_path, camera_config, *args, body_identified=body_identified, **kwargs
    )
    if not reported:
        body_identified(None)
    return result


def capture_image(
        project_name: str,
        camera_config: CameraConfig,
        output_filename: Optional[str] = None,
        check_camera: bool = True,
        include_resolution: bool = False,
        capture_output: bool = False,
        collection_name: Optional[str] = None,
        stem: Optional[str] = None,
        root: Optional[Path] = None) -> str:
    """
    Capture an image with the configured camera backend.
    
    Args:
        project_name (str): The name of the project to save the image in.
        camera_config (CameraConfig): Camera configuration object with all capture settings.
        output_filename (str): The name of the output image file (image_filename). Required.
        check_camera (bool): Whether to check camera availability before capture (default is True).
        include_resolution (bool): Unused; the caller puts any resolution in output_filename.
        capture_output (bool): Capture stderr/stdout for debugging (default is False for performance).
        collection_name (str): The volume's name, for a volume without a stem (name-based layout).
        stem (str): The volume's file name stem; the image goes to `<stem>/captures/`.
        root (Path): The projects root, read once by the caller for the whole
            capture; read here when not given.
    Returns:
        tuple: (path, metadata). path is the captured file's path, or a tuple
        of paths for a multi-format capture; metadata is None when the
        backend returns a bare path.
    """
    
    if check_camera and not is_camera_connected(camera_config.camera_index):
        raise RuntimeError(f"Camera {camera_config.camera_index} is not connected.")
    
    if root is None:
        root = projects_root()
    if stem:
        # All four, so the RAW backend finds `previews/` for the sidecar.
        ensure_volume_dirs(stem, root)
    project_path = image_output_dir(project_name, collection_name, stem, root)
    project_path.mkdir(parents=True, exist_ok=True)
    
    if not output_filename:
        raise ValueError("capture_image needs output_filename; there is no timestamp fallback")

    output_path = Path(project_path, output_filename)

    # Never overwrite a master or its sidecar. The caller takes a capture
    # number no file carries (capture_name_taken), so this refuses only a
    # name that was taken after that check, under any suffix, since the
    # backend may change the suffix (gphoto2 writes `.cr2`).
    if capture_name_taken(project_path, output_path.stem):
        raise FileExistsError(f"A file named {output_path.stem} already exists in {project_path}")

    backend = get_backend()
    if getattr(camera_config, "rotation_from_body", False) is True:
        result = _capture_with_body_rotation(backend, output_path, camera_config, capture_output)
    else:
        result = backend.capture_image(output_path, camera_config, capture_output)
    
    # Result is (path_or_paths, metadata), or a bare path from the subprocess
    # backend. path_or_paths can be:
    #   - single path string for JPEG/PNG only
    #   - tuple (jpeg_path, raw_path) for multi-format (picamera2 with raw)
    if isinstance(result, tuple) and len(result) == 2:
        actual_path, metadata = result
    else:
        actual_path, metadata = result, None

    # Apply clockwise rotation if requested (e.g. for portrait manuscripts)
    _rotate_capture_files(_capture_paths(actual_path), getattr(camera_config, "rotate_deg", 0))

    return actual_path, metadata
    

def single_capture_image(
        project_name: str,
        camera_config: CameraConfig,
        check_camera: bool = True,
        include_resolution: bool = False,
        collection_name: Optional[str] = None,
        stem: Optional[str] = None,
        filename_index: Optional[str] = None,
        root: Optional[Path] = None) -> tuple:
    """
    Capture an image from a single camera.
    
    Args:
        project_name (str): The name of the project to save the image in.
        camera_config (CameraConfig): Configuration for the camera.
        check_camera (bool): Whether to check camera availability before capture.
        include_resolution (bool): Append the resolution to the file name.
        filename_index (str): The event's `<stem>-img_<nnnn>` (capture_filename_index).
            Required; the image is named `<filename_index>_c<camera index>.<ext>`.
        root (Path): The projects root, read once by the caller; read here when not given.
    Returns:
        tuple: (output_path, capture_id, pair_id) - path to image and manifest IDs.
            output_path is one path: for a multi-format capture, the JPEG,
            whose raw sidecar raw_sidecar_of names. pair_id is None: a single
            capture has no pair.
    """
    if not filename_index:
        raise ValueError("single_capture_image needs a filename_index; there is no timestamp fallback")

    if check_camera and not is_camera_connected(camera_config.camera_index):
        raise RuntimeError(f"Camera {camera_config.camera_index} is not connected.")
    
    start_time = time.time()

    # Read once: the image and its manifest record go under the same root
    # even if an admin activates another drive while the shutter is open.
    if root is None:
        root = projects_root()

    output_path, metadata = capture_image(
        project_name=project_name,
        camera_config=camera_config,
        output_filename=image_filename(
            camera_index=camera_config.camera_index,
            index=filename_index,
            img_size=camera_config.img_size if include_resolution else None,
            image_encoding=camera_config.encoding,
        ),
        check_camera=False,  # Already checked
        include_resolution=include_resolution,
        collection_name=collection_name,
        stem=stem,
        root=root
    )
    
    elapsed_time = time.time() - start_time

    # The volume's own manifest for a volume with a stem, the project's otherwise
    project_root = capture_manifest_root(project_name, stem, root)

    record = generate_manifest_record(
        project_name=project_name,
        img_paths=[output_path],
        cam_configs=[camera_config],
        times=[elapsed_time],
        metadata_by_index={camera_config.camera_index: metadata} if metadata else None,
        project_root=project_root
    )
    append_manifest_record(project_root, record)
    
    subprocess_logger.info(
        f"Single capture: cam{camera_config.camera_index}={elapsed_time:.3f}s, capture_id={record.capture_id}"
    )
    
    return _image_of(output_path), record.capture_id, record.pair_id


def colour_card_capture(camera_config: CameraConfig, output_path: Path) -> tuple:
    """Photograph a colour card with one camera into `output_path`, in a volume's calibration folder.

    Through the configured backend, as a page is (capture_image), so the
    backend's own lock on the camera is taken. The rotation is that of the
    body that takes the shot, decided under that lock
    (_capture_with_body_rotation), and is recorded on camera_config and on
    every JPEG as for a page. No manifest line is written here: the caller
    names the files and writes the shot's line (app.core.colour_card).

    Returns (paths, metadata): every file the backend wrote, the master
    first, and the backend's capture metadata or None.
    """
    output_path = Path(output_path)
    output_path.parent.mkdir(parents=True, exist_ok=True)
    # The rotation of the body that takes the shot (_capture_with_body_rotation).
    result = _capture_with_body_rotation(get_backend(), output_path, camera_config, False)
    if isinstance(result, tuple) and len(result) == 2:
        actual_path, metadata = result
    else:
        actual_path, metadata = result, None
    paths = _capture_paths(actual_path)
    _rotate_capture_files(paths, getattr(camera_config, "rotate_deg", 0))
    return paths, metadata


def _unlink_capture_output(path) -> None:
    """Remove image file(s) from a capture that was never written to the manifest.

    Safe only for manifest-less files: a manifested capture must never be
    auto-unlinked. Handles the (jpeg, raw) tuple and the RAW _preview.jpg sidecar.
    """
    parts = path if isinstance(path, (tuple, list)) else (path,)
    for p in parts:
        fp = Path(str(p))
        for target in (fp, preview_sidecar_of(fp)):
            try:
                target.unlink(missing_ok=True)
            except OSError:
                pass


def test_capture_bytes(
    camera_index: int,
    resolution: str = "medium",
    focus_check: bool = False,
) -> tuple[bytes, float]:
    """Take a real still for the dashboard's "Probar camaras" button and return it inline.

    Exercises the same shutter/autofocus/backend path as POST /capture -
    same registry-driven CameraConfig (default_camera_config_from_registry,
    so the body's effective orientation applies) and the same
    get_backend().capture_image() call - but the file never lands under the
    projects root: it is written to a throwaway temp directory that is
    always removed before returning, and no manifest record is ever
    generated or appended. This is a one-off test capture, not a document
    capture, so it must never appear in a project's capture history.

    Args:
        camera_index: The index of the camera to test.
        resolution: Resolution preset (see capture.camera.IMG_SIZES).
        focus_check: Ask the backend for a focus-check capture (one trigger
            attempt, a short deadline; NEH-339). Passed only to a backend
            whose class sets supports_focus_check = True (GPhoto2Backend);
            every other backend captures as usual.

    Returns:
        tuple: (jpeg_bytes, elapsed_seconds) - elapsed_seconds times only the
            backend capture call, not config lookup or file cleanup.

    Raises:
        RuntimeError: if the camera is not connected (mirrors capture_image),
            if the backend raises during capture (including a DSLR timeout -
            see GPhoto2Backend.capture_image, which wraps CaptureTimeoutError
            in a plain RuntimeError), or if a RAW capture
            has no JPEG preview sidecar to return.
    """
    if not is_camera_connected(camera_index):
        raise RuntimeError(f"Camera {camera_index} is not connected.")

    from .project_manager import default_camera_config_from_registry

    config_dict, _hw_id = default_camera_config_from_registry(camera_index, resolution)
    camera_config = CameraConfig(**config_dict)

    tmpdir = tempfile.mkdtemp(prefix="captua_testcap_")
    try:
        output_path = Path(tmpdir) / f"test_cam{camera_index}.jpg"

        backend = get_backend()
        # The class, not the instance: getattr on a mock instance is truthy.
        if focus_check and getattr(type(backend), "supports_focus_check", False) is True:
            capture_kwargs = {"focus_check": True}
        else:
            capture_kwargs = {}

        start_time = time.perf_counter()
        # The rotation of the body that takes the picture (_capture_with_body_rotation).
        result = _capture_with_body_rotation(backend, output_path, camera_config, **capture_kwargs)
        elapsed_time = time.perf_counter() - start_time

        # Result is a (path_or_paths, metadata) pair from the picamera2,
        # gphoto2 and CHDK backends, or a bare path from the subprocess
        # backend; same
        # two shapes capture_image (above) accepts.
        if isinstance(result, tuple) and len(result) == 2:
            actual_path, _metadata = result
        else:
            actual_path, _metadata = result, None

        # The same rotation capture_image applies, so the test still shows
        # the page the way a real capture would store it.
        paths = _capture_paths(actual_path)
        _rotate_capture_files(paths, getattr(camera_config, "rotate_deg", 0))

        # Pick the bytes to return.
        if isinstance(actual_path, (tuple, list)):
            # Multi-format capture: (jpeg_path, raw_path) - return the jpeg.
            image_bytes = paths[0].read_bytes()
        else:
            single_path = paths[0]
            if is_raw_suffix(single_path):
                sidecar = preview_sidecar_of(single_path)
                if not sidecar.exists():
                    raise RuntimeError(
                        f"No JPEG preview available for RAW capture {single_path.name}"
                    )
                image_bytes = sidecar.read_bytes()
            else:
                image_bytes = single_path.read_bytes()

        return image_bytes, elapsed_time
    finally:
        shutil.rmtree(tmpdir, ignore_errors=True)


def dual_capture_image(
        project_name: str,
        cam1_config: CameraConfig,
        cam2_config: CameraConfig,
        check_camera: bool = True,
        include_resolution: bool = False,
        stagger_ms: int = 20,
        collection_name: Optional[str] = None,
        stem: Optional[str] = None,
        filename_index: Optional[str] = None,
        root: Optional[Path] = None,
        roles: Optional[list] = None) -> tuple:
    """
    Capture images from two cameras in parallel with independent configurations.
    
    Args:
        project_name (str): The name of the project to save the images in.
        cam1_config (CameraConfig): Configuration for camera 1.
        cam2_config (CameraConfig): Configuration for camera 2.
        check_camera (bool): Whether to check camera availability before capture.
        include_resolution (bool): Append each camera's resolution to its file name.
        stagger_ms (int): Delay in ms between starting cameras (default is 20ms).
        filename_index (str): The event's `<stem>-img_<nnnn>` (capture_filename_index).
            Required. Both images carry it, `_c0` and `_c1` telling them apart,
            and it is the pair id.
        root (Path): The projects root, read once by the caller; read here when not given.
        roles (list): The manifest roles of cam1's and cam2's images, in that order,
            as the caller records them in the database. ["left", "right"] when not given.
    Returns:
        tuple: (path1, path2, capture_id, pair_id) - paths to images and manifest IDs.
            Each path is one path: for a multi-format capture, the JPEG, whose
            raw sidecar raw_sidecar_of names.
        
    Example:
        cam1 = CameraConfig(camera_index=0, vflip=True, awb="auto")
        cam2 = CameraConfig(camera_index=1, hflip=True, awb="indoor")
        path1, path2, capture_id, pair_id = dual_capture_image(
            "myproject", cam1, cam2, stem="co-ahr-con-t055",
            filename_index="co-ahr-con-t055-img_0001")
    """
    if not filename_index:
        raise ValueError("dual_capture_image needs a filename_index; there is no timestamp fallback")

    if check_camera:
        if not is_camera_connected(cam1_config.camera_index):
            raise RuntimeError(f"Camera {cam1_config.camera_index} is not connected.")
        if not is_camera_connected(cam2_config.camera_index):
            raise RuntimeError(f"Camera {cam2_config.camera_index} is not connected.")
        
    # One filename index for the pair; `_c<n>` tells the two images apart.
    filename1 = image_filename(
        camera_index=cam1_config.camera_index,
        index=filename_index,
        img_size=cam1_config.img_size if include_resolution else None,
        image_encoding=cam1_config.encoding
    )
    filename2 = image_filename(
        camera_index=cam2_config.camera_index,
        index=filename_index,
        img_size=cam2_config.img_size if include_resolution else None,
        image_encoding=cam2_config.encoding
    )
    
    timing = {}
    # Read once for both cameras and the manifest record (see single_capture_image).
    if root is None:
        root = projects_root()

    def capture_with_timing(config, fname):
        start = time.time()
        path, metadata = capture_image(
            project_name=project_name,
            camera_config=config,
            output_filename=fname,
            check_camera=False,  # Already checked
            include_resolution=include_resolution,
            capture_output=False,  # Max performance
            collection_name=collection_name,
            stem=stem,
            root=root
        )
        elapsed = time.time() - start
        return path, elapsed, metadata
    
    results = {}
    errors = {}
    # Wall time for the pair, not the sum of the two captures: the comparison
    # that matters to the bench is how long the operator waits between pages
    # (NEH-173), and the two shutters overlap.
    pair_started = time.time()
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as executor:
        future1 = executor.submit(capture_with_timing, cam1_config, filename1)
        # Stagger second camera start (like bash script)
        if stagger_ms > 0:
            time.sleep(stagger_ms / 1000.0)
        future2 = executor.submit(capture_with_timing, cam2_config, filename2)

        # Collect both results so one camera's failure never hides the other
        for cfg, fut in ((cam1_config, future1), (cam2_config, future2)):
            try:
                results[cfg.camera_index] = fut.result()
            except Exception as e:
                errors[cfg.camera_index] = e

    pair_wall = time.time() - pair_started

    if errors:
        # Partial/failed pair: any file already written has no manifest entry, so
        # unlink it rather than leave a manifest-less orphan that looks like a page.
        for path, _elapsed, _meta in results.values():
            _unlink_capture_output(path)
        # A camera that failed may have written its file (or its RAW sidecar)
        # before failing, and returned no path. The event's name was free when
        # it was taken (take_filename_index), so every file now carrying it was
        # written by this capture; each camera's are removed, except for a
        # camera refused because its name was already taken, whose file is
        # not this capture's.
        output_dir = image_output_dir(project_name, collection_name, stem, root)
        for idx in (cam1_config.camera_index, cam2_config.camera_index):
            if isinstance(errors.get(idx), FileExistsError):
                continue
            for target in files_carrying(output_dir, f"{filename_index}_c{idx}"):
                try:
                    target.unlink(missing_ok=True)
                except OSError:
                    subprocess_logger.warning(f"Could not remove {target} after a failed dual capture")
        raise RuntimeError(
            "Dual capture failed on camera(s) "
            + "; ".join(f"cam{i}: {e}" for i, e in sorted(errors.items()))
        )

    img1_path, time1, metadata1 = results[cam1_config.camera_index]
    img2_path, time2, metadata2 = results[cam2_config.camera_index]

    project_root = capture_manifest_root(project_name, stem, root)

    record = generate_manifest_record(
        project_name=project_name,
        pair_id=filename_index,
        img_paths=[img1_path, img2_path],
        roles=roles,
        cam_configs=[cam1_config, cam2_config],
        times=[time1, time2],
        stagger=stagger_ms,
        metadata_by_index={cam1_config.camera_index: metadata1, cam2_config.camera_index: metadata2},
        project_root=project_root
    )
    append_manifest_record(project_root, record)
    
    subprocess_logger.info(
        f"Parallel capture: cam{cam1_config.camera_index}={time1:.3f}s, cam{cam2_config.camera_index}={time2:.3f}s, "
        f"pair_wall={pair_wall:.3f}s, "
        f"stagger={stagger_ms}ms, capture_id={record.capture_id}, pair_id={record.pair_id}"
    )
    
    return _image_of(img1_path), _image_of(img2_path), record.capture_id, record.pair_id
    
@preview_request()
def capture_preview_frame(camera_index: int, resolution: str = "medium") -> bytes:
    """
    Capture a live preview frame and return JPEG bytes.

    Not saved to the project directory - intended for live preview polling
    from the frontend. Uses a stable per-camera temp path (rather than
    mkstemp) that is removed after each call, so at most one file per camera
    can ever be left in /tmp, and only if the process dies mid-call.

    On picamera2 the frame is the second ("lores") stream of the still's own
    configuration at ``resolution``: same sensor mode, same ScalerCrop, so the
    preview's field of view is the capture's and nothing is reconfigured
    between a poll and a capture of the same size. No autofocus cycle, no AE
    stabilisation wait, no denoise warmup, and JPEG quality 75 for a smaller
    polling payload.

    Args:
        camera_index: Camera index (0 or 1).
        resolution: Key into IMG_SIZES ("low", "medium", "high") naming the
            still whose configuration the preview rides on. Backends with
            their own native preview (gphoto2) pick their own size and ignore
            this.

    Returns:
        JPEG bytes of the preview frame.

    Raises:
        ValueError: If ``resolution`` is not a known IMG_SIZES key.
        CameraNotConnectedError: If the camera is not connected.
        RuntimeError: If capture fails; PreviewFrameFailedError when the
            backend reports a connected body whose frame failed.
    """
    img_size = IMG_SIZES.get(resolution)
    if img_size is None:
        raise ValueError(
            f"Unknown resolution '{resolution}'; expected one of {sorted(IMG_SIZES)}"
        )

    if not is_camera_connected(camera_index):
        raise CameraNotConnectedError(f"Camera {camera_index} is not connected")

    backend = get_backend()

    is_picamera2 = isinstance(backend, Picamera2Backend)

    # If the backend has a native preview implementation (e.g. gphoto2), use it
    # directly. Its signature takes no size, so it is called as the base class
    # declares it.
    if not is_picamera2:
        try:
            return backend.capture_preview(camera_index)
        except NotImplementedError:
            pass  # fall through to the generic capture_image path

    # Fixed per-camera path - overwrites the same file each poll cycle.
    # A per-camera lock serialises concurrent requests so two tabs never
    # race on the same path.
    tmp_path = _PREVIEW_TMP_DIR / f"{_PREVIEW_PREFIX}{camera_index}.jpg"
    lock = _get_preview_lock(camera_index)

    # Fallback for backends with neither a native preview nor a lores stream
    # (rpicam subprocess): a small standalone capture.
    preview_config = CameraConfig(
        camera_index=camera_index,
        img_size=(1280, 720),
        autofocus_on_capture=False,  # Skip AF cycle for live preview
        timeout=0,                   # No AE stabilisation wait
        denoise_frames=0,            # No temporal denoise warmup
        quality=75,                  # Smaller payload for polling
        encoding="jpg",
        raw=False,
    )

    with lock:
        for attempt in range(2):
            try:
                if is_picamera2:
                    return backend.capture_preview(
                        camera_index, img_size=img_size, tmp_path=tmp_path
                    )
                backend.capture_image(tmp_path, preview_config)
                data = tmp_path.read_bytes()
                return data
            except Exception as exc:
                subprocess_logger.warning(
                    f"Preview capture failed for camera {camera_index} "
                    f"(attempt {attempt + 1}/2): {exc}"
                )
                # Evict the cached camera instance so the next attempt (or the
                # next polling cycle) gets a clean Picamera2 object.
                if hasattr(backend, "reset_camera"):
                    backend.reset_camera(camera_index)
                if attempt == 1:
                    raise RuntimeError(
                        f"Preview capture failed for camera {camera_index}: {exc}"
                    ) from exc
            finally:
                try:
                    tmp_path.unlink(missing_ok=True)
                except Exception:
                    pass


def flush_preview_tmp() -> int:
    """
    Delete all stale preview temp files from /tmp.

    Useful when the server was previously killed without running cleanup,
    leaving behind captua_preview_c*.jpg or dtk_preview_c*.jpg files.  Safe
    to call at any time;
    files in active use are simply recreated on the next polling cycle.

    Returns:
        Number of files deleted.
    """
    count = 0
    stale = [
        f
        for prefix in (_PREVIEW_PREFIX, _OLD_PREVIEW_PREFIX)
        for f in _PREVIEW_TMP_DIR.glob(f"{prefix}*.jpg")
    ]
    for f in stale:
        try:
            f.unlink(missing_ok=True)
            subprocess_logger.info(f"Flushed stale preview temp file: {f}")
            count += 1
        except Exception as e:
            subprocess_logger.warning(f"Could not remove preview temp file {f}: {e}")
    return count


def lens_reads_af(camera_index: int) -> Optional[bool]:
    """Whether the lens of *camera_index* reads AF now; None when that cannot be told.

    The backend's own reading (CameraBackend.lens_reads_af). None for a
    backend that cannot tell (CHDK, the Pi cameras), for a backend without
    the reading, for any answer that is not a bool, and when the backend or
    the reading fails: the capture routes then refuse nothing (NEH-335).
    """
    try:
        reading = getattr(get_backend(), "lens_reads_af", None)
        answer = reading(camera_index) if callable(reading) else None
    except Exception as exc:
        subprocess_logger.warning(f"Camera {camera_index}: the focus mode could not be read ({exc!r})")
        return None
    return answer if isinstance(answer, bool) else None


# ---------------------------------------------------------------------------
# Focus helpers
# ---------------------------------------------------------------------------

def get_focus(camera_index: int) -> float:
    """Return the current lens position (dioptres) for *camera_index*.

    Reads the value from the running Picamera2 instance's metadata if
    available, otherwise falls back to 0.0 (infinity).

    Raises RuntimeError if the active backend does not support focus control.
    """
    backend = get_backend()

    if not backend.get_capabilities().get("focus_control", False):
        raise RuntimeError(
            f"{backend.get_backend_name()} backend does not support focus control"
        )

    # picamera2 backend exposes the cached instance
    if hasattr(backend, "_cameras") and camera_index in backend._cameras:
        picam2 = backend._cameras[camera_index]
        try:
            meta = picam2.capture_metadata()
            # LensPosition is available when AF is in use (may be None otherwise)
            pos = meta.get("LensPosition")
            if pos is not None:
                return float(pos)
        except Exception:
            pass

    return 0.0


def set_focus(camera_index: int, lens_position: float) -> float:
    """Set the lens to *lens_position* dioptres on *camera_index*.

    Switches the camera to manual AF mode and applies the controls.
    Returns the applied lens_position.

    Raises RuntimeError if the camera is not connected or the backend does
    not support manual focus control.
    """
    if not is_camera_connected(camera_index):
        raise RuntimeError(f"Camera {camera_index} is not connected")

    backend = get_backend()

    if not backend.get_capabilities().get("focus_control", False):
        raise RuntimeError(
            f"{backend.get_backend_name()} backend does not support manual focus"
        )

    # Clamp to a reasonable range (0 = infinity, 10 = ~10 cm)
    pos = max(0.0, min(10.0, float(lens_position)))

    if hasattr(backend, "apply_controls"):
        backend.apply_controls(camera_index, {
            "AfMode": 0,        # 0 = Manual AF mode
            "LensPosition": pos,
        })
    else:
        raise RuntimeError("Current camera backend does not support manual focus")

    return pos


def set_camera_controls(camera_index: int, controls: dict) -> None:
    """Apply arbitrary picamera2 controls to *camera_index* live.

    *controls* should use picamera2 control names directly
    (e.g. ``{'AeEnable': False, 'ExposureTime': 125}``).

    Raises RuntimeError if the camera is not available or the backend does not
    support live control updates.
    """
    if not is_camera_connected(camera_index):
        raise RuntimeError(f"Camera {camera_index} is not connected")

    backend = get_backend()
    if not backend.get_capabilities().get("live_controls", False):
        raise RuntimeError(
            f"{backend.get_backend_name()} backend does not support live control updates"
        )

    backend.apply_controls(camera_index, controls)


def apply_zoom(camera_index: int, zoom_factor: float) -> None:
    """Apply ScalerCrop-based digital zoom to the camera preview stream.

    *zoom_factor* 1.0 restores the full sensor field of view.
    Values > 1.0 crop towards the centre of the sensor.

    Raises RuntimeError if the camera is unavailable or the backend does not
    support zoom (e.g. subprocess backend).
    """
    if not is_camera_connected(camera_index):
        raise RuntimeError(f"Camera {camera_index} is not connected")

    backend = get_backend()
    if not backend.get_capabilities().get("zoom", False):
        raise RuntimeError(
            f"{backend.get_backend_name()} backend does not support digital zoom"
        )

    backend.apply_zoom(camera_index, zoom_factor)


def apply_zoom_step(camera_index: int, step: int) -> int:
    """Move the optical zoom of *camera_index* to *step*, and store it.

    Only a backend that reports the "zoom_steps" capability (CHDK) has
    stepped optical zoom; it validates the step against the camera's own
    range, confirms it, and stores it per body.

    Returns the step the camera confirmed.

    Raises ValueError for a step outside the camera's range, and
    RuntimeError if the camera is unavailable, the backend has no stepped
    zoom, or the camera did not confirm the step.
    """
    if not is_camera_connected(camera_index):
        raise RuntimeError(f"Camera {camera_index} is not connected")

    backend = get_backend()
    if not backend.get_capabilities().get("zoom_steps", False):
        raise RuntimeError(
            f"{backend.get_backend_name()} backend does not support stepped optical zoom"
        )

    return backend.set_zoom_step(camera_index, step)


def _focus_lock_backend(camera_index: int):
    """The backend, once the camera is connected and the backend can lock focus."""
    if not is_camera_connected(camera_index):
        raise RuntimeError(f"Camera {camera_index} is not connected")

    backend = get_backend()
    if not backend.get_capabilities().get("focus_lock", False):
        raise RuntimeError(
            f"{backend.get_backend_name()} backend does not support focus lock"
        )
    return backend


def lock_focus(camera_index: int) -> int:
    """Autofocus *camera_index* once, lock the focus, and store the distance.

    Only a backend that reports the "focus_lock" capability (CHDK) can do
    this; it reads the distance back from the camera and stores it per body.

    Returns the distance in mm the camera reported.

    Raises RuntimeError if the camera is unavailable, the backend has no
    focus lock, or the camera did not confirm the lock.
    """
    return _focus_lock_backend(camera_index).lock_focus(camera_index)


def unlock_focus(camera_index: int) -> None:
    """Release the focus lock of *camera_index* and clear its stored distance.

    The camera then autofocuses on every picture. Raises as lock_focus does.
    """
    _focus_lock_backend(camera_index).unlock_focus(camera_index)


def main():
    """
    Main entry point for testing the camera connectivity.
    """
    try:
        cam0_connected = is_camera_connected(0)
        cam1_connected = is_camera_connected(1)
        
        subprocess_logger.info(f"Camera 0: {'Connected' if cam0_connected else 'Not connected'}")
        subprocess_logger.info(f"Camera 1: {'Connected' if cam1_connected else 'Not connected'}")
        
        if not cam0_connected and not cam1_connected:
            subprocess_logger.error("No cameras detected!")
            return 1
        
        subprocess_logger.info("Capture service initialized successfully")
        return 0
        
    except Exception as e:
        subprocess_logger.error(f"Service initialization failed: {e}", exc_info=True)
        return 1


if __name__ == "__main__":
    sys.exit(main())
