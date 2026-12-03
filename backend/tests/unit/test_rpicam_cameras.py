"""Pi cameras listed through rpicam-still (NEH-455).

Where picamera2 cannot be imported (Raspberry Pi OS Trixie), the rpicam-still
driver serves the Pi camera kind. It lists its cameras from
`rpicam-still --list-cameras`, with the hardware id picamera2 gives the same
physical camera, so the device list, the camera registry, the page question
(NEH-342, NEH-427), the saved rotation (NEH-71, NEH-404) and the camera model
recorded with a capture work as they do for picamera2. The listing acquires
each camera, so the driver runs it only while no capture runs on it, keeps
the result for the life of the process, and runs it again only on a rescan.

Every rpicam-still call here is a fake: subprocess.run is replaced.

    python -m pytest tests/unit/test_rpicam_cameras.py

Version: 0.4.0
"""

import io
import logging
import subprocess
import threading

import pytest

import capture.service as capture_service
from app.core import camera_kind


PATH0 = "/base/axi/pcie@1000120000/rp1/i2c@88000/imx519@1a"
PATH1 = "/base/axi/pcie@1000120000/rp1/i2c@80000/imx519@1a"
HW0 = "imx519_88000"
HW1 = "imx519_80000"

# As the bench's Pi 5 prints it (Trixie, two IMX519 on CAM0 and CAM1).
TWO = f"""Available cameras
-----------------
0 : imx519 [4656x3496 10-bit RGGB] ({PATH0})
    Modes: 'SRGGB10_CSI2P' : 1280x720 [80.01 fps - (1048, 1042)/2560x1440 crop]
                             4656x3496 [9.00 fps - (0, 0)/4656x3496 crop]

1 : imx519 [4656x3496 10-bit RGGB] ({PATH1})
    Modes: 'SRGGB10_CSI2P' : 1280x720 [80.01 fps - (1048, 1042)/2560x1440 crop]
                             4656x3496 [9.00 fps - (0, 0)/4656x3496 crop]

"""
ONE = TWO.split("\n1 :")[0] + "\n"
NONE = "No cameras available!\n"


def _jpeg():
    import piexif
    from PIL import Image

    out = io.BytesIO()
    Image.new("RGB", (16, 16), "white").save(out, "JPEG", exif=piexif.dump({"0th": {}}))
    return out.getvalue()


class _Rpicam:
    """subprocess.run as rpicam-still answers: the listing, and captures that write a JPEG."""

    def __init__(self, listing=TWO, returncode=0):
        self.listing = listing
        self.returncode = returncode
        self.calls = []
        self.hold_capture = None   # an Event a capture waits on, once inside
        self.hold_listing = None   # an Event the listing waits on, once inside
        self.inside_capture = threading.Event()
        self.inside_listing = threading.Event()

    def listings(self):
        return sum(1 for c in self.calls if "--list-cameras" in c)

    def __call__(self, argv, **kwargs):
        argv = list(argv)
        assert not kwargs.get("shell")
        self.calls.append(argv)
        if "--list-cameras" in argv:
            self.inside_listing.set()
            if self.hold_listing is not None:
                assert self.hold_listing.wait(10)
            return subprocess.CompletedProcess(argv, self.returncode, stdout=self.listing, stderr="")
        out = argv[argv.index("-o") + 1]
        with open(out, "wb") as f:
            f.write(_jpeg())
        self.inside_capture.set()
        if self.hold_capture is not None:
            assert self.hold_capture.wait(10)
        return subprocess.CompletedProcess(argv, 0, stdout="", stderr="")


@pytest.fixture
def rpicam(monkeypatch):
    fake = _Rpicam()
    monkeypatch.setattr(subprocess, "run", fake)
    return fake


@pytest.fixture
def driver(rpicam):
    from capture.backends.subprocess_backend import RpicamBackend

    return RpicamBackend(logging.getLogger("test-rpicam"))


def _serving(monkeypatch, driver):
    """The unit as on Trixie: the kind picamera2, served by this rpicam-still driver."""
    from app.core import config

    for settings in {id(config.settings): config.settings, id(capture_service.settings): capture_service.settings}.values():
        monkeypatch.setattr(settings, "CAMERA_BACKEND", "picamera2")
    monkeypatch.setattr(camera_kind, "_availability", lambda: {"picamera2": False, "gphoto2": True, "chdk": True})
    monkeypatch.setattr(camera_kind, "_rpicam_available", lambda: True)
    monkeypatch.setattr(capture_service, "_backend", driver)
    monkeypatch.setattr(capture_service, "get_backend", lambda: driver)
    return driver


# ---------------------------------------------------------------------------
# The parser
# ---------------------------------------------------------------------------

