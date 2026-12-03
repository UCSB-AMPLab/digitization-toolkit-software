"""The client address the sign-in lockout counts under (NEH-430).

A device is locked after 20 failed sign-ins by its address. nginx, the
unit's proxy, reaches the backend from the appliance's Docker network
(172.30.0.0/24, docker-compose.pi.yml) and names the browser's address in
X-Real-IP, which it sets from the connection, and as the last entry of
X-Forwarded-For. The backend listens on port 8000 of every interface, so a
client can also reach it directly and send those headers with any value.

The forwarded address is therefore used only when the socket peer is one of
the trusted proxies (TRUSTED_PROXIES, by default 172.30.0.0/24); for any
other peer, loopback included, the peer's own address is the client address
and the headers are ignored. Through the proxy, X-Real-IP is read first,
then the last entry of X-Forwarded-For, never an entry the browser sent.
`pixi run start` and `pixi run dev` start uvicorn with --no-proxy-headers,
so the peer the backend sees is the socket's and not one uvicorn took from
X-Forwarded-For.

    python -m pytest tests/unit/test_client_address.py

Version: 0.4.0
"""

import tomllib
from pathlib import Path

import pytest

PASSWORD = "fake-right-pw"


@pytest.fixture
def throttle(monkeypatch):
    from app.api import auth as auth_mod
    from app.core.login_throttle import LoginThrottle
    th = LoginThrottle()
    monkeypatch.setattr(auth_mod, "login_throttle", th)
    return th


def _client_from(peer):
    """A test client whose requests reach the backend from the socket address `peer`."""
    from fastapi.testclient import TestClient
    from app.main import app
    return TestClient(app, client=(peer, 50000))


def _fail_once(client, username="ana", headers=None):
    resp = client.post("/auth/login", json={"username": username, "password": "fake-wrong-pw"},
                       headers=headers or {})
    assert resp.status_code == 401, resp.text


def _counted(throttle):
    """The machine keys the throttle has counted failures under."""
    return sorted(k for k in throttle._state if k.startswith("ip:"))


def test_a_direct_request_with_a_forged_header_is_counted_under_its_socket_address(client, throttle):
    direct = _client_from("192.168.1.77")
    _fail_once(direct, headers={"X-Real-IP": "10.9.9.9", "X-Forwarded-For": "10.8.8.8"})
    assert _counted(throttle) == ["ip:192.168.1.77"]


def test_a_loopback_request_with_a_forged_header_is_counted_under_loopback(client, throttle):
    _fail_once(_client_from("127.0.0.1"), headers={"X-Real-IP": "10.9.9.9"})
    assert _counted(throttle) == ["ip:127.0.0.1"]


def test_a_request_from_the_proxy_is_counted_under_the_forwarded_address(client, throttle):
    proxy = _client_from("172.30.0.3")
    _fail_once(proxy, headers={"X-Real-IP": "192.168.1.50", "X-Forwarded-For": "192.168.1.50"})
    assert _counted(throttle) == ["ip:192.168.1.50"]


def test_through_the_proxy_the_entry_nginx_appended_is_read_not_the_browsers(client, throttle):
    proxy = _client_from("172.30.0.3")
    _fail_once(proxy, headers={"X-Forwarded-For": "10.9.9.9, 192.168.1.50"})
    assert _counted(throttle) == ["ip:192.168.1.50"]


def test_a_request_from_the_proxy_without_a_header_is_counted_under_the_proxy(client, throttle):
    _fail_once(_client_from("172.30.0.3"))
    assert _counted(throttle) == ["ip:172.30.0.3"]


def test_forged_headers_from_one_machine_do_not_spread_its_failures(client, db_session, throttle):
    """Twenty failures from one direct client lock that client, whatever addresses it names."""
    direct = _client_from("192.168.1.77")
    for n in range(20):
        _fail_once(direct, username=f"user{n}", headers={"X-Real-IP": f"10.0.0.{n}"})
    resp = direct.post("/auth/login", json={"username": "ana", "password": PASSWORD},
                       headers={"X-Real-IP": "10.0.0.99"})
    assert resp.status_code == 429, resp.text
    assert resp.json()["detail"]["code"] == "machine_locked"


def test_the_trusted_proxies_are_one_setting(client, throttle, monkeypatch):
    from app.api import auth as auth_mod
    monkeypatch.setattr(auth_mod.settings, "TRUSTED_PROXIES", "10.20.0.0/16, 192.168.5.5")
    _fail_once(_client_from("172.30.0.3"), headers={"X-Real-IP": "192.168.1.50"})
    _fail_once(_client_from("10.20.3.4"), headers={"X-Real-IP": "192.168.1.51"})
    _fail_once(_client_from("192.168.5.5"), headers={"X-Real-IP": "192.168.1.52"})
    assert _counted(throttle) == ["ip:172.30.0.3", "ip:192.168.1.51", "ip:192.168.1.52"]


def test_the_default_trusts_the_appliance_network_only():
    from app.core.config import Settings
    assert Settings.model_fields["TRUSTED_PROXIES"].default == "172.30.0.0/24"


def test_uvicorn_is_started_without_its_own_proxy_headers():
    tasks = tomllib.loads((Path(__file__).resolve().parents[2] / "pixi.toml").read_text())["tasks"]
    for name in ("start", "dev"):
        assert "--no-proxy-headers" in tasks[name], name
