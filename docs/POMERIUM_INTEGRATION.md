# Pomerium Integration — Climate Recovery Assistant

**Owner:** Shresth (backend)  
**Consumers:** Jayvart (frontend), demo presenters  
**Status (2026-07-17):** Pomerium Zero cluster **connected and running** via Docker Compose on Colima. FastAPI role gate + audit trail live. Console **app route** for `/case` still needs to be created (proxy currently reports `configuration has no policies` for custom routes; verify hostname is healthy).

| Field | Value |
|-------|--------|
| Starter domain | `bright-mustang-5516.pomerium.app` |
| **Cluster ID** | `bSJPnsMKpJWKzmbMsnRZZcmrzHV` |
| Organization ID | `bsrnXMpVGcGhQGRNwFRHVvPNJfn` |
| Namespace ID | `bSJPnsMKpJWKzmbMsnRZZcmrzHV` (same as cluster) |
| Verify URL | `https://verify.bright-mustang-5516.pomerium.app` |
| **App API URL** | `https://api.bright-mustang-5516.pomerium.app` → `http://host.docker.internal:8000` |
| Edge policy | Allow `shresthkumarkarnani@gmail.com` (Zero OIDC); FastAPI still checks `X-User-Role` |

### Credentials (gitignored — never commit)

| Env var | Purpose |
|---------|---------|
| `POMERIUM_ZERO_TOKEN` | **Cluster identity token** — starts the proxy (`docker compose`) |
| `POMERIUM_API_TOKEN` | **API User token** — exchange at `POST /api/v0/token` → `idToken` for management API |
| `POMERIUM_CLUSTER_ID` | `bSJPnsMKpJWKzmbMsnRZZcmrzHV` |

Stored in `pomerium/.env` and `backend/.env`.

**How we connect with both:**

1. Proxy connection uses **cluster identity token** only (`POMERIUM_ZERO_TOKEN`).
2. Management (list clusters, create routes, rotate cluster token) uses:
   ```bash
   curl -s https://console.pomerium.app/api/v0/token \
     -H 'Content-Type: application/json' \
     -d "{\"refreshToken\":\"$POMERIUM_API_TOKEN\"}"
   # → { "idToken": "eyJ...", "expiresInSeconds": "3600" }
   ```
   then `Authorization: Bearer <idToken>` against `/api/v0/organizations/.../clusters/<clusterId>/...`.
3. Rotating the cluster token: `POST .../clusters/{clusterId}/token` with the ID token → new `refreshToken` → update `POMERIUM_ZERO_TOKEN` and recreate containers.

Related docs:
- [`pomerium/README.md`](../pomerium/README.md) — install / run commands
- [`docs/JAYVART_POMERIUM_HANDOFF.md`](./JAYVART_POMERIUM_HANDOFF.md) — frontend base URL, routes, headers

---

## 1. What Pomerium is doing in this project

Pomerium is the **identity-aware reverse proxy** in front of the Climate Recovery Assistant FastAPI API.

```
Jayvart Vite UI (localhost:5173)
        │
        │  fetch(POMERIUM_PUBLIC_URL + "/case/...")
        │  + X-User-Role / X-User-Id  (hackathon header mode)
        ▼
┌───────────────────────────────────────┐
│  Pomerium Zero                        │
│  cluster: bright-mustang-5516         │
│  cluster-id: bSJPnsMKpJWKzmbMsnRZZcmrzHV │
│  containers: pomerium + verify        │
│  listen: 0.0.0.0:443                  │
│  policy: deny-by-default              │
└───────────────────┬───────────────────┘
                    │  proxy upstream
                    ▼
┌───────────────────────────────────────┐
│  FastAPI  (uvicorn :8000)             │
│  middleware: same role rules          │
│  integrations/pomerium.py → audit.log │
└───────────────────────────────────────┘
```

**Design choice for the hackathon:**  
We run **two complementary layers**:

| Layer | File(s) | Job |
|-------|---------|-----|
| **Edge proxy** | Pomerium Zero (`compose.yaml`) + optional Core `pomerium.yaml` | Terminate TLS, host public From-URL, sync with console.pomerium.app, eventually enforce OIDC claims |
| **App gate + audit** | `backend/main.py` middleware + `integrations/pomerium.py` | Enforce `X-User-Role` / `X-User-Id` today; append every request to `audit.log` |

