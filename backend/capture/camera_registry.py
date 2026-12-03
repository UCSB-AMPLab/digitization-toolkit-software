"""
Camera registry and hardware identification system.

Manages physical camera identification, calibration, and configuration
at a global level (PROJECTS_ROOT/cameras.json).

Version: 0.4.0
"""
import json
import logging
import threading
from pathlib import Path
from datetime import datetime, timezone
from typing import Callable, Dict, Optional, List, Tuple

from .rpicam_cameras import libcamera_hardware_id
from .utils import atomic_write

# Serialises every registry mutation across the whole process. A
# CameraRegistry instance is constructed fresh per request (see
# _get_camera_registry in app/api/cameras.py) and loads its own snapshot of
# cameras.json at construction time; the file on disk is the only state two
# such instances share. See CameraRegistry._mutate.
_REGISTRY_WRITE_LOCK = threading.Lock()

try:
    from picamera2 import Picamera2
    _PICAMERA2_AVAILABLE = True
except (ImportError, ValueError):
    Picamera2 = None  # type: ignore[assignment]
    _PICAMERA2_AVAILABLE = False

logger = logging.getLogger(__name__)

# The clockwise rotation, in degrees, of a body whose orientation was never
# saved and which holds no role. See CameraRegistry.effective_orientation.
DEFAULT_ORIENTATION = 90

# The clockwise rotation of a body whose orientation was never saved, by the
# role it holds. The two cameras of a unit are mounted mirrored, so the left
# camera's pictures need 270 and the right camera's 90.
DEFAULT_ORIENTATION_BY_ROLE = {"left": 270, "right": 90}

# The drivers whose own device list gives the hardware ids: gphoto2 and CHDK
# hold their bodies over USB, so a second claim here would fail; rpicam-still
# ("subprocess", the Pi cameras where picamera2 cannot be imported, NEH-455)
# acquires each camera to list it, so only the driver may list, between its
# captures. The picamera2 path below reads libcamera's list directly.
_DRIVERS_THAT_LIST = ("gphoto2", "chdk", "subprocess")

