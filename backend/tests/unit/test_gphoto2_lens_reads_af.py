"""GPhoto2Backend.lens_reads_af: the body's focusmode, read live under the camera lock (NEH-335).

"Manual" and "MF" are manual focus; any other value ("One Shot" on a T7) is
AF. The widget is read at the moment of asking, not taken from the session's
open, because the lens switch can be moved during a session. A widget that
cannot be read answers None: the capture routes then refuse nothing.

The real _PTPSession runs against the fake libgphoto2 of
test_gphoto2_stored_format.py.

Version: 0.4.0
"""

import pytest

from tests.unit.test_gphoto2_stored_format import (  # noqa: F401  (fixtures)
    LOGGER, PORT_A, SERIAL_A, backend, registry, rig, system_log,
)


@pytest.mark.unit
def test_a_lens_on_manual_does_not_read_af(rig, backend):
    rig.add(PORT_A, SERIAL_A)

    assert backend.lens_reads_af(0) is False


@pytest.mark.unit
@pytest.mark.parametrize("mode", ["One Shot", "AI Focus", "AI Servo"])
def test_a_lens_on_af_reads_af(rig, backend, mode):
    rig.add(PORT_A, SERIAL_A)["focusmode"] = mode

    assert backend.lens_reads_af(0) is True


@pytest.mark.unit
def test_a_switch_moved_after_the_session_opened_is_read(rig, backend):
    body = rig.add(PORT_A, SERIAL_A)
    assert backend.lens_reads_af(0) is False

    body["focusmode"] = "One Shot"
    assert backend.lens_reads_af(0) is True

    body["focusmode"] = "MF"
    assert backend.lens_reads_af(0) is False


@pytest.mark.unit
def test_a_focusmode_that_cannot_be_read_answers_none(rig, backend):
    rig.add(PORT_A, SERIAL_A)
    rig.unreadable.add((PORT_A, "focusmode"))

    assert backend.lens_reads_af(0) is None


@pytest.mark.unit
def test_a_session_opened_on_af_logs_what_af_does_without_a_figure(rig, backend, caplog):
    rig.add(PORT_A, SERIAL_A)["focusmode"] = "One Shot"

    with caplog.at_level("WARNING", logger=LOGGER):
        backend.lens_reads_af(0)

    lines = [r.getMessage() for r in caplog.records if "focusmode=" in r.getMessage()]
    assert len(lines) == 1, lines
    assert "refuse the shutter" in lines[0]
    assert "waits for its deadline" in lines[0]
    assert "set the lens to MF" in lines[0]
    assert "12s" not in lines[0]