Header mode means curl and Vite work **without** a browser login screen. Before production, swap headers for real OIDC claims (`claim/role`, `claim/case_id`).

---

## 2. Roles & access policy (deny by default)

| Role | Allowed | Denied |
|------|---------|--------|
| **family** | `GET /case/{own_case_id}` and nested GETs when `X-User-Id == case_id` | `POST /case`, `/step`, `/documents`, any `/audit`, other families’ cases |
| **caseworker** | `GET`/`POST` any `/case/*`, exclusive `/audit` and `/case/{id}/audit` | — |
| **anonymous / missing role** | `GET /health`, OpenAPI docs | Everything else → `403` |
| **OPTIONS** | Always allowed (CORS preflight) | — |

Policy is encoded in three places that must stay aligned:

1. **`pomerium/pomerium.yaml`** — Core/local declarative policy (family vs caseworker claim rules)
2. **`backend/main.py` → `pomerium_audit_and_role_gate`** — runtime enforcement for header-mode demos
3. **Pomerium Zero console routes** — cloud-managed From → To (once created)

---

## 3. What we built / changed (chronological)

### 3.1 Policy + audit scaffolding (repo)

| Artifact | Purpose |
|----------|---------|
| `pomerium/pomerium.yaml` | Local Core config: `:8443` → `localhost:8000`, public `/health`, caseworker-only audit, family own-case GET, hackathon fall-through route |
| `backend/integrations/pomerium.py` | `log_action()` / `read_audit_log()` → JSON lines in `backend/audit.log` |
| `backend/main.py` middleware | Logs every request; returns `403` JSON with deny reasons matching yaml intent |
| `GET /case/demo/audit` + `GET /case/{id}/audit` | Caseworker-readable audit APIs |

### 3.2 Pomerium Zero cluster token

- Received **Pomerium Zero cluster token** from console (cluster **`bright-mustang-5516`**)
- Stored as `POMERIUM_ZERO_TOKEN` in:
  - `pomerium/.env` (chmod 600, gitignored)
  - `backend/.env` (gitignored)
- Placeholder added to `backend/.env.example` (empty value — never commit the real token)
- Root `.gitignore` updated for `pomerium/.env` / `backend/.env`

### 3.3 First Zero connect (Homebrew binary)

- Installed Pomerium **0.33.0** via `brew tap pomerium/tap && brew install pomerium`
- Ran Zero mode: `POMERIUM_ZERO_TOKEN=… pomerium`
- Confirmed cloud bootstrap:
  - organization / cluster IDs loaded
  - databroker reconciler succeeded
  - message: `proxy: configuration has no policies` (expected until a console route exists)

### 3.4 Console install snippet → `pomerium/compose.yaml`

Matched the official console **Setup Configuration** snippet:

- Image: `pomerium/pomerium:v0.32.8`
- Port: `443:443`
- Env: `POMERIUM_ZERO_TOKEN` (from `.env`, not hardcoded in git)
- Volume: `pomerium-cache` → `/var/cache`
- Network alias: `verify.bright-mustang-5516.pomerium.app`
- Sidecar: `pomerium/verify:latest` as host alias `verify`
- Extra: `host.docker.internal:host-gateway` so Zero can reach FastAPI on the Mac host `:8000`

### 3.5 Docker engine (Colima) — unblocked `docker compose up -d`

Docker Desktop was **not** installed (`Docker.app` missing / broken symlink). We:

1. Installed **Docker CLI**, **docker-compose plugin**, and **Colima** via Homebrew  
2. Hit **disk full** (`no space left on device`) while creating the VM  
3. Freed ~8–9 GiB (incomplete Colima VM, pip/playwright/Spotify/Google caches, Homebrew cleanup)  
4. Started Colima lean: `colima start --cpu 2 --memory 2 --disk 8`  
5. Fixed `~/.docker/config.json`:
   - removed `docker-credential-desktop` (missing binary broke pulls)
   - set `cliPluginsExtraDirs` → `/opt/homebrew/lib/docker/cli-plugins`