class CameraRegistry:
    """
    Manages global camera registry with hardware identification.
    
    Cameras are identified by their unique hardware ID (model + serial),
    not by their current index (0, 1). This allows robust handling of:
    - Cable swapping
    - Camera replacement
    - Per-camera calibration that persists
    """
    
    def __init__(self, registry_path: Optional[Path] = None):
        """
        Initialize camera registry.
        
        Args:
            registry_path: Path to cameras.json. Defaults to PROJECTS_ROOT/cameras.json
        """
        # Why the registry cannot be written, or None. Set when the default
        # path is under a storage override root that cannot take writes
        # (storage_override.projects_root_refusal): reading then returns an
        # empty registry, as for a missing file, so captures and test captures
        # are not refused for reading it, and every write raises
        # StorageUnavailableError. Nothing is created under such a root.
        self._write_refusal: Optional[str] = None
        if registry_path is None:
            from app.core.config import settings
            from app.core.storage_override import projects_root_refusal
            self._write_refusal = projects_root_refusal(settings)
            registry_path = Path(settings.projects_dir) / "cameras.json"

        self.registry_path = Path(registry_path)
        if self._write_refusal is None:
            self.registry_path.parent.mkdir(parents=True, exist_ok=True)
        self.cameras = self._load_registry()
    
    def _load_registry(self) -> Dict:
        """Load the camera registry, self-healing from a corrupt/truncated file."""
        if self._write_refusal is not None or not self.registry_path.exists():
            return {"cameras": {}, "version": "1.0"}
        try:
            with open(self.registry_path, 'r') as f:
                return json.load(f)
        except (json.JSONDecodeError, OSError) as e:
            # Corrupt/unreadable registry: keep it aside for inspection and start
            # fresh so project creation and captures are never blocked.
            logger.warning(f"cameras.json is unreadable ({e}); starting from an empty registry")
            try:
                self.registry_path.replace(self.registry_path.with_name(self.registry_path.name + ".corrupt"))
            except OSError:
                pass
            return {"cameras": {}, "version": "1.0"}

    @property
    def write_refusal(self) -> Optional[str]:
        """Why this registry cannot be written, or None when it can.

        A registry that refuses writes reads as empty, so an empty answer
        from it says nothing about what is stored.
        """
        return self._write_refusal

    def _refuse_write(self) -> None:
        if self._write_refusal is not None:
            from app.core.storage_override import StorageUnavailableError
            raise StorageUnavailableError(self._write_refusal)

    def _save_registry(self):
        """Save the camera registry atomically (temp + fsync + replace)."""
        self._refuse_write()
        atomic_write(self.registry_path, lambda tmp: Path(tmp).write_text(json.dumps(self.cameras, indent=2)))

    def _mutate(self, change: Callable[[Dict], None]) -> None:
        """Reload, modify, and save the registry under one process-wide lock.

        A CameraRegistry instance is constructed fresh per request, so two
        instances that change different cameras and save in turn would
        otherwise lose one change - a calibration write could erase an
        orientation, and vice versa - because the file is the only state
        they share. Every mutator routes through here: under the lock, it
        reloads self.cameras from disk, applies ``change`` to that fresh
        copy, and writes the whole file back before releasing the lock, so
        no instance ever saves over a write it did not see.
        """
        self._refuse_write()
        with _REGISTRY_WRITE_LOCK:
            self.cameras = self._load_registry()
            change(self.cameras)
            self._save_registry()


    @staticmethod
    def _hardware_id_from_backend(camera_index: int) -> Tuple[Optional[str], Dict]:
        """Hardware ID resolution for the backends that own their own devices.

        Both the DSLR and the CHDK backends claim a camera over USB, and a
        camera can only be claimed once, so a private session here would be a
        second claim on a body the live preview may already hold. The backend
        owns the one session per camera, serialises access to it, and reports
        the hardware ID ("{sanitized_model}_{serial}", e.g.
        "canoneos1500d_3456789").

        Two kinds of row carry an id that must not be recorded. A provisional
        body has no identity of its own - no USB serial, and no id line on its
        card - and the id in its row exists only so the API can list it. An
        ambiguous one has an identity that another connected body answers to
        as well, so one record would serve two cameras. Either way a
        calibration or an orientation saved under it would attach to
        whichever body happened to hold that index, so none is returned and
        the caller treats the body as unregistered. Both stay in the device
        list, which is what the operator repairs them from.

        The import is function-local: capture.service reaches camera_registry
        through project_manager, so a module-level import would be circular.
        """
        try:
            from capture.service import get_backend

            for device in get_backend().list_devices():
                if device["index"] != camera_index:
                    continue
                info = {
                    "model": device["model"],
                    "serial": device.get("serial"),
                    "location": device.get("location"),
                    "id": device.get("port"),
                    "index": camera_index,
                }
                if device.get("provisional"):
                    info["provisional"] = True
                    return None, info
                if device.get("identity_ambiguous"):
                    info["identity_ambiguous"] = True
                    return None, info
                return device["hardware_id"], info
            return None, {}
        except Exception as exc:
            return None, {"error": str(exc)}

    @staticmethod
    def get_camera_hardware_id(camera_index: int) -> Tuple[Optional[str], Dict]:
        """
        Get hardware ID and info for a camera at given index.

        Dispatches to the picamera2 helper, or to the driver itself for the
        drivers that list their own devices (_DRIVERS_THAT_LIST), by the
        driver that serves the active CAMERA_BACKEND setting
        (capture.service.driver_for).

        Args:
            camera_index: Current camera index (0, 1, etc.)

        Returns:
            Tuple of (hardware_id, camera_info_dict)
        """
        try:
            # Normalised the same way the startup assertion normalises, so a
            # value with surrounding whitespace cannot pass there and select a
            # different backend here (NEH-268).
            from app.core.config import settings
            from .service import driver_for
            if driver_for(settings.CAMERA_BACKEND) in _DRIVERS_THAT_LIST:
                return CameraRegistry._hardware_id_from_backend(camera_index)
        except Exception:
            pass

        # --- picamera2 path ---
        if not _PICAMERA2_AVAILABLE:
            return None, {"error": "Picamera2 not available and not using gphoto2 backend"}
        try:
            camera_info = Picamera2.global_camera_info()
            
            if camera_index >= len(camera_info):
                return None, {}
            
            info = camera_info[camera_index]
            model = info.get('Model', 'unknown')
            camera_id = info.get('Id', '')
            location = info.get('Location', '')
            
            # The i2c bus from the Id path, as every libcamera driver builds it.
            hw_id = libcamera_hardware_id(model, camera_id, camera_index)
            
            return hw_id, {
                "model": model,
                "serial": None,  # IMX519 doesn't expose serial number
                "location": str(location),
                "id": camera_id,
                "index": camera_index
            }
        
        except Exception as e:
            return None, {"error": str(e)}
    
    def detect_cameras(self) -> Dict[int, Tuple[str, Dict]]:
        """
        Detect all connected cameras and return their hardware IDs.

        The gphoto2 and CHDK paths ask the process-wide backend to enumerate
        once and take the indices it publishes, rather than counting the bodies
        on the bus and walking range(count). Either backend's map can have a
        hole - a gphoto2 index reserved for a body that is switched off, a CHDK
        index reserved for the parity nobody is shooting - and range(count)
        would report the surviving body at index 0, quietly recording it as the
        other camera. One enumeration also means one pass over the bus, not one
        per index.

        A body the backend marks provisional or ambiguous is left out: its id
        is a placeholder so the API can list it, or one that two cameras
        answer to, and neither is an identity to register.

        Returns:
            Dict mapping camera_index -> (hardware_id, info)
        """
        detected = {}
        try:
            from app.core.config import settings
            from .service import driver_for
            backend = driver_for(settings.CAMERA_BACKEND)
        except Exception:
            backend = "picamera2"

        if backend in _DRIVERS_THAT_LIST:
            # Function-local import: capture.service reaches camera_registry
            # through project_manager, so a module-level import is circular.
            try:
                from capture.service import get_backend

                for device in get_backend().list_devices():
                    hw_id = device.get("hardware_id")
                    if (
                        not hw_id
                        or device.get("provisional")
                        or device.get("identity_ambiguous")
                    ):
                        continue
                    idx = device["index"]
                    detected[idx] = (hw_id, {
                        "model": device["model"],
                        "serial": device.get("serial"),
                        "location": device.get("location"),
                        "id": device.get("port"),
                        "index": idx,
                    })
            except Exception:
                return {}
            return detected

        if not _PICAMERA2_AVAILABLE:
            return {}
        camera_info = Picamera2.global_camera_info()

        for idx in range(len(camera_info)):
            hw_id, info = self.get_camera_hardware_id(idx)
            if hw_id:
                detected[idx] = (hw_id, info)

        return detected
    
    def register_camera(
        self,
        camera_index: int,
        calibration_data: Optional[Dict] = None,
        force: bool = False
    ) -> Optional[str]:
        """
        Register a camera in the global registry.
        
        Args:
            camera_index: Current camera index
            calibration_data: Optional calibration data to store
            force: Force re-registration even if already exists
            
        Returns:
            Hardware ID of registered camera, or None if failed
        """
        hw_id, info = self.get_camera_hardware_id(camera_index)

        if not hw_id:
            return None

        self.register_resolved(hw_id, info, camera_index, calibration_data=calibration_data, force=force)
        return hw_id

    def register_resolved(
        self,
        hardware_id: str,
        info: Dict,
        camera_index: int,
        calibration_data: Optional[Dict] = None,
        force: bool = False,
    ) -> None:
        """Write a registration for an already-resolved hardware identity.

        register_camera resolves camera_index to a hardware id itself and
        delegates here. Callers that have already resolved and checked the
        identity (the orientation route, guarding against a rescan mid-
        request) must write under that exact identity rather than
        letting a second resolution pick a different body.
        """
        def change(cameras: Dict) -> None:
            self._register_in(cameras, hardware_id, info, camera_index,
                              calibration_data, force)

        self._mutate(change)

    @staticmethod
    def _register_in(cameras: Dict, hardware_id: str, info: Dict, camera_index: int,
                     calibration_data: Optional[Dict] = None, force: bool = False) -> None:
        """register_resolved's change, applied to an already loaded registry."""
        now = datetime.now(timezone.utc).isoformat()
        if hardware_id in cameras["cameras"] and not force:
            cameras["cameras"][hardware_id]["last_seen_index"] = camera_index
            cameras["cameras"][hardware_id]["last_seen_at"] = now
        else:
            cameras["cameras"][hardware_id] = {
                "model": info.get("model"),
                "serial": info.get("serial"),
                "location": info.get("location"),
                "machine_id": None,  # User-assigned ID (e.g., "CAM-001", "LEFT")
                "label": None,  # Human-readable description
                "last_seen_index": camera_index,
                "first_registered_at": now,
                "last_seen_at": now,
                "calibration": calibration_data or {},
                "orientation": None,  # Never set; reads as the role's default (effective_orientation)
            }

    def get_camera_by_id(self, hardware_id: str) -> Optional[Dict]:
        """Get camera data by hardware ID."""
        return self.cameras["cameras"].get(hardware_id)
    
    def get_camera_by_index(self, camera_index: int) -> Optional[Tuple[str, Dict]]:
        """
        Get camera data by current index.
        
        Returns:
            Tuple of (hardware_id, camera_data) or (None, None)
        """
        hw_id, _ = self.get_camera_hardware_id(camera_index)
        if hw_id:
            camera_data = self.get_camera_by_id(hw_id)
            return hw_id, camera_data
        return None, None
    
    def update_calibration(self, hardware_id: str, calibration_data: Dict):
        """Update calibration data for a camera."""
        def change(cameras: Dict) -> None:
            if hardware_id in cameras["cameras"]:
                cameras["cameras"][hardware_id]["calibration"] = calibration_data
                cameras["cameras"][hardware_id]["calibrated_at"] = \
                    datetime.now(timezone.utc).isoformat()

        self._mutate(change)

    def set_camera_info(self, hardware_id: str, machine_id: Optional[str] = None, label: Optional[str] = None):
        """
        Set user-assigned identification for a camera.

        Useful for cameras without serial numbers (e.g., IMX519).
        The machine_id should match a physical label on the camera.

        Args:
            hardware_id: Hardware ID of the camera
            machine_id: User-assigned ID (e.g., "CAM-001", "LEFT", "A", "B")
            label: Human-readable description (e.g., "Left scanner camera")

        Example:
            registry.set_camera_info("imx519_88000", machine_id="CAM-L", label="Left Scanner")
        """
        def change(cameras: Dict) -> None:
            if hardware_id in cameras["cameras"]:
                if machine_id is not None:
                    cameras["cameras"][hardware_id]["machine_id"] = machine_id
                if label is not None:
                    cameras["cameras"][hardware_id]["label"] = label

        self._mutate(change)

    VALID_ORIENTATIONS = (0, 90, 180, 270)

    @staticmethod
    def is_valid_orientation(value) -> bool:
        """True only for a stored orientation the capture path can use.

        A bool is an int in Python and a hand-edited file can hold anything,
        so the check is by value and by type, not by isinstance(int).
        """
        return type(value) is int and value in CameraRegistry.VALID_ORIENTATIONS

    @staticmethod
    def effective_orientation(stored, role) -> int:
        """The clockwise rotation, in degrees, that applies to a body.

        Args:
            stored: The body's saved "orientation" from its registry record.
            role: The body's stored "role" from the same record ("left",
                "right"), or None when it holds none or is not registered.

        A saved orientation (one of 0, 90, 180, 270) applies as saved,
        whatever the role. A body whose orientation was never saved - None,
        a missing key, or a stored value outside the four (a hand edit, a
        bool, 45) - takes the default for its role from
        DEFAULT_ORIENTATION_BY_ROLE: 270 for "left", 90 for "right". With no
        role, or any other value, it takes DEFAULT_ORIENTATION, 90. The role
        is read when the orientation is, so a never-set body whose role is
        swapped or reassigned follows its new role.

        Every backend read of a stored orientation goes through this
        function: the default config used for captures and test captures
        (which the page layout analysis of a test capture also reads), and
        the device rows the API reports. It decides the rotation of new
        captures only; a stored capture keeps the rotate_deg recorded with
        it, and nothing re-derives that from the registry.
        """
        if CameraRegistry.is_valid_orientation(stored):
            return stored
        return CameraRegistry.default_orientation(role)

    @staticmethod
    def default_orientation(role) -> int:
        """The clockwise rotation, in degrees, that a body's role expects.

        Args:
            role: The body's stored "role" ("left", "right"), or None.

        From DEFAULT_ORIENTATION_BY_ROLE: 270 for "left", 90 for "right";
        DEFAULT_ORIENTATION, 90, with no role or any other value. It is what
        a never-set body takes, and what the device rows report beside the
        effective angle, so that the capture screen can tell a turn that
        leaves a body upside down from what its role expects.
        """
        if type(role) is str and role in DEFAULT_ORIENTATION_BY_ROLE:
            return DEFAULT_ORIENTATION_BY_ROLE[role]
        return DEFAULT_ORIENTATION

    def update_orientation(self, hardware_id: str, degrees: int) -> None:
        """Persist the clockwise rotation to apply for this camera body.

        Keyed by hardware id rather than USB/backend index: orientation is a
        property of the physical body (which page it faces, which way it is
        mounted), and hardware ids stay stable across re-enumeration
        (NEH-129) while indices do not - the same rotation must follow the
        body if it re-enumerates onto a different index.

        A value of None (set at registration, see register_resolved) means
        orientation was never set for this body; it reads as the default for
        the body's role (270 left, 90 right, 90 with no role), not as "no
        rotation". See effective_orientation.

        Args:
            hardware_id: Hardware ID of the camera.
            degrees: Clockwise rotation in degrees; one of 0, 90, 180, 270.

        Raises:
            ValueError: degrees is not one of 0, 90, 180, 270.
            KeyError: hardware_id is not a camera the registry knows about.
        """
        if not self.is_valid_orientation(degrees):
            raise ValueError(f"orientation must be one of 0, 90, 180, 270; got {degrees}")

        def change(cameras: Dict) -> None:
            if hardware_id not in cameras["cameras"]:
                raise KeyError(hardware_id)
            cameras["cameras"][hardware_id]["orientation"] = degrees
            cameras["cameras"][hardware_id]["orientation_updated_at"] = \
                datetime.now(timezone.utc).isoformat()

        self._mutate(change)

    @staticmethod
    def is_valid_zoom_step(value) -> bool:
        """True for a value that can be a stored optical zoom step.

        A step is a non-negative int, and not a bool. The upper bound is the
        body's own get_zoom_steps() answer, which the registry does not hold;
        the backend checks it against the camera.
        """
        return type(value) is int and value >= 0

    def update_zoom_step(self, hardware_id: str, step: int) -> None:
        """Persist the optical zoom step for this camera body (CHDK only).

        Keyed by hardware id for the same reason as orientation: the step is
        a property of the physical body and its mounting, and has to follow
        the body if it re-enumerates onto a different index. A body with no
        "zoom_step" key has never had one set, and the backend leaves its
        lens where it is.

        Args:
            hardware_id: Hardware ID of the camera.
            step: The zoom step, 0 at the widest.

        Raises:
            ValueError: step is not a non-negative int.
            KeyError: hardware_id is not a camera the registry knows about.
        """
        if not self.is_valid_zoom_step(step):
            raise ValueError(f"zoom step must be a non-negative integer; got {step!r}")

        def change(cameras: Dict) -> None:
            if hardware_id not in cameras["cameras"]:
                raise KeyError(hardware_id)
            cameras["cameras"][hardware_id]["zoom_step"] = step
            cameras["cameras"][hardware_id]["zoom_step_updated_at"] = \
                datetime.now(timezone.utc).isoformat()

        self._mutate(change)

    @staticmethod
    def is_valid_focus(value) -> bool:
        """True for a value that can be a stored focus.

        A stored focus is a dict holding exactly "distance", a positive int in
        mm as CHDK's get_focus() answers it, and "zoom_step", a valid zoom
        step: the step the camera reported when the focus was locked. Bools
        are refused for both.
        """
        return (
            type(value) is dict
            and set(value) == {"distance", "zoom_step"}
            and type(value["distance"]) is int
            and value["distance"] > 0
            and CameraRegistry.is_valid_zoom_step(value["zoom_step"])
        )

    def update_focus(self, hardware_id: str, distance: int, zoom_step: int) -> None:
        """Persist the locked focus for this camera body (CHDK only).

        Keyed by hardware id for the same reason as the zoom step. The
        distance and the zoom step it was taken at are written together, as
        one value under "focus", so neither is ever stored without the
        other. The backend restores the distance only when the camera
        reports that zoom step.

        Args:
            hardware_id: Hardware ID of the camera.
            distance: The focus distance in mm.
            zoom_step: The zoom step the camera reported for the lock.

        Raises:
            ValueError: distance is not a positive int, or zoom_step is not
                a non-negative int.
            KeyError: hardware_id is not a camera the registry knows about.
        """
        focus = {"distance": distance, "zoom_step": zoom_step}
        if not self.is_valid_focus(focus):
            raise ValueError(
                "focus must be a positive integer distance and a non-negative "
                f"integer zoom step; got {distance!r} at step {zoom_step!r}"
            )

        def change(cameras: Dict) -> None:
            if hardware_id not in cameras["cameras"]:
                raise KeyError(hardware_id)
            entry = cameras["cameras"][hardware_id]
            entry["focus"] = focus
            entry["focus_updated_at"] = datetime.now(timezone.utc).isoformat()

        self._mutate(change)

    def clear_focus(self, hardware_id: str) -> None:
        """Remove the stored focus for this camera body (CHDK only).

        The camera then autofocuses on every picture. The time of the change
        is recorded.

        Raises:
            KeyError: hardware_id is not a camera the registry knows about.
        """

        def change(cameras: Dict) -> None:
            if hardware_id not in cameras["cameras"]:
                raise KeyError(hardware_id)
            entry = cameras["cameras"][hardware_id]
            entry.pop("focus", None)
            entry["focus_updated_at"] = datetime.now(timezone.utc).isoformat()

        self._mutate(change)

    @staticmethod
    def is_valid_image_format(value) -> bool:
        """True for a value that can be stored as a capture format.

        The formats and their old name RAW are capture.backends.base's
        (IMAGE_FORMATS, normalise_image_format). Imported here, not at the
        top, so opening the registry does not load the backends.
        """
        from .backends.base import normalise_image_format
        return normalise_image_format(value) is not None

    def update_image_format(self, hardware_id: str, image_format: str) -> None:
        """Persist the capture format chosen for this camera body.

        Keyed by hardware id for the same reason as the zoom step. The value
        is stored under its current name, so the old name RAW is written as
        RAW+JPEG. A body with no "image_format" key has never had one chosen:
        a CHDK body then captures JPEG, and a gphoto2 DSLR captures in the
        format the camera holds until one is stored (the backend stores that
        format at the first session that opens on the body). The time of the
        change is recorded.

        Raises:
            ValueError: image_format is not a capture format.
            KeyError: hardware_id is not a camera the registry knows about.
        """
        from .backends.base import IMAGE_FORMATS, normalise_image_format

        stored = normalise_image_format(image_format)
        if stored is None:
            raise ValueError(
                f"image format must be one of {', '.join(IMAGE_FORMATS)}; "
                f"got {image_format!r}"
            )

        def change(cameras: Dict) -> None:
            if hardware_id not in cameras["cameras"]:
                raise KeyError(hardware_id)
            entry = cameras["cameras"][hardware_id]
            entry["image_format"] = stored
            entry["image_format_updated_at"] = datetime.now(timezone.utc).isoformat()

        self._mutate(change)

    def adopt_image_format(
        self, hardware_id: str, image_format: str, info: Dict, camera_index: int
    ):
        """Store image_format for the body only if its entry holds no format.

        The entry is read from the file inside the registry's write lock, so
        a format stored after an earlier read is never replaced. A body the
        registry does not know is registered first, in the same write.
        Returns the value the entry holds afterwards: image_format when it
        was stored, or the value that was already there, as it is (which may
        name no format; the caller decides what that means).

        Raises:
            ValueError: image_format is not a capture format.
        """
        from .backends.base import IMAGE_FORMATS, normalise_image_format

        stored = normalise_image_format(image_format)
        if stored is None:
            raise ValueError(
                f"image format must be one of {', '.join(IMAGE_FORMATS)}; "
                f"got {image_format!r}"
            )
        result = {}

        def change(cameras: Dict) -> None:
            if hardware_id not in cameras["cameras"]:
                self._register_in(cameras, hardware_id, info, camera_index)
            entry = cameras["cameras"][hardware_id]
            if entry.get("image_format") is not None:
                result["value"] = entry["image_format"]
                return
            entry["image_format"] = stored
            entry["image_format_updated_at"] = datetime.now(timezone.utc).isoformat()
            result["value"] = stored

        self._mutate(change)
        return result["value"]

    def list_cameras(self) -> List[Dict]:
        """List all registered cameras."""
        return list(self.cameras["cameras"].values())
    
    def get_current_camera_mapping(self) -> Dict[int, str]:
        """
        Get mapping of current indices to hardware IDs.
        
        Returns:
            Dict mapping index -> hardware_id for currently connected cameras
        """
        detected = self.detect_cameras()
        return {idx: hw_id for idx, (hw_id, _) in detected.items()}

    # The role a body has, and the pair last confirmed together, are read
    # here and evaluated by capture.camera_roles. set_roles writes them; a
    # record written before NEH-342 has none, so every key is optional and a
    # missing one reads as None.
    ROLE_RECORD_KEYS = ("role", "role_confirmed_at", "usb_port_at_confirmation")

    # Every key set_roles writes on a body's record, and clears from a record
    # that loses its role.
    ROLE_WRITE_KEYS = ("role", "role_confirmed_at", "role_confirmed_by", "usb_port_at_confirmation")

    def set_roles(
        self,
        left_hardware_id: str,
        right_hardware_id: str,
        *,
        ports: Dict[str, Optional[str]],
        backend: str,
        confirmed_by: str,
    ) -> None:
        """Store the roles the operator confirmed for a pair of bodies (NEH-342).

        One _mutate, so one replace of cameras.json, does all of this: it
        writes role "left" on the first body's record and "right" on the
        second's, each with the time of confirmation (UTC, ISO 8601), the
        username that confirmed it and the body's USB socket at that time;
        it removes the role keys from every other record that held "left"
        or "right", so no two records hold the same role; and it stores the
        pair under the top-level "confirmed_pair" key. An absent body keeps
        the rest of its record. No other key of any record changes.

        Args:
            left_hardware_id: The body that photographs the left page.
            right_hardware_id: The body that photographs the right page.
            ports: The USB socket of each body, keyed "left" and "right";
                a missing or None value is stored as None.
            backend: The name of the active camera backend.
            confirmed_by: The username of the operator who confirmed.

        Raises:
            ValueError: an id is empty or not a string, or both are the same.
            KeyError: an id is not a camera the registry knows about. The
                caller registers a new body first.
        """
        for hw_id in (left_hardware_id, right_hardware_id):
            if not isinstance(hw_id, str) or not hw_id:
                raise ValueError(f"a hardware id must be a non-empty string; got {hw_id!r}")
        if left_hardware_id == right_hardware_id:
            raise ValueError(f"one body cannot hold both roles: {left_hardware_id}")

        chosen = {"left": left_hardware_id, "right": right_hardware_id}
        socket = {role: (ports or {}).get(role) for role in chosen}

        def change(cameras: Dict) -> None:
            records = cameras["cameras"]
            for hw_id in chosen.values():
                if hw_id not in records:
                    raise KeyError(hw_id)
            now = datetime.now(timezone.utc).isoformat()
            for hw_id, record in records.items():
                if hw_id not in chosen.values() and record.get("role") in chosen:
                    for key in self.ROLE_WRITE_KEYS:
                        record.pop(key, None)
            for role, hw_id in chosen.items():
                records[hw_id].update({
                    "role": role,
                    "role_confirmed_at": now,
                    "role_confirmed_by": confirmed_by,
                    "usb_port_at_confirmation": socket[role],
                })
            cameras["confirmed_pair"] = {
                "left": left_hardware_id,
                "right": right_hardware_id,
                "ports": dict(socket),
                "backend": backend,
                "confirmed_at": now,
                "confirmed_by": confirmed_by,
            }

        self._mutate(change)

    def get_role_record(self, hardware_id: str) -> Dict:
        """The role fields stored for this body, each None when absent.

        A body the registry does not know has a record of three Nones.
        """
        camera = self.cameras.get("cameras", {}).get(hardware_id) or {}
        return {key: camera.get(key) for key in self.ROLE_RECORD_KEYS}

    def get_role_records(self, hardware_ids) -> Dict[str, Dict]:
        """get_role_record for each of these hardware ids, keyed by id."""
        return {hw_id: self.get_role_record(hw_id) for hw_id in hardware_ids}

    def get_confirmed_pair(self) -> Optional[Dict[str, str]]:
        """The pair last confirmed together, {"left": hw_id, "right": hw_id}.

        None when the file holds no pair, or holds one that is not two
        non-empty hardware ids under "left" and "right".
        """
        pair = self.cameras.get("confirmed_pair")
        if not isinstance(pair, dict):
            return None
        left, right = pair.get("left"), pair.get("right")
        if not (isinstance(left, str) and left and isinstance(right, str) and right):
            return None
        return {"left": left, "right": right}


