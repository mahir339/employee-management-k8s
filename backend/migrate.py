"""Database migration, run by the Kubernetes Job `db-migrate` (K-6).

Idempotent: it records applied versions in `schema_migrations`, so the Job
can be re-run safely. Retries the connection while MySQL is still starting.
"""

import os
import sys
import time

import pymysql

MIGRATIONS = [
    (
        1,
        "create employees table",
        [
            """
            CREATE TABLE IF NOT EXISTS employees (
                id INT AUTO_INCREMENT PRIMARY KEY,
                full_name VARCHAR(120) NOT NULL,
                email VARCHAR(160) NOT NULL,
                role VARCHAR(120) NOT NULL,
                department VARCHAR(80) NOT NULL,
                status VARCHAR(40) NOT NULL DEFAULT 'Active',
                location VARCHAR(80) NOT NULL DEFAULT 'Remote',
                joined_date DATE NOT NULL,
                created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
            )
            """,
        ],
    ),
    (
        2,
        "seed initial employees",
        [
            """
            INSERT INTO employees (full_name, email, role, department, status, location, joined_date) VALUES
            ('Meera Krishnan', 'meera.k@company.io', 'People Operations Lead', 'Operations', 'Onboarding', 'Remote', '2026-11-18'),
            ('Kabir Malhotra', 'kabir.m@company.io', 'DevOps & Cloud Engineer', 'Engineering', 'Active', 'Chandigarh', '2025-04-03'),
            ('Ananya Verma', 'ananya.verma@company.io', 'Senior Product Manager', 'Product', 'On Leave', 'Delhi NCR', '2024-11-12'),
            ('Rohan Kulkarni', 'rohan.k@company.io', 'Frontend Architect', 'Engineering', 'Active', 'Remote', '2025-01-20'),
            ('Diya Nair', 'diya.nair@company.io', 'Lead Product Designer', 'Design', 'Active', 'Mumbai', '2024-09-01'),
            ('Aarav Mehta', 'aarav.mehta@company.io', 'Staff Backend Engineer', 'Engineering', 'Active', 'Bengaluru', '2024-06-10')
            """,
        ],
    ),
    (
        3,
        "index on department",
        ["CREATE INDEX idx_employees_department ON employees (department)"],
    ),
]


def connect(retries: int = 30, delay: float = 3.0):
    for attempt in range(1, retries + 1):
        try:
            return pymysql.connect(
                host=os.environ["DB_HOST"],
                port=int(os.getenv("DB_PORT", "3306")),
                user=os.environ["DB_USER"],
                password=os.environ["DB_PASSWORD"],
                database=os.environ["DB_NAME"],
                connect_timeout=5,
                autocommit=False,
            )
        except pymysql.MySQLError as exc:
            print(f"[migrate] attempt {attempt}/{retries}: MySQL not ready ({exc}); retrying in {delay}s", flush=True)
            time.sleep(delay)
    sys.exit("[migrate] giving up: MySQL never became reachable")


def main() -> None:
    conn = connect()
    with conn.cursor() as cur:
        cur.execute(
            "CREATE TABLE IF NOT EXISTS schema_migrations ("
            " version INT PRIMARY KEY, description VARCHAR(200),"
            " applied_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP)"
        )
        conn.commit()
        cur.execute("SELECT version FROM schema_migrations")
        applied = {row[0] for row in cur.fetchall()}

        for version, description, statements in MIGRATIONS:
            if version in applied:
                print(f"[migrate] v{version} already applied: {description}", flush=True)
                continue
            print(f"[migrate] applying v{version}: {description}", flush=True)
            for stmt in statements:
                cur.execute(stmt)
            cur.execute(
                "INSERT INTO schema_migrations (version, description) VALUES (%s, %s)",
                (version, description),
            )
            conn.commit()
    conn.close()
    print("[migrate] done", flush=True)


if __name__ == "__main__":
    main()
