"""
Observe / Reason / Act / Adjust core loop for Climate Recovery Assistant.
"""

from __future__ import annotations

import json
import os
from typing import Any, Optional

from dotenv import load_dotenv

import db
import seed_scenario
from integrations import nexla, zero
from integrations.pomerium import log_action

load_dotenv()

SYSTEM_PROMPT = (
    "You are a disaster recovery case manager agent. Given this family's "
    "case JSON, identify the single most important next action: request a "
    "missing document, file a FEMA/insurance appeal, or match a new benefit "
    "program. Return strict JSON only with keys: "
    '{"action_type": "...", "title": "...", "task_id": "...", '
    '"requires_tool": "ocr"|"verify_contractor"|"weather_lookup"|'
    '"gov_program_search"|null}'
)


def run_step(case_id: str, event: Optional[str] = None) -> dict[str, Any]:
    """Advance ONE iteration of the Observe/Reason/Act/Adjust loop."""

    # 1. OBSERVE — merged record from Nexla (mocked → db)
    case = nexla.get_unified_case(case_id)

    next_index = db.get_next_beat_index(case_id)
    beat, beat_index = seed_scenario.resolve_beat(event, next_index)
    beat_action = seed_scenario.action_for_beat(beat)

    # 2. REASON — Anthropic (or offline fallback to seed beat action)
    action = _reason(case, fallback=beat_action)

    # Prefer the scripted beat's tool requirement so the live demo stays deterministic
    if beat_action.get("requires_tool") is not None:
        action["requires_tool"] = beat_action["requires_tool"]
    action["task_id"] = action.get("task_id") or beat_action["task_id"]
    action["action_type"] = action.get("action_type") or beat_action["action_type"]

    # 3. ACT — optional Zero tool call(s)
    tool = action.get("requires_tool")
    tool_result: Optional[dict[str, Any]] = None
    if tool:
        tool_result = zero.call_zero_tool(
            tool,
            {
                "case_id": case_id,
                "task_id": action.get("task_id"),
                "title": action.get("title"),
                "action_type": action.get("action_type"),
                "document_type": "denial_letter" if beat == "denial_letter" else "insurance_policy",
            },
        )
        # denial_letter beat: OCR then draft_appeal (scripted)
        if beat == "denial_letter":
            appeal = zero.call_zero_tool("draft_appeal", {"ocr": tool_result})
            tool_result = {**tool_result, **appeal}

        log_action("agent", f"called_tool_{tool}", f"case:{case_id}")
        nexla.write_case_update(
            case_id,
            "documents",
            nexla.get_unified_case(case_id).get("documents", [])
            + [
                {
                    "type": f"tool_result_{tool}",
                    "url": "",
                    "extracted": tool_result,
                }
            ],
        )

    # 4. ADJUST — apply seeded beat mutations, recompute progress, audit, persist
    case = nexla.get_unified_case(case_id)
    case = seed_scenario.apply_beat(case, beat, tool_result=tool_result)

    nexla.write_case_update(case_id, "documents", case["documents"])
    nexla.write_case_update(case_id, "roadmap", case["roadmap"])
    nexla.write_case_update(case_id, "funding_gap", case["funding_gap"])

    audit_action = {
        "insurance_missing": ("requested_document", "insurance_policy"),
        "insurance_uploaded": ("extracted_policy", "insurance_policy"),
        "denial_letter": ("filed_appeal", "insurance_claim_CLM-48291"),
        "fema_grant_match": ("matched_program", "CA Wildfire Relief Fund"),
        "payment_received": ("payment_received", "aid_approved_9000"),
    }.get(beat, (action.get("action_type", "step"), f"case:{case_id}"))

    log_action("agent", audit_action[0], audit_action[1])

    db.set_next_beat_index(case_id, beat_index + 1)
    return nexla.get_unified_case(case_id)


def _reason(case: dict[str, Any], fallback: dict[str, Any]) -> dict[str, Any]:
    offline = os.getenv("OFFLINE_MODE", "0") == "1"
    api_key = os.getenv("ANTHROPIC_API_KEY", "")

    if offline or not api_key or api_key.startswith("sk-ant-your"):
        return dict(fallback)

    try:
        import anthropic

        client = anthropic.Anthropic(api_key=api_key)
        message = client.messages.create(
            model="claude-sonnet-4-6",
            max_tokens=512,
            system=SYSTEM_PROMPT,
            messages=[
                {
                    "role": "user",
                    "content": (
                        "Case JSON:\n"
                        + json.dumps(case, default=str)
                        + "\n\nRespond with strict JSON only."
                    ),
                }
            ],
        )
        text = "".join(
            block.text for block in message.content if getattr(block, "type", None) == "text"
        ).strip()
        if text.startswith("```"):
            text = text.strip("`")
            if text.startswith("json"):
                text = text[4:].strip()
        parsed = json.loads(text)
        return {
            "action_type": parsed.get("action_type", fallback["action_type"]),
            "title": parsed.get("title", fallback["title"]),
            "task_id": parsed.get("task_id", fallback["task_id"]),
            "requires_tool": parsed.get("requires_tool", fallback.get("requires_tool")),
        }
    except Exception as exc:  # noqa: BLE001 — demo resilience
        log_action(
            "agent",
            "llm_fallback",
            f"reason_error:{type(exc).__name__}",
        )
        return dict(fallback)
