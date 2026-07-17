# Climate Recovery Assistant — Sponsor integrations

This repo proves **Pomerium** (identity-aware access + audit trail) and **Akash**
(decentralized hosting) against a placeholder FastAPI service.

Once the real `/case` endpoints and Observe → Reason → Act → Adjust loop are
finished, they slot into the same [`backend/main.py`](backend/main.py).
**[`pomerium/pomerium.yaml`](pomerium/pomerium.yaml) and [`akash/deploy.yaml`](akash/deploy.yaml) do not need to change.**

```
.
├── README.md                 ← you are here
├── backend/
│   ├── main.py               # FastAPI app (+ audit middleware, role gate)
│   ├── requirements.txt
│   ├── Dockerfile            # python:3.11-slim → uvicorn :8000
│   ├── audit.log             # JSON lines (created at runtime)
│   └── integrations/
│       └── pomerium.py       # log_action → audit.log
├── pomerium/
│   ├── pomerium.yaml         # deny-by-default role policy
│   └── README.md             # install / run / curl proofs
└── akash/
    ├── deploy.yaml           # SDL (0.5 CPU / 512Mi / 1Gi)
    └── README.md             # manual Console steps (Shresth runs these)
```

## What each sponsor gets

| Sponsor   | Proof |
|-----------|--------|
| **Pomerium** | Proxy on `:8443` / Zero `:443` → app on `:8000`. `family` blocked from another case; `caseworker` allowed. Every request appends to `backend/audit.log`. Full write-up: [`docs/POMERIUM_INTEGRATION.md`](docs/POMERIUM_INTEGRATION.md). Frontend handoff: [`docs/JAYVART_POMERIUM_HANDOFF.md`](docs/JAYVART_POMERIUM_HANDOFF.md). |
| **Akash**    | Same Docker image leased on Akash; `GET {provider_url}/health` returns `{"status":"ok","case_id":"demo"}`. |

## Quick local check (no Pomerium / Akash)

```bash
cd backend
python3.11 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
uvicorn main:app --host 0.0.0.0 --port 8000

curl -s http://localhost:8000/health
# → {"status":"ok","case_id":"demo"}

curl -s -H "X-User-Role: caseworker" http://localhost:8000/case/demo/audit
```

## Next steps

1. **Pomerium** — follow [`pomerium/README.md`](pomerium/README.md) (exact install + curl).
2. **Akash** — follow [`akash/README.md`](akash/README.md). Manual Console steps only; Cursor cannot run them. If bidding stalls, screen-record and move on.
