"""Unit tests for the Employee Directory API (G-5 CI).

MySQL and Redis are replaced by small in-memory fakes, so these tests run anywhere
(GitHub Actions runner, laptop) without a database. They exercise the real routes,
the read-through cache, cache invalidation, filters, 404s and the readiness probe.
Run:  cd backend && pip install -r requirements.txt -r requirements-dev.txt && pytest -q
"""

import contextlib

import pymysql
import pytest
import redis
from fastapi.testclient import TestClient

import main

FIELDS = ["full_name", "email", "role", "department", "status", "location", "joined_date"]

SEED = [
    {"id": 1, "full_name": "Asha Rao", "email": "asha@example.com", "role": "Backend Engineer",
     "department": "Engineering", "status": "Active", "location": "Pune", "joined_date": "2026-01-15"},
    {"id": 2, "full_name": "Ben Ortiz", "email": "ben@example.com", "role": "Account Executive",
     "department": "Sales", "status": "On Leave", "location": "Remote", "joined_date": "2026-02-01"},
    {"id": 3, "full_name": "Chen Li", "email": "chen@example.com", "role": "SRE",
     "department": "Engineering", "status": "Onboarding", "location": "Delhi", "joined_date": "2026-03-10"},
]


# ------------------------------------------------------------------ fakes
class FakeCursor:
    """Understands exactly the SQL statements main.py sends."""

    def __init__(self, rows):
        self.rows = rows
        self.lastrowid = None
        self._one = None
        self._all = []

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False

    def execute(self, sql, params=()):
        s = " ".join(sql.split()).upper()
        if s == "SELECT 1":
            return 1
        if s.startswith("SELECT") and "WHERE ID" in s:
            self._one = next((dict(r) for r in self.rows if r["id"] == params[0]), None)
            return int(self._one is not None)
        if s.startswith("SELECT"):
            self._all = [dict(r) for r in sorted(self.rows, key=lambda r: r["id"], reverse=True)]
            return len(self._all)
        if s.startswith("INSERT"):
            self.lastrowid = max((r["id"] for r in self.rows), default=0) + 1
            self.rows.append({"id": self.lastrowid, **dict(zip(FIELDS, params))})
            return 1
        if s.startswith("UPDATE"):
            *values, employee_id = params
            for r in self.rows:
                if r["id"] == employee_id:
                    r.update(zip(FIELDS, values))
                    return 1
            return 0
        if s.startswith("DELETE"):
            before = len(self.rows)
            self.rows[:] = [r for r in self.rows if r["id"] != params[0]]
            return before - len(self.rows)
        raise AssertionError(f"unexpected SQL: {sql}")

    def fetchall(self):
        return self._all

    def fetchone(self):
        return self._one


class FakeConn:
    def __init__(self, rows):
        self.rows = rows

    def cursor(self):
        return FakeCursor(self.rows)

    def close(self):
        pass


class FakeRedis:
    def __init__(self, down=False):
        self.data = {}
        self.down = down

    def _check(self):
        if self.down:
            raise redis.ConnectionError("redis is down")

    def get(self, key):
        self._check()
        return self.data.get(key)

    def setex(self, key, ttl, value):
        self._check()
        self.data[key] = value

    def delete(self, key):
        self._check()
        self.data.pop(key, None)

    def ping(self):
        self._check()
        return True


# ------------------------------------------------------------------ fixtures
@pytest.fixture
def rows(monkeypatch):
    data = [dict(r) for r in SEED]

    @contextlib.contextmanager
    def fake_db():
        yield FakeConn(data)

    monkeypatch.setattr(main, "db", fake_db)
    monkeypatch.setattr(main, "cache", FakeRedis())
    return data


@pytest.fixture
def client(rows):
    return TestClient(main.app)


NEW = {"full_name": "Dana Kim", "email": "dana@example.com", "role": "Designer",
       "department": "Design", "status": "Active", "location": "Remote", "joined_date": "2026-04-01"}


# ------------------------------------------------------------------ tests
def test_health_is_ok_without_dependencies(client):
    r = client.get("/health")
    assert r.status_code == 200
    assert r.json() == {"status": "ok"}


def test_version_reports_the_build_version(client, monkeypatch):
    monkeypatch.setattr(main, "APP_VERSION", "abc1234")
    body = client.get("/api/version").json()
    assert body["service"] == "employee-directory-api"
    assert body["version"] == "abc1234"
    assert body["pod"]


def test_list_is_newest_first_and_cached(client):
    first = client.get("/api/employees")
    assert first.status_code == 200
    assert first.headers["X-Cache"] == "MISS"
    assert first.headers["X-Served-By"]
    assert [e["id"] for e in first.json()] == [3, 2, 1]

    second = client.get("/api/employees")
    assert second.headers["X-Cache"] == "HIT"
    assert second.json() == first.json()


@pytest.mark.parametrize(
    "params, expected_ids",
    [
        ({"department": "engineering"}, [3, 1]),   # case-insensitive
        ({"department": "All"}, [3, 2, 1]),        # "All" means no filter
        ({"search": "ASHA"}, [1]),                 # name
        ({"search": "sre"}, [3]),                  # role
        ({"search": "ben@"}, [2]),                 # email
        ({"department": "Sales", "search": "chen"}, []),
    ],
)
def test_list_filters(client, params, expected_ids):
    r = client.get("/api/employees", params=params)
    assert [e["id"] for e in r.json()] == expected_ids


def test_create_returns_201_and_invalidates_cache(client):
    assert client.get("/api/employees").headers["X-Cache"] == "MISS"
    r = client.post("/api/employees", json=NEW)
    assert r.status_code == 201
    assert r.json() == {"id": 4, **NEW}

    after = client.get("/api/employees")
    assert after.headers["X-Cache"] == "MISS"          # cache was dropped by the write
    assert after.json()[0]["full_name"] == "Dana Kim"


def test_create_rejects_missing_fields(client):
    r = client.post("/api/employees", json={"full_name": "No Email"})
    assert r.status_code == 422


def test_update_changes_row_and_404_for_unknown_id(client):
    r = client.put("/api/employees/2", json={**NEW, "full_name": "Ben Ortiz", "role": "Sales Lead"})
    assert r.status_code == 200
    assert r.json()["role"] == "Sales Lead"
    assert client.put("/api/employees/999", json=NEW).status_code == 404


def test_delete_then_404(client, rows):
    assert client.delete("/api/employees/1").status_code == 204
    assert [r["id"] for r in rows] == [2, 3]
    assert client.delete("/api/employees/1").status_code == 404


def test_list_still_works_when_redis_is_down(client, monkeypatch):
    monkeypatch.setattr(main, "cache", FakeRedis(down=True))
    r = client.get("/api/employees")
    assert r.status_code == 200
    assert r.headers["X-Cache"] == "MISS"
    assert len(r.json()) == 3


def test_ready_is_200_when_mysql_and_redis_answer(client):
    r = client.get("/ready")
    assert r.status_code == 200
    assert r.json() == {"status": "ready", "checks": {"mysql": "ok", "redis": "ok"}}


def test_ready_is_503_when_dependencies_are_down(client, monkeypatch):
    @contextlib.contextmanager
    def broken_db():
        raise pymysql.err.OperationalError(2003, "can't connect")
        yield  # pragma: no cover

    monkeypatch.setattr(main, "db", broken_db)
    monkeypatch.setattr(main, "cache", FakeRedis(down=True))
    r = client.get("/ready")
    assert r.status_code == 503
    body = r.json()
    assert body["status"] == "not-ready"
    assert body["checks"]["mysql"].startswith("fail")
    assert body["checks"]["redis"].startswith("fail")
