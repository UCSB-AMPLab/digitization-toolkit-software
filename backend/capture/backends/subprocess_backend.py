"""
Subprocess-based camera backend using rpicam-still.

It drives the Pi cameras where picamera2 cannot be imported (Raspberry Pi
OS Trixie, NEH-455), and wherever CAMERA_BACKEND=subprocess names it.

The cameras are those `rpicam-still --list-cameras` lists
(capture.rpicam_cameras), each under the hardware id picamera2 gives the
same camera, so the device list, the camera registry, the page each camera
photographs and its saved rotation work as they do on the picamera2 driver.
The listing acquires each camera, so it never runs while a capture runs on
this driver, and no capture starts while it runs: captures share the
driver's gate, a listing holds it alone. The list is read once, on first
use, and kept for the life of the driver; rescan() reads it again.
Everything else (is_camera_connected, camera_model, held_body_count)
answers from the list kept and runs nothing.

Version: 0.4.0
"""

import subprocess
import threading
from contextlib import contextmanager
from pathlib import Path
from typing import Optional

from .base import CameraBackend, normalise_camera_model
from ..rpicam_cameras import CameraListUnreadable, libcamera_hardware_id, read_camera_list


class _Gate:
    """Many captures at once, or one listing alone; a listing waiting holds back new captures."""

    def __init__(self):
        self._cond = threading.Condition()
        self._captures = 0
        self._listing = False
        self._listings_waiting = 0

    @contextmanager
    def capture(self):
        with self._cond:
            while self._listing or self._listings_waiting:
                self._cond.wait()
            self._captures += 1
        try:
            yield
        finally:
            with self._cond:
                self._captures -= 1
                self._cond.notify_all()

    @contextmanager
    def listing(self):
        with self._cond:
            self._listings_waiting += 1
            try:
                while self._listing or self._captures:
                    self._cond.wait()
            finally:
                self._listings_waiting -= 1
            self._listing = True
        try:
            yield
        finally:
            with self._cond:
                self._listing = False
                self._cond.notify_all()


