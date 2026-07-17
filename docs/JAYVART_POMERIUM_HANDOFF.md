# Frontend ↔ Pomerium ↔ Backend (Shresth → Jayvart)

Jayvart: your Vite app should **never** call FastAPI directly in the demo path.
Call the Pomerium public base URL; Pomerium proxies to FastAPI after the role check.

```
Frontend (Vite, e.g. localhost:5173)
  → fetch(POMERIUM_PUBLIC_URL + "/case/...", { headers })
  → Pomerium (Zero) role / policy check
  → FastAPI upstream (localhost:8000 locally, Akash URL when deployed)
```

---

## 1. Base URL (`POMERIUM_PUBLIC_URL`)

| Environment | URL | Status |
|-------------|-----|--------|
| **Dev (direct FastAPI, bypass proxy)** | `http://localhost:8000` | Live now — use for wiring while Zero route is configured |
| **Dev (local Core yaml proxy)** | `https://localhost:8443` | Optional; self-signed TLS (`curl -sk`) |
| **Pomerium Zero (public)** | `https://api.bright-mustang-5516.pomerium.app` | Live route → FastAPI `:8000`. Edge OIDC allows `shresthkumarkarnani@gmail.com`; still send `X-User-Role` for app gate. |

**Send Jayvart the Zero From-URL the moment the console route turns green.**  
Until then, point `VITE_API_BASE_URL` / `POMERIUM_PUBLIC_URL` at `http://localhost:8000` with the same headers below — the FastAPI middleware enforces the same role rules.

Verify service (cluster starter): `https://verify.bright-mustang-5516.pomerium.app`

---

## 2. Routes & shapes (locked data contract)

All paths are relative to the base URL. Multipart where noted.

### `POST /case`
Create a case (caseworker only).

- **Content-Type:** `multipart/form-data`
- **Fields:** `family_name` (string), `disaster_type` (string, e.g. `"wildfire"`), `files[]` (optional)
- **Response `200`:**
```json
{ "case_id": "uuid-string" }
```

### `GET /case/{case_id}`
Full case object (family: own id only; caseworker: any).

```json
{
  "case_id": "string",
  "family_name": "string",
  "disaster_type": "wildfire",
  "documents": [
    {
      "type": "insurance_policy",
      "url": "...",
      "extracted": { "policy_number": "...", "coverage_amount": 0 }
    }
  ],
  "roadmap": {
    "progress_pct": 18,
    "tasks": [
      { "id": "t1", "title": "Apply for FEMA", "status": "done", "deadline": "2026-07-25" }
    ]
  },
  "funding_gap": 5000,
  "audit_log": [
    {
      "timestamp": "...",
      "actor": "agent",
      "action": "filed_appeal",
      "resource": "fema_case_1029"
    }
  ]
}
```

### `POST /case/{case_id}/documents`
Add a document (caseworker).

- **multipart:** `file`, `type` (e.g. `"insurance_policy"`)
- **Response `200`:** updated `documents` array

### `POST /case/{case_id}/step`
Advance one Observe/Reason/Act/Adjust beat (caseworker).

- **JSON body:**
```json
{ "event": "inspector_call" | "denial_letter" | "fema_grant_match" | null }
```
- `null` / omit → next unresolved seeded beat  
- named event → jump to that beat  
- **Response `200`:** full updated case object

### `GET /case/{case_id}/audit`
Audit trail, newest last (**caseworker only** — family gets `403`).

```json
[
  {
    "timestamp": "2026-07-17T21:00:00+00:00",
    "actor": "caseworker",
    "action": "GET",
    "resource": "/case/..."
  }
]
```

### `GET /health`
Public probe (no role header). `{ "status": "ok", "case_id": "demo" }`

---

## 3. Dev auth (no login screen yet)

Attach these on **every** `fetch()` (CORS already allows `*`):

### Family — polling / read-only UI
```http
X-User-Role: family
X-User-Id: <the family's own case_id>
```

Family may **only** `GET /case/{case_id}` and `GET /case/{case_id}/*` when `X-User-Id === case_id`.  
They **cannot** create cases, upload docs, run `/step`, or read `/audit` (those return `403`).

Example poll:
```ts
const base = import.meta.env.VITE_API_BASE_URL; // Pomerium URL or http://localhost:8000
const caseId = "..."; // from create response or demo seed

const res = await fetch(`${base}/case/${caseId}`, {
  headers: {
    "X-User-Role": "family",
    "X-User-Id": caseId,
  },
});
const caseData = await res.json();
```

### Caseworker — create / step / documents / audit (demo presenter or admin UI)
```http
X-User-Role: caseworker
X-User-Id: demo-worker
```

Example create + step:
```ts
const form = new FormData();
form.append("family_name", "Rivera");
form.append("disaster_type", "wildfire");

const created = await fetch(`${base}/case`, {
  method: "POST",
  headers: { "X-User-Role": "caseworker", "X-User-Id": "demo-worker" },
  body: form,
}).then((r) => r.json());

await fetch(`${base}/case/${created.case_id}/step`, {
  method: "POST",
  headers: {
    "Content-Type": "application/json",
    "X-User-Role": "caseworker",
    "X-User-Id": "demo-worker",
  },
  body: JSON.stringify({ event: null }),
});
```

> Real OIDC replaces these headers later (Pomerium claim → `X-Pomerium-Claim-Role`). For the hackathon, header mode is intentional.

---

## Quick curl smoke tests

```bash
BASE=http://localhost:8000   # swap for Zero public URL when live
CW=(-H "X-User-Role: caseworker" -H "X-User-Id: demo-worker")

# create
CASE_ID=$(curl -s -X POST "$BASE/case" "${CW[@]}" \
  -F "family_name=Rivera" -F "disaster_type=wildfire" | jq -r .case_id)

# family poll (must match case_id)
curl -s "$BASE/case/$CASE_ID" \
  -H "X-User-Role: family" -H "X-User-Id: $CASE_ID" | jq .roadmap

# family blocked from audit
curl -s -o /dev/null -w "%{http_code}\n" "$BASE/case/$CASE_ID/audit" \
  -H "X-User-Role: family" -H "X-User-Id: $CASE_ID"
# → 403
```

---

## Owner checklist (Shresth)

- [ ] Pomerium Zero `docker compose up -d` running (port 443)
- [ ] Console route: From `https://…bright-mustang-5516.pomerium.app` → To `http://host.docker.internal:8000`
- [ ] Paste the live From-URL here / Slack to Jayvart as `POMERIUM_PUBLIC_URL`
- [ ] FastAPI up on `:8000` while demoing
