"""
Climate Recovery Assistant — FastAPI entrypoint.

Minimal sponsor-integration stub (Pomerium audit + Akash health) plus the
case-management routes a teammate owns. Real /case reasoning slots into this
same file; pomerium.yaml and deploy.yaml do not need to change.
"""

from __future__ import annotations

import base64
import json
import os
import re
import shutil
import uuid
from pathlib import Path
from typing import Optional

from dotenv import load_dotenv
from fastapi import FastAPI, File, Form, HTTPException, Request, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

import db
import seed_scenario
from integrations.pomerium import log_action, read_audit_log
from loop import run_step
from models import CaseCreateResponse, StepRequest

load_dotenv()

UPLOAD_DIR = Path(os.getenv("UPLOAD_DIR", Path(__file__).parent / "uploads"))
UPLOAD_DIR.mkdir(parents=True, exist_ok=True)

# Paths that skip role checks (Akash / load-balancer probes).
PUBLIC_PATHS = {"/health", "/docs", "/openapi.json", "/redoc"}

CASE_PATH_RE = re.compile(r"^/case/(?P<case_id>[^/]+)(/.*)?$")
AUDIT_PATH_RE = re.compile(r"^(/audit|/case/[^/]+/audit)$")
STEP_PATH_RE = re.compile(r"^/case/[^/]+/step/?$")

CASEWORKER_EMAILS = {
    e.strip().lower()
    for e in os.getenv("POMERIUM_CASEWORKER_EMAILS", "").split(",")
    if e.strip()
}