class RpicamBackend(CameraBackend):
    """
    Camera backend using rpicam-still subprocess calls.
    Implements the CameraBackend interface.
    """
    
    def __init__(self, logger):
        """
        Initialize the rpicam subprocess backend.
        
        Args:
            logger: Logger instance for logging operations.
        """
        super().__init__(logger)
        # One rpicam-still per camera at a time, as the other drivers hold a
        # lock per camera: a page capture and a colour card shot on the same
        # camera take turns; captures on different cameras do not wait.
        self._camera_locks: dict = {}
        self._camera_locks_mutex = threading.Lock()
        # The cameras as last listed (capture.rpicam_cameras.parse_camera_list),
        # or None until a listing has succeeded.
        self._cameras: Optional[list] = None
        self._gate = _Gate()

    def _list(self, refresh: bool = False) -> list:
        """The cameras kept, listing them first when none are kept or `refresh`. Raises RuntimeError when the listing fails.

        Never called while this thread holds the gate for a capture.
        """
        with self._gate.listing():
            if self._cameras is None or refresh:
                try:
                    cameras = read_camera_list()
                except CameraListUnreadable as exc:
                    self.logger.error(f"The cameras could not be listed: {exc}")
                    raise RuntimeError(f"The cameras could not be listed: {exc}") from None
                self._cameras = cameras
                self.logger.info(
                    "Listed %d camera(s) through rpicam-still: %s", len(cameras),
                    ", ".join(f"{c['index']} {c['model']}" for c in cameras) or "none")
            return self._cameras

    def _devices(self, cameras: list) -> list:
        return [
            {
                "index": c["index"],
                "model": c["model"],
                "hardware_id": libcamera_hardware_id(c["model"], c["id"], c["index"]),
                "serial": None,
                "location": None,
                "has_aperture_control": False,
                "supports_zoom": False,
            }
            for c in cameras
        ]

    def list_devices(self) -> list:
        """The cameras kept, listed on first use, as device rows. Raises RuntimeError when they cannot be listed."""
        if self._cameras is not None:
            return self._devices(self._cameras)
        return self._devices(self._list())

    def rescan(self) -> list:
        """List the cameras again, once no capture runs, and keep the new list."""
        return self._devices(self._list(refresh=True))

    def camera_model(self, camera_index: int) -> Optional[str]:
        """The model the list kept gives this index; None before the cameras are listed. Runs nothing."""
        cameras = self._cameras
        if cameras is None or not 0 <= camera_index < len(cameras):
            return None
        return normalise_camera_model(cameras[camera_index]["model"])

    def held_body_count(self) -> Optional[int]:
        """How many cameras the list kept holds, or None before they are listed. Runs nothing."""
        cameras = self._cameras
        return None if cameras is None else len(cameras)

    def _camera_lock(self, camera_index: int) -> threading.Lock:
        with self._camera_locks_mutex:
            return self._camera_locks.setdefault(camera_index, threading.Lock())
    
    def is_camera_connected(self, camera_index: int = 0) -> bool:
        """Whether the list kept (listed on first use) has a camera at this index; False when they cannot be listed.

        A capture no longer runs `rpicam-still --list-cameras` of its own: a
        camera that has gone shows when its capture fails, and a rescan
        lists them again.
        """
        try:
            cameras = self._cameras if self._cameras is not None else self._list()
        except RuntimeError:
            return False
        return any(c["index"] == camera_index for c in cameras)

    def capture_image(
        self,
        output_path: Path,
        camera_config,
        capture_output: bool = False
    ) -> str:
        """
        Capture an image using the rpicam-still command.
        
        Args:
            output_path (Path): Full path where the image should be saved.
            camera_config: CameraConfig object with all capture settings.
            capture_output (bool): Capture stderr/stdout for debugging (default is False for performance).
            
        Returns:
            str: The path to the captured image file.
            
        Raises:
            RuntimeError: If capture fails.
        """
        command = [
            "rpicam-still",
            "-o", str(output_path),
            "--width", str(camera_config.img_size[0]),
            "--height", str(camera_config.img_size[1]),
            "--quality", str(camera_config.quality),
            "--awb", camera_config.awb,
            "--buffer-count", str(camera_config.buffer_count),
            "--camera", str(camera_config.camera_index)
        ]
        
        if camera_config.timeout == 0:
            command.append("--immediate")
        else:
            command.extend(["-t", str(camera_config.timeout)])
        if camera_config.nopreview:
            command.append("-n")
        if camera_config.vflip:
            command.append("--vflip")
        if camera_config.hflip:
            command.append("--hflip")
        if camera_config.autofocus_on_capture:
            command.append("--autofocus-on-capture")
        if camera_config.thumbnail:
            command.extend(["--thumb", "320:240:70"])
        if camera_config.zsl:
            command.append("--zsl")
        # Manual focus via lens position (optional float, in dioptres)
        lens_pos = getattr(camera_config, "lens_position", None)
        if lens_pos is not None:
            command.extend(["--lens-position", str(lens_pos)])
        if camera_config.encoding != "jpg":
            command.extend(["--encoding", camera_config.encoding])
        if camera_config.raw:
            command.append("--raw")
        
        self.logger.info("Executing command: %s", ' '.join(command))
        try:
            with self._gate.capture(), self._camera_lock(camera_config.camera_index):
                result = subprocess.run(
                    command,
                    check=True,
                    capture_output=capture_output,
                    text=capture_output,
                    timeout=10
                )
            self.logger.info(f"Image captured successfully: {output_path}")
            return str(output_path)
        except subprocess.CalledProcessError as e:
            if capture_output:
                self.logger.error(f"Error capturing image: {e.stderr}")
            else:
                self.logger.error(f"Error capturing image (exit code: {e.returncode})")
            raise RuntimeError(f"Failed to capture image: {e}")
        except subprocess.TimeoutExpired:
            self.logger.error(f"Image capture timed out after 10s")
            raise RuntimeError("Image capture timed out")
    
    def supports_streaming(self) -> bool:
        """
        Check if this backend supports video streaming/preview.
        
        Returns:
            bool: False - subprocess backend doesn't support streaming.
        """
        return False
    
    def supports_live_adjustment(self) -> bool:
        """
        Check if this backend supports adjusting settings on the fly.
        
        Returns:
            bool: False - subprocess backend requires new process for settings changes.
        """
        return False

    def get_capabilities(self) -> dict:
        return {
            "live_preview": False,
            "continuous_preview": False,
            "focus_control": False,
            "live_controls": False,
            "zoom": False,
            "zoom_steps": False,
            "focus_lock": False,
            "autofocus_calibration": False,
            "dslr_settings": False,
        }

    def get_backend_name(self) -> str:
        """
        Get a human-readable name for this backend.
        
        Returns:
            str: "rpicam-subprocess"
        """
        return "rpicam-subprocess"
