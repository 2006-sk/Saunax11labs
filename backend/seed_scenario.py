"""
Scripted Day 1/2/3/5/10 case timeline for the hackathon live demo.

On case creation, seed_case() installs the initial roadmap. Each /step call
consumes one beat (unless an explicit event jumps to that beat).
"""

from __future__ import annotations

from copy import deepcopy
from datetime import date, timedelta
from typing import Any, Optional

# Beat keys in demo order. Presenter can jump via POST /step event=.
BEAT_ORDER = [
    "insurance_missing",
    "insurance_uploaded",
    "denial_letter",
    "fema_grant_match",
    "payment_received",
]

# Map presenter-friendly aliases from the API contract onto beat keys.
EVENT_ALIASES = {
    "inspector_call": "insurance_uploaded",  # live demo alias for beat 2
    "denial_letter": "denial_letter",
    "fema_grant_match": "fema_grant_match",
    "insurance_missing": "insurance_missing",
    "insurance_uploaded": "insurance_uploaded",
    "payment_received": "payment_received",
}


def _deadline(days: int) -> str:
    return (date.today() + timedelta(days=days)).isoformat()


def seed_case(case_id: str, family_name: str, disaster_type: str) -> dict[str, Any]:
    """Create the initial Day-1 case shell with beat-1 task already blocked."""
    return {
        "case_id": case_id,
        "family_name": family_name,
        "disaster_type": disaster_type,
        "documents": [],
        "roadmap": {
            "progress_pct": 0,
            "tasks": [
                {
                    "id": "t1",
                    "title": "Upload insurance policy",
                    "status": "blocked",
                    "deadline": _deadline(3),
                },
                {
                    "id": "t2",
                    "title": "Apply for FEMA",
                    "status": "todo",
                    "deadline": _deadline(7),
                },
            ],
        },
        "funding_gap": 14000,
        "audit_log": [],
    }


def resolve_beat(event: Optional[str], next_index: int) -> tuple[str, int]:
    """Return (beat_key, index_of_beat) for this step."""
    if event:
        beat = EVENT_ALIASES.get(event, event)
        if beat not in BEAT_ORDER:
            raise ValueError(f"Unknown event/beat: {event}")
        return beat, BEAT_ORDER.index(beat)

    if next_index >= len(BEAT_ORDER):
        raise ValueError("All scenario beats already consumed")
    return BEAT_ORDER[next_index], next_index


def action_for_beat(beat: str) -> dict[str, Any]:
    """AgentAction-shaped hint used as LLM fallback / offline mode."""
    mapping = {
        "insurance_missing": {
            "action_type": "request_document",
            "title": "Request missing insurance policy",
            "task_id": "t1",
            "requires_tool": None,
        },
        "insurance_uploaded": {
            "action_type": "extract_document",
            "title": "Extract insurance policy details",
            "task_id": "t1",
            "requires_tool": "ocr",
        },
        "denial_letter": {
            "action_type": "file_appeal",
            "title": "Draft insurance denial appeal",
            "task_id": "t3",
            "requires_tool": "ocr",
        },
        "fema_grant_match": {
            "action_type": "match_benefit",
            "title": "Match CA Wildfire Relief Fund",
            "task_id": "t4",
            "requires_tool": "gov_program_search",
        },
        "payment_received": {
            "action_type": "recalculate_funding",
            "title": "Recalculate funding gap after aid",
            "task_id": "t5",
            "requires_tool": None,
        },
    }
    if beat not in mapping:
        raise ValueError(f"Unhandled beat: {beat}")
    return mapping[beat]


def apply_beat(
    case: dict[str, Any],
    beat: str,
    tool_result: Optional[dict[str, Any]] = None,
) -> dict[str, Any]:
    """
    Mutate case for the given beat (ADJUST phase).

    tool_result is the Zero tool output from ACT when the beat requires one.
    For denial_letter, also expects a follow-up draft_appeal result optionally
    nested or passed as tool_result["draft_appeal"] after a second call.
    """
    case = deepcopy(case)
    case_id = case["case_id"]
    tasks = case["roadmap"]["tasks"]

    if beat == "insurance_missing":
        _upsert_task(tasks, "t1", "Upload insurance policy", "blocked", _deadline(3))

    elif beat == "insurance_uploaded":
        extracted = {
            "policy_number": "HO-77821-CA",
            "coverage_amount": 250000,
            "deductible": 2500,
        }
        if tool_result and tool_result.get("extracted_text"):
            extracted["ocr_snippet"] = tool_result["extracted_text"][:200]

        docs = case["documents"]
        policy_doc = next((d for d in docs if d.get("type") == "insurance_policy"), None)
        if policy_doc is None:
            docs.append(
                {
                    "type": "insurance_policy",
                    "url": f"/uploads/{case_id}/insurance_policy.pdf",
                    "extracted": extracted,
                }
            )
        else:
            policy_doc["extracted"] = {**policy_doc.get("extracted", {}), **extracted}

        _upsert_task(tasks, "t1", "Upload insurance policy", "done", _deadline(3))

    elif beat == "denial_letter":
        ocr_text = (tool_result or {}).get("extracted_text", "")
        draft = (tool_result or {}).get("draft_appeal", "")
        case["documents"].append(
            {
                "type": "denial_letter",
                "url": f"/uploads/{case_id}/denial_letter.pdf",
                "extracted": {
                    "ocr_text": ocr_text,
                    "draft_appeal": draft,
                    "claim_number": "CLM-48291",
                    "outcome": "denied",
                },
            }
        )
        _upsert_task(
            tasks,
            "t3",
            "Appeal insurance denial",
            "in_progress",
            _deadline(4),
        )

    elif beat == "fema_grant_match":
        programs = (tool_result or {}).get("programs") or [
            {"name": "CA Wildfire Relief Fund", "max_award": 5000}
        ]
        primary = programs[0]
        _upsert_task(
            tasks,
            "t4",
            f"Apply for {primary.get('name', 'CA Wildfire Relief Fund')}",
            "todo",
            _deadline(8),
        )
        case["documents"].append(
            {
                "type": "program_match",
                "url": "",
                "extracted": {"programs": programs},
            }
        )

    elif beat == "payment_received":
        contractor_quote = 14000
        aid_approved = 9000
        case["funding_gap"] = contractor_quote - aid_approved  # 5000
        _upsert_task(tasks, "t5", "Find remaining funding", "todo", _deadline(10))
        _upsert_task(tasks, "t2", "Apply for FEMA", "done", _deadline(7))
        _upsert_task(tasks, "t4", None, "done", None)

    else:
        raise ValueError(f"Unhandled beat: {beat}")

    case["roadmap"]["progress_pct"] = _progress_pct(tasks)
    return case


def _upsert_task(
    tasks: list[dict[str, Any]],
    task_id: str,
    title: Optional[str],
    status: str,
    deadline: Optional[str],
) -> None:
    existing = next((t for t in tasks if t.get("id") == task_id), None)
    if existing is None:
        tasks.append(
            {
                "id": task_id,
                "title": title or task_id,
                "status": status,
                "deadline": deadline,
            }
        )
        return
    if title is not None:
        existing["title"] = title
    existing["status"] = status
    if deadline is not None:
        existing["deadline"] = deadline


def _progress_pct(tasks: list[dict[str, Any]]) -> int:
    if not tasks:
        return 0
    done = sum(1 for t in tasks if t.get("status") == "done")
    return int(round(100 * done / len(tasks)))
