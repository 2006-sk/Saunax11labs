"""Pydantic models matching the Climate Recovery Assistant data contract."""

from __future__ import annotations

from typing import Any, Literal, Optional

from pydantic import BaseModel, Field


class DocumentExtracted(BaseModel):
    policy_number: Optional[str] = None
    coverage_amount: Optional[float] = None
    deductible: Optional[float] = None

    class Config:
        extra = "allow"


class Document(BaseModel):
    type: str
    url: str
    extracted: dict[str, Any] = Field(default_factory=dict)


class RoadmapTask(BaseModel):
    id: str
    title: str
    status: Literal["todo", "in_progress", "done", "blocked"] = "todo"
    deadline: Optional[str] = None


class Roadmap(BaseModel):
    progress_pct: int = 0
    tasks: list[RoadmapTask] = Field(default_factory=list)


class AuditEntry(BaseModel):
    timestamp: str
    actor: str
    action: str
    resource: str


class Case(BaseModel):
    case_id: str
    family_name: str
    disaster_type: str
    documents: list[Document] = Field(default_factory=list)
    roadmap: Roadmap = Field(default_factory=Roadmap)
    funding_gap: float = 0
    audit_log: list[AuditEntry] = Field(default_factory=list)


class CaseCreateResponse(BaseModel):
    case_id: str


class StepRequest(BaseModel):
    event: Optional[
        Literal[
            "inspector_call",
            "denial_letter",
            "fema_grant_match",
            "insurance_missing",
            "insurance_uploaded",
            "payment_received",
        ]
    ] = None


class AgentAction(BaseModel):
    """Strict JSON shape returned by the LLM reason step."""

    action_type: str
    title: str
    task_id: str
    requires_tool: Optional[
        Literal["ocr", "verify_contractor", "weather_lookup", "gov_program_search"]
    ] = None