6. Ran successfully:

```bash
cd pomerium
docker compose --env-file .env up -d
```

### 3.6 Verified runtime state

```text
NAME                  IMAGE                       STATUS         PORTS
pomerium-pomerium-1   pomerium/pomerium:v0.32.8   Up             0.0.0.0:443->443/tcp
pomerium-verify-1     pomerium/verify:latest      Up
```

Evidence Zero is connected:

- Bootstrap + databroker reconciler success in container logs  
- Authorize check for `verify.bright-mustang-5516.pomerium.app` → `/.well-known/pomerium/jwks.json` **allow:true**  
- FastAPI still healthy: `GET http://127.0.0.1:8000/health` → `{"status":"ok","case_id":"demo"}`

### 3.7 Frontend handoff doc

Wrote [`docs/JAYVART_POMERIUM_HANDOFF.md`](./JAYVART_POMERIUM_HANDOFF.md) with:

1. Base URL strategy (localhost now → Zero From-URL when route is live)  
2. Exact API routes + data-contract shapes  
3. Dev auth headers for **family** (poll) vs **caseworker** (mutate)

---

## 4. File map

```
family-voice-bridge-backend/
├── pomerium/
│   ├── compose.yaml          # Zero install (console snippet)
│   ├── pomerium.yaml         # Local Core policy (header/OIDC-ready)
│   ├── .env                  # POMERIUM_ZERO_TOKEN (secret, gitignored)
│   └── README.md             # Runbook
├── backend/
│   ├── main.py               # CORS + pomerium_audit_and_role_gate middleware
│   ├── integrations/pomerium.py
│   ├── audit.log             # Append-only JSON lines (runtime)
│   └── .env                  # Includes POMERIUM_ZERO_TOKEN (gitignored)
└── docs/
    ├── POMERIUM_INTEGRATION.md   # this file
    └── JAYVART_POMERIUM_HANDOFF.md
```

---

## 5. How to run (current recommended path)

### Prerequisites

- FastAPI on `:8000`
- Colima running (`colima status`)
- `pomerium/.env` containing `POMERIUM_ZERO_TOKEN`

### Start stack

```bash
# Terminal A — API
cd backend
source .venv/bin/activate
uvicorn main:app --host 0.0.0.0 --port 8000

# Terminal B — Docker engine (once per reboot)
colima start

# Terminal C — Pomerium Zero
cd pomerium
docker compose --env-file .env up -d
docker compose logs -f pomerium
```

### Useful commands

```bash
docker compose -f pomerium/compose.yaml ps
docker compose -f pomerium/compose.yaml logs --tail 50 pomerium
curl -s http://localhost:8000/health
curl -s -H "X-User-Role: caseworker" http://localhost:8000/case/demo/audit | head
```

### Alternate: Homebrew Zero (no Docker)

```bash
set -a && source pomerium/.env && set +a
POMERIUM_ZERO_TOKEN="$POMERIUM_ZERO_TOKEN" pomerium
```

### Alternate: local Core yaml (no Zero cloud)

```bash
pomerium -config pomerium/pomerium.yaml
# → https://localhost:8443  (insecure_server: true)
```

---

## 6. Console route (required to finish the public URL)

