"""Employee Directory API.

Storage: MySQL (source of truth) + Redis (read-through cache for the list endpoint).
All connection settings come from environment variables, which Kubernetes
injects from a ConfigMap (non-secret settings) and a Secret (passwords).
"""

import json
import os
import socket
from contextlib import contextmanager

import pymysql
import pymysql.cursors
import redis
from fastapi import FastAPI, HTTPException, Response
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel

# ---------------------------------------------------------------- config
DB_HOST = os.getenv("DB_HOST", "127.0.0.1")
DB_PORT = int(os.getenv("DB_PORT", "3306"))
DB_NAME = os.getenv("DB_NAME", "employees")
DB_USER = os.getenv("DB_USER", "emp_app")
DB_PASSWORD = os.getenv("DB_PASSWORD", "")

REDIS_HOST = os.getenv("REDIS_HOST", "127.0.0.1")
REDIS_PORT = int(os.getenv("REDIS_PORT", "6379"))
REDIS_PASSWORD = os.getenv("REDIS_PASSWORD") or None
CACHE_TTL = int(os.getenv("CACHE_TTL_SECONDS", "30"))
CACHE_KEY = "employees:all"

APP_VERSION = os.getenv("APP_VERSION", "dev")
CORS_ORIGINS = [o.strip() for o in os.getenv("CORS_ORIGINS", "http://localhost:5173").split(",") if o.strip()]

app = FastAPI(title="Employee Directory API", version=APP_VERSION)

app.add_middleware(
    CORSMiddleware,
    allow_origins=CORS_ORIGINS,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

cache = redis.Redis(
    host=REDIS_HOST,
    port=REDIS_PORT,
    password=REDIS_PASSWORD,
    socket_connect_timeout=2,
    socket_timeout=2,
    decode_responses=True,
)


@contextmanager
def db():
    conn = pymysql.connect(
        host=DB_HOST,
        port=DB_PORT,
        user=DB_USER,
        password=DB_PASSWORD,
        database=DB_NAME,
        connect_timeout=3,
        cursorclass=pymysql.cursors.DictCursor,
        autocommit=True,
    )
    try:
        yield conn
    finally:
        conn.close()


# ---------------------------------------------------------------- models
class EmployeeBase(BaseModel):
    full_name: str
    email: str
    role: str
    department: str
    status: str = "Active"
    location: str = "Remote"
    joined_date: str = "2026-01-15"


class EmployeeCreate(EmployeeBase):
    pass


class Employee(EmployeeBase):
    id: int


COLUMNS = "id, full_name, email, role, department, status, location, DATE_FORMAT(joined_date, '%%Y-%%m-%%d') AS joined_date"


def _invalidate_cache() -> None:
    try:
        cache.delete(CACHE_KEY)
    except redis.RedisError:
        pass  # cache is best-effort; MySQL stays the source of truth


def _all_employees(response: Response) -> list[dict]:
    try:
        cached = cache.get(CACHE_KEY)
        if cached is not None:
            response.headers["X-Cache"] = "HIT"
            return json.loads(cached)
    except redis.RedisError:
        pass
    with db() as conn, conn.cursor() as cur:
        cur.execute(f"SELECT {COLUMNS} FROM employees ORDER BY id DESC", ())
        rows = cur.fetchall()
    try:
        cache.setex(CACHE_KEY, CACHE_TTL, json.dumps(rows))
    except redis.RedisError:
        pass
    response.headers["X-Cache"] = "MISS"
    return rows


def _get(conn, employee_id: int) -> dict | None:
    with conn.cursor() as cur:
        cur.execute(f"SELECT {COLUMNS} FROM employees WHERE id = %s", (employee_id,))
        return cur.fetchone()


# ---------------------------------------------------------------- routes
@app.get("/api/employees", response_model=list[Employee])
def list_employees(response: Response, search: str | None = None, department: str | None = None):
    results = _all_employees(response)
    if department and department != "All":
        results = [e for e in results if e["department"].lower() == department.lower()]
    if search:
        q = search.lower().strip()
        results = [
            e
            for e in results
            if q in e["full_name"].lower() or q in e["email"].lower() or q in e["role"].lower()
        ]
    response.headers["X-Served-By"] = socket.gethostname()
    return results


@app.post("/api/employees", response_model=Employee, status_code=201)
def create_employee(payload: EmployeeCreate):
    with db() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "INSERT INTO employees (full_name, email, role, department, status, location, joined_date) "
                "VALUES (%s, %s, %s, %s, %s, %s, %s)",
                (payload.full_name, payload.email, payload.role, payload.department,
                 payload.status, payload.location, payload.joined_date),
            )
            new_id = cur.lastrowid
        row = _get(conn, new_id)
    _invalidate_cache()
    return row


@app.put("/api/employees/{employee_id}", response_model=Employee)
def update_employee(employee_id: int, payload: EmployeeCreate):
    with db() as conn:
        if _get(conn, employee_id) is None:
            raise HTTPException(status_code=404, detail="Employee not found")
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE employees SET full_name=%s, email=%s, role=%s, department=%s, status=%s, "
                "location=%s, joined_date=%s WHERE id=%s",
                (payload.full_name, payload.email, payload.role, payload.department,
                 payload.status, payload.location, payload.joined_date, employee_id),
            )
        row = _get(conn, employee_id)
    _invalidate_cache()
    return row


@app.delete("/api/employees/{employee_id}", status_code=204)
def delete_employee(employee_id: int):
    with db() as conn, conn.cursor() as cur:
        affected = cur.execute("DELETE FROM employees WHERE id = %s", (employee_id,))
    if not affected:
        raise HTTPException(status_code=404, detail="Employee not found")
    _invalidate_cache()


@app.get("/api/version")
def version():
    # version = git commit SHA the image was built from (CI passes it as APP_VERSION)
    return {"service": "employee-directory-api", "version": APP_VERSION, "pod": socket.gethostname()}


@app.get("/health")
def health_check():
    """Liveness: the process is up and serving HTTP. No dependency checks here,
    otherwise a DB outage would make Kubernetes restart every API pod."""
    return {"status": "ok"}


@app.get("/ready")
def readiness_check(response: Response):
    """Readiness: only receive traffic when MySQL and Redis are reachable."""
    checks = {}
    try:
        with db() as conn, conn.cursor() as cur:
            cur.execute("SELECT 1")
        checks["mysql"] = "ok"
    except Exception as exc:  # noqa: BLE001
        checks["mysql"] = f"fail: {exc.__class__.__name__}"
    try:
        cache.ping()
        checks["redis"] = "ok"
    except Exception as exc:  # noqa: BLE001
        checks["redis"] = f"fail: {exc.__class__.__name__}"
    ok = all(v == "ok" for v in checks.values())
    response.status_code = 200 if ok else 503
    return {"status": "ready" if ok else "not-ready", "checks": checks}
