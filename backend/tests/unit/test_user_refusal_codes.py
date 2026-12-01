"""The refusals of the user routes carry a code (NEH-451).

The Users page shows each refusal in the interface's language, so each one
is answered with {code, message}. The message is the English text the route
sent before it had a code, which an older frontend shows as it is:

* POST /auth/register, 409 `username_or_email_exists`;
* PATCH /auth/users/{id}/role, 400 `own_role_change`;
* PATCH /auth/users/{id}/active, 400 `own_deactivation`;
* DELETE /auth/users/{id}, 400 `own_deletion` and 400 `last_active_admin`;
* each of the three, and GET /auth/users/{id}, 404 `user_not_found`.

    python -m pytest tests/unit/test_user_refusal_codes.py

Version: 0.4.0
"""

import pytest


def _make_user(db_session, username, role, is_active=True):
    from app.core.security import hash_password
    from app.models.user import User
    u = User(username=username, email=f"{username}@example.com",
             hashed_password=hash_password("fake-pw-1"), role=role, is_active=is_active)
    db_session.add(u)
    db_session.commit()
    db_session.refresh(u)
    return u


@pytest.fixture
def admin(client, db_session):
    from app.api.auth import get_current_user
    from app.main import app
    me = _make_user(db_session, "jefa", "admin")
    _make_user(db_session, "otra_jefa", "admin")
    app.dependency_overrides[get_current_user] = lambda: me
    return me


def _refusal(resp, status, code, message):
    assert resp.status_code == status, resp.text
    assert resp.json()["detail"] == {"code": code, "message": message}


def _bearer(user):
    """POST /auth/register reads the caller's token itself, not through get_current_user."""
    from app.core.security import create_access_token
    return {"Authorization": f"Bearer {create_access_token(subject=str(user.id), version=0)}"}


def test_an_existing_username_is_refused_with_a_code(client, admin):
    resp = client.post("/auth/register", json={"username": "otra_jefa", "password": "fake-pw-12"},
                       headers=_bearer(admin))
    _refusal(resp, 409, "username_or_email_exists", "Username or email already exists")


def test_an_existing_email_is_refused_with_a_code(client, admin):
    resp = client.post("/auth/register",
                       json={"username": "nueva", "email": "otra_jefa@example.com", "password": "fake-pw-12"},
                       headers=_bearer(admin))
    _refusal(resp, 409, "username_or_email_exists", "Username or email already exists")


def test_ones_own_role_change_is_refused_with_a_code(client, admin):
    resp = client.patch(f"/auth/users/{admin.id}/role", json={"role": "operator"})
    _refusal(resp, 400, "own_role_change", "Admins cannot change their own role")


def test_ones_own_deactivation_is_refused_with_a_code(client, admin):
    resp = client.patch(f"/auth/users/{admin.id}/active?is_active=false")
    _refusal(resp, 400, "own_deactivation", "Admins cannot deactivate their own account")


def test_ones_own_deletion_is_refused_with_a_code(client, admin):
    resp = client.delete(f"/auth/users/{admin.id}")
    _refusal(resp, 400, "own_deletion", "Admins cannot delete their own account")


def test_the_last_active_admin_is_refused_with_a_code(client, db_session):
    from app.api.auth import get_current_user
    from app.main import app
    from app.models.user import User
    sole = _make_user(db_session, "sole_admin", "admin")
    ghost = User(id=99999, username="ghost_admin", hashed_password="x", role="admin", is_active=True)
    app.dependency_overrides[get_current_user] = lambda: ghost
    resp = client.delete(f"/auth/users/{sole.id}")
    _refusal(resp, 400, "last_active_admin", "Cannot delete the last active admin")


@pytest.mark.parametrize("method,path,kwargs", [
    ("get", "/auth/users/4242", {}),
    ("patch", "/auth/users/4242/role", {"json": {"role": "operator"}}),
    ("patch", "/auth/users/4242/active?is_active=false", {}),
    ("delete", "/auth/users/4242", {}),
])
def test_an_unknown_user_is_refused_with_a_code(client, admin, method, path, kwargs):
    resp = getattr(client, method)(path, **kwargs)
    _refusal(resp, 404, "user_not_found", "User not found")
