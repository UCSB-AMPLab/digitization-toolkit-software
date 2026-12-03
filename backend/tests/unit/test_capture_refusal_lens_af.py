"""The capture routes refuse a page while a lens reads AF, unless the request allows it (NEH-335).

A Canon DSLR whose lens is on AF can refuse the shutter when it cannot
focus, and the capture then waits its whole deadline; on a blank page it can
focus on the glass and not on the book. POST /cameras/capture and POST
/cameras/capture/dual therefore read the focus mode of each camera they
would trigger (CameraBackend.lens_reads_af, read live) and refuse 409
`lens_on_af`, naming the cameras that read AF, before any number is taken
or camera triggered, and before the turn lock a volume's first capture
takes. Retakes and inserts are refused alike. A request with
`allow_lens_af` true is taken: the screen's "Capture anyway" sends it, and it
holds for that one request. A camera that cannot tell (None: CHDK, the Pi
cameras, a failed read) and a backend without the method refuse nothing, as
before. The test captures are never refused.

The unit and the fake camera are those of test_capture_refusals_set_up.py.

    python -m pytest tests/unit/test_capture_refusal_lens_af.py

Version: 0.4.0
"""

import pytest

import capture.service as capture_service
from capture.backends.base import CameraBackend
from tests.unit.test_capture_refusals_set_up import (
    _RigBackend, _counts, _dual, _ok, _refused, _single, _single_record, _write_roles, _cid,
)
from tests.unit.test_colour_card import _volume
from tests.unit.test_testing_space_capture import (  # noqa: F401  (fixtures)
    backend, lookups, unit,
)


class _LensBackend(_RigBackend):
    """The two-body fake camera, with a focus mode reading per index."""

    def __init__(self):
        super().__init__()
        self.af = {0: False, 1: False}
        self.af_reads = []
        self.af_error = None

    def lens_reads_af(self, camera_index):
        self.af_reads.append(camera_index)
        if self.af_error is not None:
            raise self.af_error
        return self.af.get(camera_index)


@pytest.fixture
def lens(unit, monkeypatch):
    b = _LensBackend()
    monkeypatch.setattr(capture_service, "get_backend", lambda: b)
    unit.backend = b
    _write_roles(confirmed=True)
    return unit


def _send(unit, kind, single_id=None, **extra):
    vid = unit.real_volume.id
    return {
        "single": lambda: _single(unit, vid, **extra),
        "dual": lambda: _dual(unit, vid, **extra),
        "insert": lambda: _dual(unit, vid, after_record_id=unit.real_record_id, **extra),
        "single_retake": lambda: _single(unit, vid, record_id=single_id, **extra),
        "dual_retake": lambda: _dual(unit, vid, record_id=unit.real_record_id, **extra),
    }[kind]()


KINDS = ["single", "dual", "insert", "single_retake", "dual_retake"]


@pytest.mark.unit
def test_the_base_backend_cannot_tell():
    assert CameraBackend.lens_reads_af(object(), 0) is None


@pytest.mark.unit
@pytest.mark.parametrize("kind", KINDS)
def test_every_capture_is_refused_while_camera_0_reads_af(lens, kind):
    single_id = _single_record(lens, lens.real_volume.id)
    lens.backend.af[0] = True
    shots, counts = list(lens.backend.requested), _counts(lens)

    detail = _refused(_send(lens, kind, single_id), "lens_on_af")

    assert detail["cameras"] == [0]
    assert lens.backend.requested == shots, "a refused capture never reaches the shutter"
    assert _counts(lens) == counts


@pytest.mark.unit
def test_a_dual_capture_names_each_camera_that_reads_af(lens):
    lens.backend.af[1] = True
    assert _refused(_dual(lens, lens.real_volume.id), "lens_on_af")["cameras"] == [1]

    lens.backend.af[0] = True
    assert _refused(_dual(lens, lens.real_volume.id), "lens_on_af")["cameras"] == [0, 1]


@pytest.mark.unit
def test_a_single_capture_reads_only_its_own_camera(lens):
    lens.backend.af[1] = True

    _ok(_single(lens, lens.real_volume.id))

    assert set(lens.backend.af_reads) == {0}


