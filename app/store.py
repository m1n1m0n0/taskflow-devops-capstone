"""Where tasks are kept: in memory by default, or in PostgreSQL.

PostgreSQL is used when DATABASE_URL or PGHOST is set. The other standard
PG* variables (PGDATABASE, PGUSER, PGPASSWORD) are read by the driver itself.
"""
import os
import threading

import psycopg
from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool, PoolTimeout

SAMPLE_TASKS = (("Learn Docker", "Pending"), ("Learn GitHub Actions", "Completed"))
SCHEMA_LOCK = 72001  # any fixed number: stops two pods creating the table at once


class StoreUnavailable(Exception):
    """The database could not be reached."""


class MemoryStore:
    name = "memory"

    def __init__(self):
        self._lock = threading.Lock()
        self._tasks = {}
        self._next_id = 1
        for title, status in SAMPLE_TASKS:
            self.create(title, status)

    def ping(self):
        """Memory is always reachable."""

    def list(self):
        with self._lock:
            return [dict(t) for t in self._tasks.values()]

    def get(self, task_id):
        with self._lock:
            task = self._tasks.get(task_id)
            return dict(task) if task else None

    def create(self, title, status="Pending"):
        with self._lock:
            task = {"id": self._next_id, "title": title, "status": status}
            self._tasks[task["id"]] = task
            self._next_id += 1
            return dict(task)

    def update(self, task_id, title=None, status=None):
        with self._lock:
            task = self._tasks.get(task_id)
            if task is None:
                return None
            task["title"] = title or task["title"]
            task["status"] = status or task["status"]
            return dict(task)

    def delete(self, task_id):
        with self._lock:
            return self._tasks.pop(task_id, None) is not None


class PostgresStore:
    name = "postgresql"

    def __init__(self, conninfo="", timeout=3):
        self._ready = False
        # Opening the pool does not wait for the database, so the app still
        # starts, and reports 503, while the database is down.
        self._pool = ConnectionPool(
            conninfo, min_size=1, max_size=4, timeout=timeout, open=True,
            check=ConnectionPool.check_connection,
            kwargs={"row_factory": dict_row, "connect_timeout": timeout},
        )

    def close(self):
        self._pool.close()

    def _run(self, query, params=()):
        try:
            with self._pool.connection() as conn:
                if not self._ready:
                    self._create_schema(conn)
                    self._ready = True
                cursor = conn.execute(query, params)
                return cursor.fetchall() if cursor.description else []
        except (psycopg.OperationalError, PoolTimeout) as error:
            raise StoreUnavailable("Database is not available") from error

    @staticmethod
    def _create_schema(conn):
        with conn.transaction():
            conn.execute("SELECT pg_advisory_xact_lock(%s)", (SCHEMA_LOCK,))
            if conn.execute("SELECT to_regclass('tasks') AS t").fetchone()["t"]:
                return
            conn.execute(
                "CREATE TABLE tasks ("
                " id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,"
                " title text NOT NULL,"
                " status text NOT NULL)"
            )
            for row in SAMPLE_TASKS:
                conn.execute("INSERT INTO tasks (title, status) VALUES (%s, %s)", row)

    def ping(self):
        self._run("SELECT 1")

    def list(self):
        return self._run("SELECT id, title, status FROM tasks ORDER BY id")

    def get(self, task_id):
        return self._one("SELECT id, title, status FROM tasks WHERE id = %s", (task_id,))

    def create(self, title, status="Pending"):
        return self._one(
            "INSERT INTO tasks (title, status) VALUES (%s, %s)"
            " RETURNING id, title, status", (title, status))

    def update(self, task_id, title=None, status=None):
        return self._one(
            "UPDATE tasks SET title = COALESCE(%s, title), status = COALESCE(%s, status)"
            " WHERE id = %s RETURNING id, title, status", (title, status, task_id))

    def delete(self, task_id):
        return self._one("DELETE FROM tasks WHERE id = %s RETURNING id", (task_id,)) is not None

    def _one(self, query, params):
        rows = self._run(query, params)
        return rows[0] if rows else None


def create_store():
    if os.environ.get("DATABASE_URL") or os.environ.get("PGHOST"):
        return PostgresStore(os.environ.get("DATABASE_URL", ""))
    return MemoryStore()
