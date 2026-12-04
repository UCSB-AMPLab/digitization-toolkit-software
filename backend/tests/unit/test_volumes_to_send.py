#!/usr/bin/env python3
"""NEH-457: the volumes whose new records wait to be sent to review (GET /collections/to-send).

A volume is listed exactly when its own page offers the enabled "Send N new
records": a real volume, sent to review before (a record in review,
approved, rejected or excluded), holding at least one record promote would
send (captured, and not missing an open side), and with no record waiting
for the retake of a rejection, which makes promote refuse it. The count is
what POST /collections/{id}/promote would send. Admin and operator only,
as promote is.

Run with: python -m pytest tests/unit/test_volumes_to_send.py

Version: 0.4.1
"""

import pytest


def _user(username, role):
    from app.models.user import User
    return User(username=username, email=f"{username}@example.com",
                hashed_password="x", role=role, is_active=True)


def _client_as(client, username, role):
    from app.main import app
    from app.api.auth import get_current_user
    app.dependency_overrides[get_current_user] = lambda: _user(username, role)
    return client


def _project(db_session, name="P", testing=False):
    from app.models.project import Project
    from app.core.project_names import TESTING_PROJECT_PREFIX
    stored = (TESTING_PROJECT_PREFIX + name) if testing else name
    proj = db_session.query(Project).filter(Project.name == stored).first()
    if proj is None:
        proj = Project(name=stored, testing=testing)
        db_session.add(proj)
        db_session.commit()
        db_session.refresh(proj)
    return proj


def _volume(db_session, name, stem=None, parent=None, testing=False):
    from app.models.collection import Collection
    if parent is not None:
        col = Collection(name=name, parent_collection_id=parent.id, filename_stem=stem)
    else:
        col = Collection(name=name, project_id=_project(db_session, testing=testing).id,
                         filename_stem=stem, testing=testing)
    db_session.add(col)
    db_session.commit()
    db_session.refresh(col)
    return col


def _record(db_session, col, status="captured", name="f.jpg", missing_side=None, rejected_image=False):
    from app.models.record import Record, RecordImage, RecordRejection
    rec = Record(title=name, collection_id=col.id, status=status, capture_mode="single",
                 missing_side=missing_side)
    db_session.add(rec)
    db_session.commit()
    db_session.refresh(rec)
    rejection_id = None
    if rejected_image:
        rej = RecordRejection(record_id=rec.id, predefined_reason="blur", rejected_by="rev")
        db_session.add(rej)
        db_session.commit()
        rejection_id = rej.id
    db_session.add(RecordImage(record_id=rec.id, filename=name, file_path=f"/{name}",
                               format="jpg", role="single", is_current=True, rejection_id=rejection_id))
    db_session.commit()
    db_session.refresh(rec)
    return rec


def _to_send(client, role="operator"):
    resp = _client_as(client, "u", role).get("/collections/to-send")
    assert resp.status_code == 200, resp.text
    return resp.json()


@pytest.mark.unit
def test_a_volume_never_sent_is_not_listed(client, db_session):
    col = _volume(db_session, "Tomo 1")
    _record(db_session, col, name="a.jpg")
    _record(db_session, col, name="b.jpg")
    assert _to_send(client) == []


@pytest.mark.unit
def test_a_volume_sent_before_with_captured_records_is_listed(client, db_session):
    col = _volume(db_session, "Tomo 2", stem="ahrb-tomo-2")
    _record(db_session, col, status="approved", name="ok.jpg")
    _record(db_session, col, status="in_review", name="r.jpg")
    _record(db_session, col, name="new1.jpg")
    _record(db_session, col, name="new2.jpg")
    assert _to_send(client) == [{
        "collectionId": col.id,
        "projectId": col.project_id,
        "name": "Tomo 2",
        "filenameStem": "ahrb-tomo-2",
        "toSend": 2,
    }]


@pytest.mark.unit
@pytest.mark.parametrize("sent", ["in_review", "approved", "excluded"])
def test_any_record_sent_and_ruled_on_or_not_counts_as_sent_before(client, db_session, sent):
    col = _volume(db_session, "Tomo 3")
    _record(db_session, col, status=sent, name="old.jpg")
    _record(db_session, col, name="new.jpg")
    assert [v["collectionId"] for v in _to_send(client)] == [col.id]


@pytest.mark.unit
def test_a_volume_with_a_rejected_record_is_not_listed(client, db_session):
    col = _volume(db_session, "Tomo 4")
    _record(db_session, col, status="approved", name="ok.jpg")
    _record(db_session, col, status="rejected", name="bad.jpg")
    _record(db_session, col, name="new.jpg")
    assert _to_send(client) == []


@pytest.mark.unit
def test_a_volume_with_a_record_prepared_for_retake_is_not_listed(client, db_session):
    col = _volume(db_session, "Tomo 5")
    _record(db_session, col, status="approved", name="ok.jpg")
    _record(db_session, col, name="prepared.jpg", rejected_image=True)
    _record(db_session, col, name="new.jpg")
    assert _to_send(client) == []


