"""Audit events for a role change, an activation or deactivation, and a person's own password change (NEH-452).

System activity lists what system_logs holds. Before these events, a
change of role or of status, and a person's own password change, left no
row:

* PATCH /auth/users/{id}/role writes `user_role_changed`, actor the
  administrator, subject the user, detail "old -> new"; a role set to the
  role the user already has writes nothing;
* PATCH /auth/users/{id}/active writes `user_activated` or
  `user_deactivated`, and nothing when the status does not change;
* POST /auth/password-reset writes `user_password_changed` with the user
  as actor and subject, and nothing for a refused change.

No row holds a password.

    python -m pytest tests/unit/test_user_audit_events.py

Version: 0.4.0
"""

import pytest

OLD = "fake-old-pw-1"
NEW = "fake-new-pw-2"


def _make_user(db_session, username, role, is_active=True):
    from app.core.security import hash_password
    from app.models.user import User
    u = User(username=username, hashed_password=hash_password(OLD), role=role, is_active=is_active)
    db_session.add(u)
    db_session.commit()
    db_session.refresh(u)
    return u


def _rows(db_session, action):
    from app.models.system_log import SystemLog
    db_session.expire_all()
    return [(r.actor, r.subject, r.detail)
            for r in db_session.query(SystemLog).filter(SystemLog.action == action).all()]


@pytest.fixture
def admin(client, db_session):
    from app.api.auth import get_current_user
    from app.main import app
    me = _make_user(db_session, "jefa", "admin")
    app.dependency_overrides[get_current_user] = lambda: me
    return me


def test_a_role_change_is_recorded_with_the_old_and_new_role(client, db_session, admin):
    ana = _make_user(db_session, "ana", "reviewer")
    assert client.patch(f"/auth/users/{ana.id}/role", json={"role": "operator"}).status_code == 200
    assert _rows(db_session, "user_role_changed") == [("jefa", "ana", "reviewer -> operator")]


def test_setting_the_same_role_records_nothing(client, db_session, admin):
    ana = _make_user(db_session, "ana", "reviewer")
    assert client.patch(f"/auth/users/{ana.id}/role", json={"role": "reviewer"}).status_code == 200
    assert _rows(db_session, "user_role_changed") == []


def test_a_deactivation_and_an_activation_are_recorded(client, db_session, admin):
    ana = _make_user(db_session, "ana", "operator")
    assert client.patch(f"/auth/users/{ana.id}/active?is_active=false").status_code == 200
    assert client.patch(f"/auth/users/{ana.id}/active?is_active=true").status_code == 200
    assert _rows(db_session, "user_deactivated") == [("jefa", "ana", None)]
    assert _rows(db_session, "user_activated") == [("jefa", "ana", None)]


def test_a_status_set_to_what_it_is_records_nothing(client, db_session, admin):
    ana = _make_user(db_session, "ana", "operator")
    inactive = _make_user(db_session, "ines", "operator", is_active=False)
    assert client.patch(f"/auth/users/{ana.id}/active?is_active=true").status_code == 200
    assert client.patch(f"/auth/users/{inactive.id}/active?is_active=false").status_code == 200
    assert _rows(db_session, "user_activated") == []
    assert _rows(db_session, "user_deactivated") == []


def _signed_in(client, username):
    resp = client.post("/auth/login", json={"username": username, "password": OLD})
    assert resp.status_code == 200, resp.text
    return {"Authorization": f"Bearer {resp.json()['access_token']}"}


def test_ones_own_password_change_is_recorded_without_the_password(client, db_session):
    from app.models.system_log import SystemLog
    _make_user(db_session, "ana", "operator")
    headers = _signed_in(client, "ana")
    resp = client.post("/auth/password-reset", json={"old_password": OLD, "new_password": NEW}, headers=headers)
    assert resp.status_code == 200, resp.text
    assert _rows(db_session, "user_password_changed") == [("ana", "ana", None)]
    for row in db_session.query(SystemLog).all():
        assert OLD not in f"{row.actor} {row.subject} {row.detail}"
        assert NEW not in f"{row.actor} {row.subject} {row.detail}"


def test_a_refused_password_change_records_no_change(client, db_session):
    _make_user(db_session, "ana", "operator")
    headers = _signed_in(client, "ana")
    resp = client.post("/auth/password-reset", json={"old_password": "fake-wrong-pw", "new_password": NEW},
                       headers=headers)
    assert resp.status_code == 401
    assert _rows(db_session, "user_password_changed") == []
