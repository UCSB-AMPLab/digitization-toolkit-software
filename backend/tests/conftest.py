"""
Pytest configuration and fixtures for the Captua backend tests.

Version: 0.4.0
"""

import os
import sys
import pytest
import tempfile
import shutil
from pathlib import Path

# Add backend directory to path (parent of tests directory)
backend_dir = Path(__file__).parent.parent
if str(backend_dir) not in sys.path:
    sys.path.insert(0, str(backend_dir))


@pytest.fixture(scope="session")
def backend_root():
    """Return the backend root directory."""
    return Path(__file__).parent.parent


@pytest.fixture(scope="session")
def test_data_dir(backend_root):
    """Return the test data directory."""
    test_dir = backend_root / "test_data"
    test_dir.mkdir(exist_ok=True)
    return test_dir


@pytest.fixture
def temp_project_dir(tmp_path):
    """
    Create a temporary project directory for testing.
    
    Returns a Path object to a temporary directory that will be
    cleaned up after the test completes.
    """
    project_dir = tmp_path / "test_project"
    project_dir.mkdir(parents=True, exist_ok=True)
    (project_dir / "images" / "main").mkdir(parents=True, exist_ok=True)
    return project_dir


@pytest.fixture
def mock_camera_config():
    """Return a standard CameraConfig for testing."""
    from capture import CameraConfig
    
    return CameraConfig(
        camera_index=0,
        img_size=(1920, 1080),
        timeout=50,
        nopreview=True,
        quality=85,
        awb="auto",
        vflip=False,
        hflip=False,
    )


@pytest.fixture
def dual_camera_configs():
    """Return a tuple of two CameraConfigs for dual capture testing."""
    from capture import CameraConfig
    
    cam1 = CameraConfig(
        camera_index=0,
        img_size=(1920, 1080),
        timeout=50,
        nopreview=True,
        quality=85,
        awb="auto",
        vflip=False,
        hflip=False,
    )
    
    cam2 = CameraConfig(
        camera_index=1,
        img_size=(1920, 1080),
        timeout=50,
        nopreview=True,
        quality=85,
        awb="auto",
        vflip=False,
        hflip=False,
    )
    
    return cam1, cam2


@pytest.fixture
def override_projects_root(tmp_path, monkeypatch):
    """
    Override the PROJECTS_ROOT setting for testing.
    
    This fixture creates a temporary projects directory and patches
    the settings to use it, preventing tests from affecting real data.
    """
    test_projects_dir = tmp_path / "test_projects"
    test_projects_dir.mkdir(parents=True, exist_ok=True)
    
    monkeypatch.setenv("PROJECTS_ROOT", str(test_projects_dir))
    
    # Reload settings to pick up the new value
    from app.core import config
    import importlib
    importlib.reload(config)
    
    return test_projects_dir


def _is_camera_backend_unavailable(exc):
    """
    Return True if the given RuntimeError indicates the camera backend
    itself is unavailable on this platform (as opposed to a camera simply
    not being connected).

    Matches the four sources of this RuntimeError:
      - `Picamera2Backend.__init__` (capture/backends/picamera2_backend.py)
        raises "Picamera2Backend requires Linux ..." when Picamera2 failed to
        import off Linux (matched by the class name; "requires Linux" alone
        would also match the unrelated "Transform requires Linux" in
        `_still_config_args`).
      - `Picamera2Backend.__init__` raises "picamera2 failed to import: ..."
        when Picamera2 failed to import on Linux for a concrete reason.
      - capture/backends/__init__.py substitutes a stub Picamera2Backend
        whose constructor raises "picamera2 is not available on this
        system ..." when the real backend module itself fails to import
        (ImportError/ValueError from a numpy ABI mismatch).
      - capture/calibration.py raises "picamera2 is not available on this
        system" when _PICAMERA2_AVAILABLE is False.
    """
    message = str(exc)
    return (
        "Picamera2Backend" in message
        or "picamera2 failed to import" in message
        or "picamera2 is not available" in message
    )


@pytest.fixture
def skip_if_no_camera():
    """
    Skip test if no cameras are detected.

    Also skips when the camera backend itself cannot be initialised on this
    platform (see _is_camera_backend_unavailable).

    Usage:
        def test_camera_function(skip_if_no_camera):
            # Test will be skipped if no cameras found
            ...
    """
    from capture import is_camera_connected

    try:
        if not is_camera_connected(0):
            pytest.skip("No camera detected - skipping hardware test")
    except RuntimeError as e:
        if _is_camera_backend_unavailable(e):
            pytest.skip("Camera backend not available on this platform - skipping test")
        else:
            raise