Zero is **connected**, but custom app traffic needs a route in [console.pomerium.app](https://console.pomerium.app):

| Field | Value |
|-------|--------|
| **From** | `https://<name>.bright-mustang-5516.pomerium.app` (you choose `<name>`) |
| **To / upstream** | `http://host.docker.internal:8000` (Compose on Colima/Mac) |
| Optional | Pass identity headers; map claim `role` → app headers later |

Until that exists:

- Logs show `proxy: configuration has no policies` for app paths  
- `https://127.0.0.1/health` may return **404 route_not_found** (no matching From host)  
- Jayvart should use **`http://localhost:8000`** with the same role headers

When the route is green, send Jayvart:

```text
POMERIUM_PUBLIC_URL=https://<name>.bright-mustang-5516.pomerium.app
```

---

## 7. Dev authentication contract (for frontend)

### Family — read / poll only

```http
X-User-Role: family
X-User-Id: <case_id>
```

```ts
await fetch(`${base}/case/${caseId}`, {
  headers: {
    "X-User-Role": "family",
    "X-User-Id": caseId,
  },
});
```

### Caseworker — create, step, documents, audit

```http
X-User-Role: caseworker
X-User-Id: demo-worker
```

### Public

`GET /health` — no headers required.

### Production path (TODO)

1. Remove hackathon `allow_public_unauthenticated_access` fall-through in Core yaml / Zero public routes  
2. Wire real IdP; map claims:
   - `role` → `X-Pomerium-Claim-Role` / app role  
   - `case_id` → family ownership  
3. Prefer Pomerium edge deny over (or in addition to) FastAPI middleware  
4. Rotate cluster token if it was ever pasted into chat or committed

---

## 8. Audit trail

Every HTTP request through FastAPI middleware calls:

```python
log_action(actor, method, path)  # → backend/audit.log JSONL
```

Shape:

```json
{
  "timestamp": "2026-07-17T21:00:00.000000+00:00",
  "actor": "family",
  "action": "GET",
  "resource": "/case/<case_id>"
}
```

Read via:

- `GET /case/demo/audit` (global file dump helper)  
- `GET /case/{case_id}/audit` (caseworker; also case-embedded `audit_log` from agent steps)

Comment in code (and original stub): replace with real `pomerium run` wrapping + policy-based role check before submission if sponsors require edge-only enforcement.

---

## 9. Troubleshooting log (what we already hit)

| Symptom | Cause | Fix applied |
|---------|--------|-------------|
| `docker compose` / daemon errors | No Docker Desktop | Installed Colima + Docker CLI |
| `no space left on device` | Disk 100% full | Deleted incomplete Colima VM + large caches (~8–9 GiB) |
| `docker-credential-desktop` missing | config pointed at Desktop helper | Removed `credsStore` from `~/.docker/config.json` |
| `403 denied: caseworker role required` | Forgot headers | Always send `X-User-Role` |
| `proxy: configuration has no policies` | No Zero console route yet | Create From→To in console |
| `404 route_not_found` on `https://127.0.0.1/…` | Request Host doesn’t match Zero From URL | Use console hostname or hit FastAPI `:8000` directly |

---

## 10. Security notes

- **Never commit** `POMERIUM_ZERO_TOKEN`, `shared_secret`, or `cookie_secret`  
- Cluster token was shared in chat during setup — **rotate in console** if the thread may be exposed  
- Local `pomerium.yaml` secrets are demo placeholders; regenerate with `head -c32 /dev/urandom | base64` before any shared deploy  
- Header-based roles are **forgeable** by anyone who can reach the upstream; acceptable only for hackathon / local demos behind trust assumptions

---

## 11. Checklist

- [x] Role policy defined (family vs caseworker, deny by default)  
- [x] FastAPI middleware + `audit.log` helper  
- [x] Local Core `pomerium.yaml`  
- [x] Zero cluster token stored in gitignored `.env`  
- [x] `compose.yaml` matching console snippet (`v0.32.8` + verify alias)  
- [x] Colima Docker engine running  
- [x] `docker compose up -d` — Pomerium + verify **Up** on `:443`  
- [x] Zero bootstrap / verify JWKS authorize success in logs  
- [x] Jayvart handoff doc written  
- [ ] Create Zero **From → To** route for the app (`host.docker.internal:8000`)  
- [ ] Send Jayvart the live `POMERIUM_PUBLIC_URL`  
- [ ] Swap header mode for real OIDC before production  

---

## 12. One-liner summary

We connected **Pomerium Zero cluster `bright-mustang-5516`**, run it with **Docker Compose on Colima** (`pomerium/pomerium:v0.32.8` + verify on **:443**), keep FastAPI on **:8000** behind a matching **header-based role gate + audit.log**, and documented the **From-URL / routes / `X-User-Role` contract** for Jayvart’s frontend — pending only the console route that publishes the public `*.bright-mustang-5516.pomerium.app` hostname.