def initialize_camera_system(run_calibration: bool = True) -> Dict:
    """
    Initialize the camera system on a new machine.
    
    This detects all cameras, registers them, and optionally calibrates them.
    
    Args:
        run_calibration: Whether to run calibration for each camera
        
    Returns:
        Dictionary with registration results
    """
    from .calibration import CameraCalibration
    
    registry = CameraRegistry()
    detected = registry.detect_cameras()
    
    results = {
        "detected_count": len(detected),
        "cameras": {}
    }
    
    print(f"\n{'='*70}")
    print("CAMERA SYSTEM INITIALIZATION")
    print(f"{'='*70}")
    print(f"Detected {len(detected)} camera(s)\n")
    
    for idx, (hw_id, info) in detected.items():
        print(f"Camera {idx}: {info['model']}")
        print(f"  Hardware ID: {hw_id}")
        
        registered_id = registry.register_camera(idx)
        
        if run_calibration:
            print(f"  Running calibration...")
            cal = CameraCalibration(idx)
            focus_result = cal.calibrate_focus(verbose=False)
            
            if focus_result["success"]:
                print(f"  [OK] Focus calibrated: {focus_result['lens_position']:.2f} dioptres")
                registry.update_calibration(hw_id, cal.calibration_data)
            else:
                print(f"  [ERROR] Calibration failed")
        
        results["cameras"][idx] = {
            "hardware_id": hw_id,
            "model": info['model'],
            "registered": registered_id is not None
        }
        
        print()
    
    print(f"{'='*70}")
    print(f"Registry saved to: {registry.registry_path}")
    print(f"{'='*70}\n")
    
    return results
