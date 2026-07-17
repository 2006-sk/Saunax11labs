# Climate Recovery Assistant — Backend

Disaster-recovery case management agent for a hackathon demo. FastAPI + SQLite, with a scripted Observe / Reason / Act / Adjust loop and mocked Nexla / Zero / Pomerium integrations.

## Setup

```bash
cd backend
python3.11 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
# Edit .env and set ANTHROPIC_API_KEY (or OFFLINE_MODE=1 to skip the LLM)
```

## Run locally

```bash
cd backend
uvicorn main:app --reload --host 0.0.0.0 --port 8000
```

API docs: http://localhost:8000/docs

## Seed a demo case

```bash
curl -s -X POST http://localhost:8000/case \
  -F "family_name=Rivera" \
  -F "disaster_type=wildfire" \
  -F "files=@./sample_policy.pdf" | jq
```

Example response:

```json
{ "case_id": "a1b2c3d4-...." }
```

Fetch the full case:

```bash
CASE_ID=<paste-id>
curl -s http://localhost:8000/case/$CASE_ID | jq
```

## Trigger a step (live demo control)

Advance the next unresolved beat automatically:

```bash
curl -s -X POST http://localhost:8000/case/$CASE_ID/step \
  -H "Content-Type: application/json" \
  -d '{"event": null}' | jq
```

Or jump to a specific scenario beat:

```bash
# Beat 3 — insurance denial + appeal draft
curl -s -X POST http://localhost:8000/case/$CASE_ID/step \
  -H "Content-Type: application/json" \
  -d '{"event": "denial_letter"}' | jq

# Beat 4 — CA Wildfire Relief Fund match
curl -s -X POST http://localhost:8000/case/$CASE_ID/step \
  -H "Content-Type: application/json" \
  -d '{"event": "fema_grant_match"}' | jq
```

Audit trail (newest last):

```bash
curl -s http://localhost:8000/case/$CASE_ID/audit | jq
```

## Scripted timeline (5 beats)

| # | Beat / event           | What happens                                              |
|---|------------------------|-----------------------------------------------------------|
| 1 | `insurance_missing`    | Task "Upload insurance policy" → blocked                  |
| 2 | `insurance_uploaded`   | Extract policy fields; mark upload task done              |
| 3 | `denial_letter`        | OCR + draft appeal; add "Appeal insurance denial"         |
| 4 | `fema_grant_match`     | `gov_program_search`; add CA Wildfire Relief Fund task    |
| 5 | `payment_received`     | funding_gap = 14000 − 9000 = 5000; add remaining-funding  |

`inspector_call` is accepted as an alias for beat 2 (`insurance_uploaded`).

## Pomerium & Akash

- Identity proxy + curl proofs: [`../pomerium/README.md`](../pomerium/README.md)
- Akash Console deploy (manual): [`../akash/README.md`](../akash/README.md)
- Top-level overview: [`../README.md`](../README.md)

## Docker

```bash
cd backend
docker build -t climate-recovery-assistant:latest .
docker run --rm -p 8000:8000 --env-file .env climate-recovery-assistant:latest
```

## TODO — swap remaining mocks before submission

Replace these mock functions with Nagpal's real implementations (keep signatures identical):

**`integrations/nexla.py`**
- [ ] `get_unified_case(case_id) -> dict` — currently reads SQLite via `db.py`
- [ ] `write_case_update(case_id, field, value) -> None` — currently writes SQLite via `db.py`

**`integrations/zero.py`**
- [ ] `call_zero_tool(intent: str, payload: dict) -> dict` — currently returns canned fake results per intent (`ocr`, `verify_contractor`, `weather_lookup`, `gov_program_search`, `draft_appeal`)

**`integrations/pomerium.py`**
- [x] `log_action` writes JSON lines to `audit.log`; real edge policy is in `../pomerium/pomerium.yaml`