@pytest.mark.unit
def test_an_open_missing_record_is_not_counted_and_does_not_hold_the_volume(client, db_session):
    col = _volume(db_session, "Tomo 6")
    _record(db_session, col, status="approved", name="ok.jpg")
    _record(db_session, col, name="missing.jpg", missing_side="left")
    _record(db_session, col, name="new.jpg")
    assert [(v["collectionId"], v["toSend"]) for v in _to_send(client)] == [(col.id, 1)]


@pytest.mark.unit
def test_a_volume_whose_only_captured_records_miss_a_side_is_not_listed(client, db_session):
    col = _volume(db_session, "Tomo 7")
    _record(db_session, col, status="approved", name="ok.jpg")
    _record(db_session, col, name="missing.jpg", missing_side="left")
    assert _to_send(client) == []


@pytest.mark.unit
def test_a_handed_over_volume_is_not_listed(client, db_session):
    col = _volume(db_session, "Tomo 8")
    _record(db_session, col, status="approved", name="ok.jpg")
    _record(db_session, col, status="in_review", name="r.jpg")
    assert _to_send(client) == []


@pytest.mark.unit
def test_a_testing_volume_is_not_listed(client, db_session):
    col = _volume(db_session, "Prueba", testing=True)
    _record(db_session, col, status="approved", name="ok.jpg")
    _record(db_session, col, name="new.jpg")
    assert _to_send(client, role="admin") == []
    assert _to_send(client, role="operator") == []


@pytest.mark.unit
def test_the_testing_space_is_an_administrators_with_space_testing(client, db_session):
    real = _volume(db_session, "Tomo real")
    testing = _volume(db_session, "Prueba", testing=True)
    for col in (real, testing):
        _record(db_session, col, status="approved", name="ok.jpg")
        _record(db_session, col, name="new.jpg")
    admin = _client_as(client, "a", "admin").get("/collections/to-send", params={"space": "testing"})
    assert admin.status_code == 200, admin.text
    assert [v["collectionId"] for v in admin.json()] == [testing.id]
    assert [v["collectionId"] for v in _to_send(client)] == [real.id]
    operator = _client_as(client, "o", "operator").get("/collections/to-send", params={"space": "testing"})
    assert operator.status_code == 403, operator.text


@pytest.mark.unit
@pytest.mark.parametrize("role", ["reviewer", "testing"])
def test_only_the_roles_that_send_to_review_may_ask(client, db_session, role):
    col = _volume(db_session, "Tomo 9")
    _record(db_session, col, status="approved", name="ok.jpg")
    _record(db_session, col, name="new.jpg")
    resp = _client_as(client, "u", role).get("/collections/to-send")
    assert resp.status_code == 403, resp.text


@pytest.mark.unit
def test_the_count_is_what_promote_sends(client, db_session):
    col = _volume(db_session, "Tomo 10")
    _record(db_session, col, status="approved", name="ok.jpg")
    _record(db_session, col, name="missing.jpg", missing_side="left")
    for i in range(3):
        _record(db_session, col, name=f"new{i}.jpg")
    [listed] = _to_send(client)
    resp = _client_as(client, "op", "operator").post(f"/collections/{col.id}/promote")
    assert resp.status_code == 200, resp.text
    assert resp.json()["promoted"] == listed["toSend"] == 3
    assert _to_send(client) == []


@pytest.mark.unit
def test_most_records_first_then_by_name_and_a_nested_volume_names_its_project(client, db_session):
    parent = _volume(db_session, "Serie")
    small = _volume(db_session, "B tomo")
    nested = _volume(db_session, "A tomo", parent=parent)
    big = _volume(db_session, "C tomo")
    for col, n in ((small, 1), (nested, 1), (big, 3)):
        _record(db_session, col, status="approved", name="ok.jpg")
        for i in range(n):
            _record(db_session, col, name=f"n{i}.jpg")
    body = _to_send(client)
    assert [v["collectionId"] for v in body] == [big.id, nested.id, small.id]
    assert {v["collectionId"]: v["projectId"] for v in body}[nested.id] == parent.project_id


@pytest.mark.unit
def test_the_number_of_statements_does_not_grow_with_the_volumes(client, db_session):
    from sqlalchemy import event

    def statements(n_volumes):
        for i in range(n_volumes):
            parent = _volume(db_session, f"Serie {n_volumes}-{i}")
            col = _volume(db_session, f"Tomo {n_volumes}-{i}", parent=parent)
            _record(db_session, col, status="approved", name="ok.jpg")
            _record(db_session, col, name="new.jpg")
        seen = []
        bind = db_session.get_bind()

        def count(*_args):
            seen.append(1)

        event.listen(bind, "before_cursor_execute", count)
        try:
            body = _to_send(client)
        finally:
            event.remove(bind, "before_cursor_execute", count)
        return len(body), len(seen)

    listed_one, one = statements(1)
    listed_six, six = statements(5)
    assert (listed_one, listed_six) == (1, 6)
    assert one == six
