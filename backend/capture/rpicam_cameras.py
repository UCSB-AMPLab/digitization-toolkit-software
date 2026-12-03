"""The Pi cameras as `rpicam-still --list-cameras` lists them, and the hardware id of a libcamera camera.

Where picamera2 cannot be imported (Raspberry Pi OS Trixie, NEH-455), this
listing is what Captua knows of the Pi cameras: start-up counts them from it
(app.core.camera_kind), and the rpicam-still driver lists them from it
(capture.backends.subprocess_backend). The listing (rpicam-apps
core/options.cpp) prints "No cameras available!" when there is none;
otherwise "Available cameras", a rule, and one line per camera numbered from
0, "<index> : <model> [<area, bit depth, colour filter>] (<id>)", with its
modes on indented lines beneath. Older releases print it to stderr, newer
ones to stdout, so both are read. Only those two forms are read: a numbering
that skips, or a listing with neither or both, cannot be read. The listing
acquires each camera it lists for a moment.

The <model> and <id> are libcamera's Model property and camera id, the
"Model" and "Id" that picamera2's global_camera_info() gives. A camera's
hardware id is built from them the same way whichever driver lists it
(libcamera_hardware_id), so a unit keeps its camera records when it moves
between the picamera2 and the rpicam-still drivers.

Version: 0.4.0
"""

import re
import subprocess
from typing import Optional

# How long rpicam-still may take to list the cameras, in seconds.
RPICAM_LIST_TIMEOUT = 5

# A camera line: its index, " : ", the model, then optionally the bracketed
# sensor details and the parenthesised id. Mode lines are indented and never
# match.
_CAMERA_LINE = re.compile(r"^(\d+) : (\S+)(?: \[[^\]]*\])?(?: \(([^)]*)\))?\s*$")
_INDEXED = re.compile(r"^(\d+) : \S")


class CameraListUnreadable(RuntimeError):
    """`rpicam-still --list-cameras` failed, timed out, or printed what cannot be read."""


def parse_camera_list(text: str) -> list:
    """The cameras in a listing, as [{"index", "model", "id"}], in index order; id None when the line has none.

    Raises CameraListUnreadable for anything but the two forms the module
    describes.
    """
    lines = text.splitlines()
    none = any(line.strip() == "No cameras available!" for line in lines)
    some = any(line.strip() == "Available cameras" for line in lines)
    indexed = [line for line in lines if _INDEXED.match(line)]
    if none and not some and not indexed:
        return []
    if not some or none or not indexed:
        raise CameraListUnreadable("rpicam-still --list-cameras printed a listing that cannot be read")
    cameras = []
    for line in indexed:
        m = _CAMERA_LINE.match(line.rstrip())
        if m is None:
            raise CameraListUnreadable(f"rpicam-still --list-cameras printed a camera line that cannot be read: {line!r}")
        cameras.append({"index": int(m.group(1)), "model": m.group(2), "id": m.group(3) or None})
    if [c["index"] for c in cameras] != list(range(len(cameras))):
        raise CameraListUnreadable("rpicam-still --list-cameras numbered its cameras with a gap")
    return cameras


def read_camera_list(timeout: float = RPICAM_LIST_TIMEOUT) -> list:
    """Run `rpicam-still --list-cameras` (no shell, bounded by `timeout`) and parse what it prints.

    Raises CameraListUnreadable when it cannot be run, fails, times out or
    prints what cannot be read. The caller serialises it with any capture:
    the listing acquires each camera.
    """
    try:
        done = subprocess.run(["rpicam-still", "--list-cameras"], capture_output=True, text=True,
                              errors="replace", stdin=subprocess.DEVNULL,
                              timeout=timeout, check=False)
    except subprocess.TimeoutExpired:
        raise CameraListUnreadable(f"rpicam-still --list-cameras did not finish in {timeout} s") from None
    except OSError as exc:
        raise CameraListUnreadable(f"rpicam-still --list-cameras could not be run ({type(exc).__name__})") from None
    if done.returncode != 0:
        raise CameraListUnreadable(f"rpicam-still --list-cameras exited with status {done.returncode}")
    return parse_camera_list(f"{done.stdout or ''}\n{done.stderr or ''}")


def libcamera_hardware_id(model: str, camera_id: Optional[str], index: int) -> str:
    """The hardware id of a libcamera camera: "<model>_<i2c bus>", from its id.

    For the id "/base/axi/pcie@1000120000/rp1/i2c@88000/imx519@1a" it is
    "imx519_88000": the address of the i2c bus the camera sits on, which
    tells CAM0 from CAM1. An id without an i2c part gives its last part; no
    id gives the per-index placeholder "<model>_idx<index>", which names no
    body (capture.camera_roles.has_identity).
    """
    if camera_id:
        parts = camera_id.split("/")
        i2c = [p for p in parts if p.startswith("i2c@")]
        if i2c:
            return f"{model}_{i2c[0].replace('i2c@', '')}"
        return f"{model}_{parts[-1]}"
    return f"{model}_idx{index}"