@pytest.mark.unit
def test_two_cameras_are_read_with_index_model_and_path():
    from capture.rpicam_cameras import parse_camera_list

    assert parse_camera_list(TWO) == [
        {"index": 0, "model": "imx519", "id": PATH0},
        {"index": 1, "model": "imx519", "id": PATH1},
    ]


@pytest.mark.unit
def test_one_camera_and_none():
    from capture.rpicam_cameras import parse_camera_list

    assert parse_camera_list(ONE) == [{"index": 0, "model": "imx519", "id": PATH0}]
    assert parse_camera_list(NONE) == []


@pytest.mark.unit
def test_a_camera_line_without_a_path_has_no_id():
    from capture.rpicam_cameras import parse_camera_list

    text = "Available cameras\n-----------------\n0 : imx519 [4656x3496]\n"
    assert parse_camera_list(text) == [{"index": 0, "model": "imx519", "id": None}]


@pytest.mark.unit
@pytest.mark.parametrize("text", [
    "",
    "something else entirely\n",
    "Available cameras\n-----------------\n",
    f"Available cameras\n-----------------\n0 : imx519 [x] ({PATH0})\n2 : imx519 [x] ({PATH1})\n",
    f"No cameras available!\nAvailable cameras\n-----------------\n0 : imx519 [x] ({PATH0})\n",
])
def test_a_listing_that_cannot_be_read_is_refused(text):
    from capture.rpicam_cameras import CameraListUnreadable, parse_camera_list

    with pytest.raises(CameraListUnreadable):
        parse_camera_list(text)


# ---------------------------------------------------------------------------
# The hardware id: the one picamera2 gives the same camera
# ---------------------------------------------------------------------------

@pytest.mark.unit
def test_the_hardware_id_is_model_and_i2c_bus():
    from capture.rpicam_cameras import libcamera_hardware_id

    assert libcamera_hardware_id("imx519", PATH0, 0) == HW0
    assert libcamera_hardware_id("imx519", PATH1, 1) == HW1
    assert libcamera_hardware_id("imx519", "/base/soc/imx519@1a", 0) == "imx519_imx519@1a"
    assert libcamera_hardware_id("imx519", None, 3) == "imx519_idx3"


@pytest.mark.unit
def test_the_picamera2_driver_gives_the_same_ids_for_the_same_cameras(driver):
    from capture.backends.picamera2_backend import Picamera2Backend

    picam = object.__new__(Picamera2Backend)
    picam._camera_info = [{"Model": "imx519", "Id": PATH0, "Location": 2},
                          {"Model": "imx519", "Id": PATH1, "Location": 2}]
    picam._cameras = {}
    assert [d["hardware_id"] for d in picam.list_devices()] == [HW0, HW1]
    assert [d["hardware_id"] for d in driver.list_devices()] == [HW0, HW1]


@pytest.mark.unit
def test_the_registrys_picamera2_lookup_gives_the_same_ids(monkeypatch, client):
    import capture.camera_registry as cr

    class _Picamera2:
        @staticmethod
        def global_camera_info():
            return [{"Model": "imx519", "Id": PATH0, "Location": 2},
                    {"Model": "imx519", "Id": PATH1, "Location": 2}]

    monkeypatch.setattr(cr, "_PICAMERA2_AVAILABLE", True)
    monkeypatch.setattr(cr, "Picamera2", _Picamera2)
    monkeypatch.setattr(capture_service.settings, "CAMERA_BACKEND", "picamera2")
    assert cr.CameraRegistry.get_camera_hardware_id(0)[0] == HW0
    assert cr.CameraRegistry.get_camera_hardware_id(1)[0] == HW1


# ---------------------------------------------------------------------------
# The driver's list, its cache and its rescan
# ---------------------------------------------------------------------------

@pytest.mark.unit
def test_the_driver_lists_its_cameras(driver, rpicam):
    assert driver.list_devices() == [
        {"index": 0, "model": "imx519", "hardware_id": HW0, "serial": None, "location": None,
         "has_aperture_control": False, "supports_zoom": False},
        {"index": 1, "model": "imx519", "hardware_id": HW1, "serial": None, "location": None,
         "has_aperture_control": False, "supports_zoom": False},
    ]
    assert rpicam.calls == [["rpicam-still", "--list-cameras"]]


@pytest.mark.unit
def test_the_list_is_read_once_and_kept(driver, rpicam, tmp_path):
    from capture.camera import CameraConfig

    driver.list_devices()
    driver.list_devices()
    assert driver.is_camera_connected(0) is True
    assert driver.is_camera_connected(1) is True
    assert driver.is_camera_connected(2) is False
    driver.capture_image(tmp_path / "a.jpg", CameraConfig(camera_index=0))
    assert rpicam.listings() == 1