@pytest.fixture
def skip_if_single_camera():
    """
    Skip test if fewer than 2 cameras are detected.

    Also skips when the camera backend itself cannot be initialised on this
    platform (see _is_camera_backend_unavailable).

    Usage:
        def test_dual_camera_function(skip_if_single_camera):
            # Test will be skipped if not enough cameras
            ...
    """
    from capture import is_camera_connected

    try:
        if not (is_camera_connected(0) and is_camera_connected(1)):
            pytest.skip("Dual cameras not detected - skipping test")
    except RuntimeError as e:
        if _is_camera_backend_unavailable(e):
            pytest.skip("Camera backend not available on this platform - skipping test")
        else:
            raise


@pytest.fixture(params=["subprocess", "picamera2"])
def camera_backend_type(request):
    """
    Parametrized fixture that runs tests with both backends.
    
    Usage:
        def test_with_both_backends(camera_backend_type):
            # This test will run twice, once for each backend
            backend_name = camera_backend_type
            ...
    """
    return request.param


@pytest.fixture
def set_camera_backend(monkeypatch, camera_backend_type):
    """
    Set the camera backend for testing via environment variable.
    
    Usage with camera_backend_type parametrization:
        def test_capture(set_camera_backend, camera_backend_type):
            # Backend is automatically set based on parameter
            ...
    """
    monkeypatch.setenv("CAMERA_BACKEND", camera_backend_type)
    
    from app.core import config
    import importlib
    importlib.reload(config)
    
    return camera_backend_type


# Pytest hooks
def pytest_configure(config):
    """Configure pytest with custom markers."""
    config.addinivalue_line(
        "markers", "camera: mark test as requiring camera hardware"
    )
    config.addinivalue_line(
        "markers", "slow: mark test as slow running"
    )
    config.addinivalue_line(
        "markers", "integration: mark test as integration test"
    )
    config.addinivalue_line(
        "markers", "unit: mark test as unit test"
    )
    config.addinivalue_line(
        "markers", "backend: mark test as camera backend specific"
    )
    config.addinivalue_line(
        "markers",
        "real_chdk_thread: let the CHDK backend start its real keep-alive "
        "thread; the test must stop it",
    )


def pytest_collection_modifyitems(config, items):
    """
    Modify test collection to add markers automatically.

    - Tests with "backend" in the node id get @pytest.mark.backend

    The camera marker is added in the backend's root conftest.py, by file
    (HARDWARE_TEST_FILES there), not here.
    """
    for item in items:
        if "backend" in item.nodeid.lower():
            item.add_marker(pytest.mark.backend)


# ==================== Database Fixtures ====================

@pytest.fixture
def db_session(override_projects_root):
    """
    Create a test database session with fresh schema.
    
    Each test gets its own SQLite database in a temporary file.
    """
    import tempfile
    from app.core.db import Base, engine, SessionLocal
    from sqlalchemy import create_engine

    # Import all models so their tables are registered on Base.metadata
    from app.models import (  # noqa: F401
        user, project, project_member, collection, record, camera, system_log,
        offsite_object, fisqua, unit_settings, capture_request, colour_card, adoption_request,
    )
    
    temp_db = tempfile.NamedTemporaryFile(suffix=".db", delete=False)
    temp_db.close()  # release the handle; SQLite reopens the file by name
    test_db_url = f"sqlite:///{temp_db.name}"
    
    # Parameters hidden, as app.core.db's engine hides them.
    test_engine = create_engine(test_db_url, connect_args={"check_same_thread": False},
                                hide_parameters=True)
    
    Base.metadata.create_all(test_engine)
    
    SessionLocal.configure(bind=test_engine)
    session = SessionLocal()
    
    yield session

    session.close()
    test_engine.dispose()  # close all pooled connections before removing the file
    Path(temp_db.name).unlink(missing_ok=True)


@pytest.fixture
def client(db_session):
    """
    Create a test client for API endpoints.
    """
    from fastapi.testclient import TestClient
    from app.main import app
    from app.api.deps import get_db_dependency
    
    def override_get_db():
        try:
            yield db_session
        finally:
            pass
    
    app.dependency_overrides[get_db_dependency] = override_get_db
    
    client = TestClient(app)
    yield client
    
    app.dependency_overrides.clear()


@pytest.fixture
def test_user(db_session):
    """
    Create a test user in the database.
    """
    from app.models.user import User
    from app.core.security import hash_password
    
    user = User(
        username="testuser",
        email="test@example.com",
        hashed_password=hash_password("testpassword"),
        is_active=True
    )
    db_session.add(user)
    db_session.commit()
    db_session.refresh(user)
    
    return user


@pytest.fixture
def test_project(db_session, test_user):
    """
    Create a test project in the database.
    """
    from app.models.project import Project
    
    project = Project(
        name="test_project",
        description="Test project for integration tests",
        created_by=test_user.username
    )
    db_session.add(project)
    db_session.commit()
    db_session.refresh(project)
    
    return project



