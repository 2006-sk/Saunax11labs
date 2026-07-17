"""SQLite persistence for Climate Recovery Assistant cases."""

from __future__ import annotations

import json
import os
import sqlite3
from contextlib import contextmanager
from pathlib import Path
from typing import Any, Optional

DB_PATH = Path(os.getenv("DB_PATH", Path(__file__).parent / "cases.db"))


_initialized = False


def _connect() -> sqlite3.Connection:
    conn = sqlite3.connect(str(DB_PATH), check_same_thread=False)
    conn.row_factory = sqlite3.Row
    return conn


def init_db() -> None:
    global _initialized
    conn = _connect()
    try:
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS cases (
                case_id TEXT PRIMARY KEY,
                data TEXT NOT NULL
            )
            """
        )
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS case_meta (
                case_id TEXT PRIMARY KEY,
                next_beat_index INTEGER NOT NULL DEFAULT 0
            )
            """
        )
        conn.commit()
        _initialized = True
    finally:
        conn.close()


@contextmanager
def get_connection():
    global _initialized
    if not _initialized:
        init_db()
    conn = _connect()
    try:
        yield conn
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def save_case(case: dict[str, Any]) -> None:
    case_id = case["case_id"]
    payload = json.dumps(case)
    with get_connection() as conn:
        conn.execute(
            """
            INSERT INTO cases (case_id, data) VALUES (?, ?)
            ON CONFLICT(case_id) DO UPDATE SET data = excluded.data
            """,
            (case_id, payload),
        )
        conn.execute(
            """
            INSERT OR IGNORE INTO case_meta (case_id, next_beat_index)
            VALUES (?, 0)
            """,
            (case_id,),
        )


def get_case(case_id: str) -> Optional[dict[str, Any]]:
    with get_connection() as conn:
        row = conn.execute(
            "SELECT data FROM cases WHERE case_id = ?", (case_id,)
        ).fetchone()
    if row is None:
        return None
    return json.loads(row["data"])


def update_case_field(case_id: str, field: str, value: Any) -> None:
    case = get_case(case_id)
    if case is None:
        raise KeyError(f"Case not found: {case_id}")
    case[field] = value
    save_case(case)


def get_next_beat_index(case_id: str) -> int:
    with get_connection() as conn:
        row = conn.execute(
            "SELECT next_beat_index FROM case_meta WHERE case_id = ?",
            (case_id,),
        ).fetchone()
    if row is None:
        return 0
    return int(row["next_beat_index"])


def set_next_beat_index(case_id: str, index: int) -> None:
    with get_connection() as conn:
        conn.execute(
            """
            INSERT INTO case_meta (case_id, next_beat_index) VALUES (?, ?)
            ON CONFLICT(case_id) DO UPDATE SET next_beat_index = excluded.next_beat_index
            """,
            (case_id, index),
        )


def append_audit_entry(case_id: str, entry: dict[str, Any]) -> None:
    case = get_case(case_id)
    if case is None:
        raise KeyError(f"Case not found: {case_id}")
    case.setdefault("audit_log", []).append(entry)
    save_case(case)


def get_audit_log(case_id: str) -> list[dict[str, Any]]:
    case = get_case(case_id)
    if case is None:
        raise KeyError(f"Case not found: {case_id}")
    return case.get("audit_log", [])