@pytest.mark.unit
def test_a_capture_runs_no_listing_of_its_own(driver, rpicam, tmp_path):
    from capture.camera import CameraConfig

    assert driver.is_camera_connected(0) is True
    driver.capture_image(tmp_path / "a.jpg", CameraConfig(camera_index=0))
    driver.capture_image(tmp_path / "b.jpg", CameraConfig(camera_index=1))
    assert rpicam.listings() == 1
    assert sum(1 for c in rpicam.calls if "-o" in c) == 2


@pytest.mark.unit
def test_a_rescan_lists_again(driver, rpicam):
    driver.list_devices()
    rpicam.listing = ONE
    assert [d["hardware_id"] for d in driver.rescan()] == [HW0]
    assert rpicam.listings() == 2
    assert driver.is_camera_connected(1) is False


@pytest.mark.unit
def test_a_listing_that_fails_is_not_kept(driver, rpicam):
    rpicam.returncode = 255
    with pytest.raises(RuntimeError):
        driver.list_devices()
    assert driver.is_camera_connected(0) is False
    rpicam.returncode = 0
    assert len(driver.list_devices()) == 2


@pytest.mark.unit
def test_the_model_and_count_come_from_the_list_kept(driver, rpicam):
    assert driver.camera_model(0) is None
    assert driver.held_body_count() is None
    assert rpicam.calls == []
    driver.list_devices()
    assert driver.camera_model(0) == "imx519"
    assert driver.camera_model(1) == "imx519"
    assert driver.camera_model(2) is None
    assert driver.held_body_count() == 2


@pytest.mark.unit
def test_a_listing_waits_for_a_capture_in_progress(driver, rpicam, tmp_path):
    from capture.camera import CameraConfig

    driver.list_devices()
    rpicam.hold_capture = threading.Event()
    rpicam.inside_listing.clear()
    shot = threading.Thread(target=driver.capture_image, args=(tmp_path / "a.jpg", CameraConfig(camera_index=1)))
    shot.start()
    assert rpicam.inside_capture.wait(5)
    rescan = threading.Thread(target=driver.rescan)
    rescan.start()
    assert not rpicam.inside_listing.wait(0.3), "the listing ran while a capture was in progress"
    rpicam.hold_capture.set()
    shot.join(5)
    rescan.join(5)
    assert rpicam.inside_listing.is_set()
    assert not shot.is_alive() and not rescan.is_alive()


@pytest.mark.unit
def test_a_capture_waits_for_a_listing_in_progress(driver, rpicam, tmp_path):
    from capture.camera import CameraConfig

    driver.list_devices()
    rpicam.hold_listing = threading.Event()
    rpicam.inside_listing.clear()
    rescan = threading.Thread(target=driver.rescan)
    rescan.start()
    assert rpicam.inside_listing.wait(5)
    rpicam.inside_capture.clear()
    shot = threading.Thread(target=driver.capture_image, args=(tmp_path / "a.jpg", CameraConfig(camera_index=0)))
    shot.start()
    assert not rpicam.inside_capture.wait(0.3), "a capture ran while the cameras were being listed"
    rpicam.hold_listing.set()
    rescan.join(5)
    shot.join(5)
    assert rpicam.inside_capture.is_set()


@pytest.mark.unit
def test_the_report_at_request_time_lists_nothing(monkeypatch, driver, rpicam):
    _serving(monkeypatch, driver)
    monkeypatch.setattr(camera_kind, "_libcamera_count", lambda: (_ for _ in ()).throw(
        camera_kind.ProbeUnavailable("picamera2 cannot be imported")))
    monkeypatch.setattr(camera_kind, "_in_effect", {"kind": "picamera2", "source": "stored"})
    assert camera_kind.report(driver)["connected"]["picamera2"] is None
    assert rpicam.calls == []
    driver.list_devices()
    assert camera_kind.report(driver)["connected"]["picamera2"] == 2
    assert rpicam.listings() == 1


# ---------------------------------------------------------------------------
# The registry, the device list and the page question
# ---------------------------------------------------------------------------

@pytest.mark.unit
def test_the_registry_reads_the_ids_from_the_rpicam_driver(monkeypatch, client, driver, rpicam):
    from capture.camera_registry import CameraRegistry

    _serving(monkeypatch, driver)
    assert CameraRegistry.get_camera_hardware_id(0)[0] == HW0
    assert CameraRegistry.get_camera_hardware_id(1)[0] == HW1
    assert {i: hw for i, (hw, _info) in CameraRegistry().detect_cameras().items()} == {0: HW0, 1: HW1}
    assert rpicam.listings() == 1