@pytest.fixture(autouse=True)
def _clean_process_state():
    """Every test starts and ends with no unit work counted, no restart pending, no offsite block,
    a clear restart latch, no shutdown begun and no capture id in flight or closed: these are
    process-wide (app.core.unit_activity, app.core.restart_latch, app.core.capture_requests), so
    one test's leftovers would otherwise reach the next."""
    from app.core import capture_requests, restart_latch, unit_activity

    unit_activity._reset_for_tests()
    restart_latch._reset_for_tests()
    capture_requests._reset_for_tests()
    yield
    unit_activity._reset_for_tests()
    restart_latch._reset_for_tests()
    capture_requests._reset_for_tests()


@pytest.fixture(autouse=True)
def _dump_recipient(monkeypatch):
    """A valid age recipient for the catalogue dump, so a test that configures offsite upload has
    a unit whose backup prerequisites are all met (app.core.unit_mode.prerequisites), as a unit
    set up for the bucket has. A test of a missing or invalid recipient sets its own value.

    In the environment as well as on the settings: override_projects_root reloads
    app.core.config, and the reloaded settings read the environment.
    """
    import pyrage
    from app.core import config

    key = str(pyrage.x25519.Identity.generate().to_public())
    monkeypatch.setenv("CAPTUA_OFFSITE_DUMP_RECIPIENT", key)
    monkeypatch.setattr(config.settings, "OFFSITE_DUMP_RECIPIENT", key, raising=False)
    return key


class _UnstartedThread:
    """What the CHDK backend's _start_thread returns in a test: nothing ran."""

    def __init__(self, target, name):
        self.target = target
        self.name = name

    def join(self, timeout=None):
        pass

    def is_alive(self):
        return False


@pytest.fixture(autouse=True)
def _no_real_chdk_keepalive_thread(request, monkeypatch):
    """No test starts the CHDK backend's keep-alive thread unless it asks.

    The backend starts a daemon thread when it is built, and a test that
    builds one without stopping it would leave the thread running into the
    tests after it. A test marked real_chdk_thread gets the real thread and
    stops it itself.
    """
    if request.node.get_closest_marker("real_chdk_thread"):
        return
    import capture.backends.chdk_backend as chdk_backend

    monkeypatch.setattr(chdk_backend, "_start_thread", _UnstartedThread)


def _rpicam_listing_not_run():
    from app.core import camera_kind

    raise camera_kind.ProbeUnavailable("rpicam-still --list-cameras is not run in tests")


@pytest.fixture(autouse=True)
def _camera_kind_isolated(monkeypatch, tmp_path_factory):
    """No test reads or writes the unit's camera-kind store, or probes real hardware for cameras.

    The store (app.core.camera_kind) is a file of this test's own, made
    only when written; both detection probes find nothing unless a test
    stubs them; rpicam-still's camera list cannot be read (an unknown
    count) unless a test stubs it; and CAMERA_BACKEND is put back after the test on both live
    settings objects, since the lifespan writes the kind it resolves there.
    """
    from app.core import camera_kind, config
    from capture import service as capture_service

    path = tmp_path_factory.mktemp("camera-kind") / "camera-kind.json"
    monkeypatch.setattr(camera_kind, "store_path", lambda: path)
    monkeypatch.setattr(camera_kind, "_libcamera_count", lambda: 0)
    monkeypatch.setattr(camera_kind, "_canon_product_ids", lambda: [])
    monkeypatch.setattr(camera_kind, "_in_effect", None)
    monkeypatch.setattr(camera_kind, "_probe_failures", {}, raising=False)
    monkeypatch.setattr(camera_kind, "_built_recorded", False, raising=False)
    monkeypatch.setattr(camera_kind, "_applied_choice", None, raising=False)
    monkeypatch.setattr(camera_kind, "_ignored_environment", None, raising=False)
    monkeypatch.setattr(camera_kind, "_availability",
                        lambda: {"picamera2": True, "gphoto2": True, "chdk": True}, raising=False)
    monkeypatch.setattr(camera_kind, "_rpicam_available", lambda: True, raising=False)
    monkeypatch.setattr(camera_kind, "_rpicam_count", _rpicam_listing_not_run, raising=False)
    for settings in {id(config.settings): config.settings, id(capture_service.settings): capture_service.settings}.values():
        monkeypatch.setattr(settings, "CAMERA_BACKEND", settings.CAMERA_BACKEND)


@pytest.fixture(autouse=True)
def _gphoto2_init_backoff_isolated(monkeypatch):
    """Each test owns its process-wide failed-init back-off state."""
    from capture.backends import gphoto2_backend

    monkeypatch.setattr(gphoto2_backend, "_init_backoff", {})
