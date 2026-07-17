"""
Nexla integration — MOCK for now.

TODO (before submission): replace get_unified_case() and write_case_update()
with Nagpal's real Nexla SDK / API calls. Keep these function signatures
identical so swapping is a one-line import change.
"""

from __future__ import annotations

from typing import Any

import db


def get_unified_case(case_id: str) -> dict[str, Any]:
    """Return the current merged case record.

    MOCK: reads from local SQLite via db.py.
    REAL: call Nexla unified case API / data product.
    """
    case = db.get_case(case_id)
    if case is None:
        raise KeyError(f"Case not found: {case_id}")
    return case


def write_case_update(case_id: str, field: str, value: Any) -> None:
    """Write a field update back to the unified case store.

    MOCK: updates local SQLite via db.py.
    REAL: push field delta through Nexla write connector.
    """
    db.update_case_field(case_id, field, value)