@pytest.mark.unit
def test_where_picamera2_imports_the_registry_never_asks_the_driver(monkeypatch, client):
    import capture.camera_registry as cr

    class _Picamera2:
        @staticmethod
        def global_camera_info():
            return [{"Model": "imx519", "Id": PATH0, "Location": 2}]

    class _NoListing:
        def list_devices(self):
            raise AssertionError("the registry asked the driver for its list")

    monkeypatch.setattr(cr, "_PICAMERA2_AVAILABLE", True)
    monkeypatch.setattr(cr, "Picamera2", _Picamera2)
    monkeypatch.setattr(capture_service.settings, "CAMERA_BACKEND", "picamera2")
    monkeypatch.setattr(camera_kind, "_availability", lambda: {"picamera2": True, "gphoto2": True, "chdk": True})
    monkeypatch.setattr(capture_service, "get_backend", lambda: _NoListing())
    assert cr.CameraRegistry.get_camera_hardware_id(0)[0] == HW0
    assert {i: hw for i, (hw, _info) in cr.CameraRegistry().detect_cameras().items()} == {0: HW0}


def _api(client):
    from tests.unit.test_camera_roles_route import _client_as

    return _client_as(client, "op", "operator")


@pytest.mark.unit
def test_the_device_list_and_the_page_question(monkeypatch, client, driver, rpicam):
    from app.api import cameras as cameras_api

    _serving(monkeypatch, driver)
    api = _api(client)
    devices = api.get("/cameras/devices").json()
    assert [(d["index"], d["hardware_id"], d["model"]) for d in devices] == [(0, HW0, "imx519"), (1, HW1, "imx519")]
    setup = api.get("/cameras/setup").json()
    assert setup["needs_setup"] is True
    assert [(r["code"], r["hardware_ids"]) for r in setup["reasons"]] == [("role_unconfirmed", sorted([HW0, HW1]))]
    with pytest.raises(Exception) as refused:
        cameras_api._refuse_a_capture_while_camera_setup_is_needed()
    assert refused.value.status_code == 409

    resp = api.put("/cameras/roles", json={"left": {"hardware_id": HW0}, "right": {"hardware_id": HW1}})
    assert resp.status_code == 200, resp.text
    assert resp.json()["setup"]["needs_setup"] is False
    assert api.get("/cameras/setup").json()["needs_setup"] is False
    cameras_api._refuse_a_capture_while_camera_setup_is_needed()
    rows = {d["hardware_id"]: d for d in api.get("/cameras/devices").json()}
    assert (rows[HW0]["role"], rows[HW0]["orientation"]) == ("left", 270)
    assert (rows[HW1]["role"], rows[HW1]["orientation"]) == ("right", 90)
    assert rpicam.listings() == 1


# ---------------------------------------------------------------------------
# The rotation saved for each camera, applied to its captures
# ---------------------------------------------------------------------------

def _orientation(path):
    import piexif

    return piexif.load(str(path))["0th"].get(0x0112)


@pytest.mark.unit
def test_each_camera_captures_with_its_own_rotation(monkeypatch, client, driver, rpicam, tmp_path):
    import piexif
    from PIL import Image
    from capture.camera import CameraConfig
    from capture.project_manager import default_camera_config_from_registry

    _serving(monkeypatch, driver)
    api = _api(client)
    assert api.put("/cameras/roles", json={"left": {"hardware_id": HW0}, "right": {"hardware_id": HW1}}).status_code == 200
    resp = api.put("/cameras/1/orientation", json={"orientation": 180, "hardware_id": HW1})
    assert resp.status_code == 200, resp.text

    shots = {}
    for index in (0, 1):
        config_dict, hw_id = default_camera_config_from_registry(index, "low")
        assert hw_id == (HW0, HW1)[index]
        config = CameraConfig(**config_dict)
        config.rotation_from_body = True
        path, _meta = capture_service.capture_image(
            "p", config, output_filename=f"img_0001_c{index}.jpg", root=tmp_path)
        shots[index] = path
    assert _orientation(shots[0]) == 8   # 270: the left page's default
    assert _orientation(shots[1]) == 3   # 180: saved for camera 1

    data, _elapsed = capture_service.test_capture_bytes(1, "low")
    import tempfile, os
    fd, name = tempfile.mkstemp(suffix=".jpg", dir=tmp_path)
    os.write(fd, data)
    os.close(fd)
    assert _orientation(name) == 3
    assert not any("--rotation" in c for c in rpicam.calls)


@pytest.mark.unit
def test_the_model_of_the_camera_is_recorded_with_a_capture(monkeypatch, driver, rpicam):
    _serving(monkeypatch, driver)
    driver.list_devices()
    assert capture_service.get_backend().camera_model(1) == "imx519"
