"""POST /auth/login for a deactivated account (NEH-450).

The right password for an account set to Inactive is answered 403 with
{code: `account_inactive`, message}, so the sign-in page can say that the
account is deactivated. The message keeps the English text the route sent
before, "User is inactive", which an older frontend shows as it is. The
refusal is recorded as a failed sign-in with the code as its detail, and no
session cookie is set. A wrong password for the same account is still a 401,
so the answer never says that an account is inactive to someone who does not
know its password.

    python -m pytest tests/unit/test_login_inactive.py

Version: 0.4.0
"""

PASSWORD = "fake-right-pw"


def _inactive_user(db, username="ines"):
    from app.core.security import hash_password
    from app.models.user import User
    db.add(User(username=username, hashed_password=hash_password(PASSWORD), role="operator", is_active=False))
    db.commit()


def test_the_right_password_of_an_inactive_account_is_a_403_with_a_code(client, db_session):
    _inactive_user(db_session)
    resp = client.post("/auth/login", json={"username": "ines", "password": PASSWORD})
    assert resp.status_code == 403, resp.text
    assert resp.json()["detail"] == {"code": "account_inactive", "message": "User is inactive"}
    assert "captua_session" not in resp.cookies


def test_a_wrong_password_of_an_inactive_account_is_still_a_401(client, db_session):
    _inactive_user(db_session)
    resp = client.post("/auth/login", json={"username": "ines", "password": "fake-wrong-pw"})
    assert resp.status_code == 401, resp.text
    assert resp.json()["detail"] == "Invalid credentials"


def test_the_refusal_is_recorded_as_a_failed_sign_in_with_the_code(client, db_session):
    from app.models.system_log import SystemLog
    _inactive_user(db_session)
    client.post("/auth/login", json={"username": "ines", "password": PASSWORD})
    row = db_session.query(SystemLog).filter(SystemLog.action == "login_failed").one()
    assert (row.actor, row.detail) == ("ines", "account_inactive")
