"""
Zero tool-calling integration — MOCK for now.

TODO (before submission): replace call_zero_tool() with Nagpal's real Zero
tool-router implementation. Keep the (intent, payload) signature identical.
"""

from __future__ import annotations

from datetime import date
from typing import Any


def call_zero_tool(intent: str, payload: dict[str, Any]) -> dict[str, Any]:
    """Dispatch a tool intent and return a realistic fake result.

    MOCK: returns canned responses per intent.
    REAL: route through Zero tool-calling layer.
    """
    if intent == "verify_contractor":
        return {
            "verified": False,
            "reason": "no active license found",
            "license_lookup": payload.get("contractor_name", "unknown"),
        }

    if intent == "ocr":
        return {
            "extracted_text": (
                "INSURANCE DENIAL NOTICE\n"
                "Claim #CLM-48291 denied: roof damage attributed to "
                "pre-existing wear, not wildfire. Appeal window: 30 days."
            ),
            "document_type": payload.get("document_type", "denial_letter"),
            "confidence": 0.94,
        }

    if intent == "weather_lookup":
        return {
            "disaster_confirmed": True,
            "date": payload.get("date", str(date.today())),
            "event": "wildfire",
            "source": "NOAA / NIFC mock",
        }

    if intent == "gov_program_search":
        return {
            "programs": [
                {
                    "name": "CA Wildfire Relief Fund",
                    "max_award": 5000,
                    "eligibility": "displaced_homeowners",
                },
                {
                    "name": "FEMA IA Housing Assistance",
                    "max_award": 42500,
                    "eligibility": "presidential_disaster_declared",
                },
            ]
        }

    if intent == "draft_appeal":
        return {
            "draft_appeal": (
                "We respectfully appeal the denial of Claim #CLM-48291. "
                "Independent inspection and weather records confirm wildfire "
                "ember intrusion caused roof damage on the date of loss. "
                "Attached: photos, contractor estimate, and NOAA event confirmation."
            )
        }

    return {"status": "unknown_intent", "intent": intent, "echo": payload}