app = FastAPI(
    title="Climate Recovery Assistant",
    description="Disaster-recovery case management agent (hackathon demo)",
    version="0.1.0",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.on_event("startup")
def on_startup() -> None:
    db.init_db()
    UPLOAD_DIR.mkdir(parents=True, exist_ok=True)


@app.middleware("http")
async def pomerium_audit_and_role_gate(request: Request, call_next):
    """Log every request; enforce roles using Pomerium identity when present.

    Prefer verified email from Pomerium (`X-Pomerium-Claim-Email` or email
    claim inside `X-Pomerium-Jwt-Assertion`) matched against
    POMERIUM_CASEWORKER_EMAILS. Fall back to X-User-Role for local curl
    that bypasses the proxy.
    """
    path = request.url.path
    method = request.method.upper()

    email, verified = _extract_pomerium_email(request)
    role, user_id, identity_source = _resolve_role(request, email, verified)

    actor = email or role or user_id or "anonymous"
    if verified and email:
        log_action(f"verified:{email}", method, path)
    else:
        log_action(actor, method, path)

    if (
        method == "OPTIONS"
        or path in PUBLIC_PATHS
        or path.startswith("/uploads")
    ):
        return await call_next(request)

    denied = _check_role_access(
        method, path, role, user_id, verified=verified, email=email
    )
    if denied is not None:
        return denied

    request.state.pomerium_email = email
    request.state.pomerium_role = role
    request.state.identity_source = identity_source
    return await call_next(request)


def _extract_pomerium_email(request: Request) -> tuple[Optional[str], bool]:
    """Return (email, verified) from Pomerium pass_identity_headers.

    Primary: X-Pomerium-Claim-Email (set when JWT claim headers map `email`).
    Fallback: decode payload of X-Pomerium-Jwt-Assertion for an `email` claim
    (signature verification via JWKS is a follow-up; edge already authed).
    """
    claim = (
        request.headers.get("X-Pomerium-Claim-Email")
        or request.headers.get("X-Pomerium-Claim-email")
        or ""
    ).strip()
    if claim:
        return claim.lower(), True

    assertion = (request.headers.get("X-Pomerium-Jwt-Assertion") or "").strip()
    if not assertion:
        return None, False
    try:
        parts = assertion.split(".")
        if len(parts) < 2:
            return None, False
        padded = parts[1] + "=" * (-len(parts[1]) % 4)
        payload = json.loads(base64.urlsafe_b64decode(padded.encode("ascii")))
        email = (payload.get("email") or "").strip().lower()
        if email:
            return email, True
    except (ValueError, json.JSONDecodeError, UnicodeDecodeError):
        return None, False
    return None, False


def _resolve_role(
    request: Request, email: Optional[str], verified: bool
) -> tuple[str, str, str]:
    """Map identity → (role, user_id, source)."""
    user_id = (request.headers.get("X-User-Id") or "").strip()
    if verified and email:
        if email in CASEWORKER_EMAILS:
            return "caseworker", user_id or email, "pomerium_email"
        # Authenticated non-caseworker → family (ownership map TBD)
        return "family", user_id or email, "pomerium_email"

    role = (request.headers.get("X-User-Role") or "").strip().lower()
    return role, user_id, "x_user_role_fallback"


def _check_role_access(
    method: str,
    path: str,
    role: str,
    user_id: str,
    *,
    verified: bool = False,
    email: Optional[str] = None,
) -> Optional[JSONResponse]:
    """Deny-by-default role gate (Pomerium edge + app defense in depth)."""
    is_audit = AUDIT_PATH_RE.match(path) is not None
    is_step = STEP_PATH_RE.match(path) is not None
    case_match = CASE_PATH_RE.match(path)

    # Audit + step: caseworker only
    if is_audit or is_step:
        if role != "caseworker":
            return JSONResponse(
                status_code=403,
                content={
                    "detail": "denied: only caseworker may access audit/step",
                    "identity": email or "unverified",
                    "verified": verified,
                },
            )
        return None

    # POST /case (create) — authenticated family or caseworker (matches Zero route B)
    if path.rstrip("/") == "/case" and method == "POST":
        if role in {"caseworker", "family"}:
            return None
        return JSONResponse(
            status_code=403,
            content={"detail": "denied: login required to create a case"},
        )

    if case_match is None:
        if role == "caseworker":
            return None
        return JSONResponse(
            status_code=403,
            content={"detail": "denied: caseworker role required"},
        )

    case_id = case_match.group("case_id")

    if role == "caseworker":
        if method in {"GET", "POST", "PUT", "PATCH", "DELETE"}:
            return None
        return JSONResponse(
            status_code=403,
            content={"detail": f"denied: caseworker cannot {method} {path}"},
        )

    if role == "family":
        # Verified Pomerium users: allow GET (ownership map is next iteration).
        # Local header mode: still require X-User-Id == case_id.
        if method == "GET":
            if verified:
                return None
            if not user_id or user_id != case_id:
                return JSONResponse(
                    status_code=403,
                    content={
                        "detail": (
                            "denied: family may only access /case/{their_own_id}/* "
                            f"(got case_id={case_id!r}, X-User-Id={user_id!r})"
                        ),
                    },
                )
            return None
        if method == "POST" and path.rstrip("/").endswith("/documents"):
            if verified or (user_id and user_id == case_id):
                return None
        return JSONResponse(
            status_code=403,
            content={"detail": "denied: family may only GET their own case"},
        )

    return JSONResponse(
        status_code=403,
        content={"detail": "denied: missing or unknown identity / X-User-Role"},
    )


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok", "case_id": "demo"}


@app.get("/case/demo/audit")
def get_demo_audit() -> list[dict]:
    """Return audit.log JSON lines as an array (newest last)."""
    return read_audit_log()


@app.post("/case", response_model=CaseCreateResponse)
async def create_case(
    family_name: str = Form(...),
    disaster_type: str = Form(...),
    files: Optional[list[UploadFile]] = File(None),
) -> CaseCreateResponse:
    case_id = str(uuid.uuid4())
    case_dir = UPLOAD_DIR / case_id
    case_dir.mkdir(parents=True, exist_ok=True)

    case = seed_scenario.seed_case(case_id, family_name, disaster_type)

    uploaded = files or []
    for upload in uploaded:
        if not upload.filename:
            continue
        dest = case_dir / upload.filename
        with dest.open("wb") as out:
            shutil.copyfileobj(upload.file, out)
        doc_type = _guess_doc_type(upload.filename)
        case["documents"].append(
            {
                "type": doc_type,
                "url": f"/uploads/{case_id}/{upload.filename}",
                "extracted": {},
            }
        )

    db.save_case(case)
    log_action("system", "case_created", f"case:{case_id}")

    return CaseCreateResponse(case_id=case_id)


@app.get("/case/{case_id}")
def get_case(case_id: str) -> dict:
    case = db.get_case(case_id)
    if case is None:
        raise HTTPException(status_code=404, detail="Case not found")
    return case


@app.post("/case/{case_id}/documents")
async def add_document(
    case_id: str,
    type: str = Form(...),
    file: UploadFile = File(...),
) -> list[dict]:
    case = db.get_case(case_id)
    if case is None:
        raise HTTPException(status_code=404, detail="Case not found")

    case_dir = UPLOAD_DIR / case_id
    case_dir.mkdir(parents=True, exist_ok=True)
    filename = file.filename or f"{type}.bin"
    dest = case_dir / filename
    with dest.open("wb") as out:
        shutil.copyfileobj(file.file, out)

    case["documents"].append(
        {
            "type": type,
            "url": f"/uploads/{case_id}/{filename}",
            "extracted": {},
        }
    )
    db.save_case(case)
    log_action("caseworker", "document_uploaded", type)
    return case["documents"]


@app.post("/case/{case_id}/step")
def step_case(case_id: str, body: Optional[StepRequest] = None) -> dict:
    if db.get_case(case_id) is None:
        raise HTTPException(status_code=404, detail="Case not found")
    event = body.event if body else None
    try:
        return run_step(case_id, event=event)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc


@app.get("/case/{case_id}/audit")
def get_audit(case_id: str) -> list[dict]:
    """Return combined audit trail (case DB + file log lines mentioning this case)."""
    if case_id == "demo":
        return read_audit_log()
    try:
        case_entries = list(db.get_audit_log(case_id))
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc

    file_entries = [
        e
        for e in read_audit_log()
        if case_id in str(e.get("resource", ""))
        or case_id in str(e.get("action", ""))
    ]
    # Prefer case-embedded agent events, then request log; de-dupe by timestamp+action+resource
    merged = case_entries + file_entries
    seen: set[tuple] = set()
    out: list[dict] = []
    for e in merged:
        key = (e.get("timestamp"), e.get("actor"), e.get("action"), e.get("resource"))
        if key in seen:
            continue
        seen.add(key)
        out.append(e)
    out.sort(key=lambda x: str(x.get("timestamp", "")))
    return out


def _guess_doc_type(filename: str) -> str:
    lower = filename.lower()
    if "insurance" in lower or "policy" in lower:
        return "insurance_policy"
    if "denial" in lower:
        return "denial_letter"
    if "fema" in lower:
        return "fema_application"
    return "other"
