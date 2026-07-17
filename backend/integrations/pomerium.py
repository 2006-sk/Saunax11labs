"""
Pomerium audit-log helper.

Appends one JSON line per action to backend/audit.log. Real access control
lives in /pomerium/pomerium.yaml; this module only records the audit trail
that Pomerium-proxied traffic populates from minute one.
"""

from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

AUDIT_LOG_PATH = Path(__file__).resolve().parent.parent / "audit.log"


def log_action(actor: str, action: str, resource: str) -> None:
    """Append {"timestamp", "actor", "action", "resource"} as one JSON line."""
    entry = {
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "actor": actor,
        "action": action,
        "resource": resource,
    }
    AUDIT_LOG_PATH.parent.mkdir(parents=True, exist_ok=True)
    with AUDIT_LOG_PATH.open("a", encoding="utf-8") as fh:
        fh.write(json.dumps(entry) + "\n")


def read_audit_log() -> list[dict]:
    """Return all audit.log entries as a list (newest last). Empty if missing."""
    if not AUDIT_LOG_PATH.exists():
        return []
    entries: list[dict] = []
    with AUDIT_LOG_PATH.open("r", encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                entries.append(json.loads(line))
            except json.JSONDecodeError:
                continue
    return entries