@pytest.mark.unit
@pytest.mark.parametrize("kind", KINDS)
def test_a_capture_that_allows_af_is_taken(lens, kind):
    single_id = _single_record(lens, lens.real_volume.id)
    lens.backend.af = {0: True, 1: True}

    _ok(_send(lens, kind, single_id, allow_lens_af=True))


@pytest.mark.unit
def test_the_allowance_holds_for_its_own_request_only(lens):
    lens.backend.af[0] = True

    _ok(_dual(lens, lens.real_volume.id, allow_lens_af=True))
    _refused(_dual(lens, lens.real_volume.id), "lens_on_af")


@pytest.mark.unit
def test_a_camera_that_cannot_tell_refuses_nothing(lens):
    lens.backend.af = {0: None, 1: None}

    _ok(_single(lens, lens.real_volume.id))
    _ok(_dual(lens, lens.real_volume.id))


@pytest.mark.unit
def test_a_reading_that_fails_refuses_nothing(lens):
    lens.backend.af_error = RuntimeError("PTP I/O error")

    _ok(_dual(lens, lens.real_volume.id))


@pytest.mark.unit
def test_a_backend_without_the_reading_refuses_nothing(unit, monkeypatch):
    b = _RigBackend()
    monkeypatch.setattr(capture_service, "get_backend", lambda: b)
    unit.backend = b
    _write_roles(confirmed=True)

    _ok(_dual(unit, unit.real_volume.id))


@pytest.mark.unit
def test_a_repeated_capture_already_saved_is_answered_while_a_lens_reads_af(lens):
    cid = _cid()
    first = _ok(_dual(lens, lens.real_volume.id, client_capture_id=cid))
    lens.backend.af[0] = True

    again = _ok(_dual(lens, lens.real_volume.id, client_capture_id=cid))

    assert again["replayed"] is True and again["record_id"] == first["record_id"]


@pytest.mark.unit
def test_the_test_captures_are_not_refused_while_a_lens_reads_af(lens, monkeypatch):
    lens.backend.af[0] = True
    monkeypatch.setattr(capture_service, "test_capture_bytes",
                        lambda idx, res, focus_check=False: (b"\xff\xd8fake", 0.1))

    resp = lens.post("operator", "/cameras/test-capture/0")

    assert resp.status_code == 200, resp.text


# ---------------------------------------------------------------------------
# Where the refusal sits: before any number is taken and before the turn lock
# ---------------------------------------------------------------------------

@pytest.fixture
def watched(lens, monkeypatch):
    """The lens unit, with every number allocation and turn lock recorded."""
    from app.api import cameras as cameras_api
    from app.core import recapture_turn

    calls = {"numbers": [], "turn": []}
    take, lock = cameras_api._take_filename_index, recapture_turn.lock_turn

    def taking(*args, **kwargs):
        calls["numbers"].append(args[1])
        return take(*args, **kwargs)

    def locking(db):
        calls["turn"].append(True)
        return lock(db)

    monkeypatch.setattr(cameras_api, "_take_filename_index", taking)
    monkeypatch.setattr(recapture_turn, "lock_turn", locking)
    lens.calls = calls
    return lens


@pytest.mark.unit
@pytest.mark.parametrize("route", ["single", "dual"])
def test_a_refusal_takes_no_number_and_no_turn_lock_on_an_empty_volume(watched, route):
    send = _single if route == "single" else _dual
    v = _volume(watched, stem=f"xx-af-{route}", name=f"Tomo AF {route}")
    watched.backend.af[0] = True

    _refused(send(watched, v.id), "lens_on_af")

    assert watched.calls == {"numbers": [], "turn": []}


@pytest.mark.unit
@pytest.mark.parametrize("route", ["single", "dual"])
def test_the_same_capture_allowed_takes_its_number_and_the_turn_lock(watched, route):
    send = _single if route == "single" else _dual
    v = _volume(watched, stem=f"xx-af-ok-{route}", name=f"Tomo AF ok {route}")
    watched.backend.af[0] = True

    _ok(send(watched, v.id, allow_lens_af=True))

    assert watched.calls["numbers"] == [v.id]
    assert watched.calls["turn"], "a volume's first capture takes the turn lock"
