# Pomerium — Climate Recovery Assistant

Identity-aware proxy in front of the FastAPI stub on `localhost:8000`.
Policy lives in [`pomerium.yaml`](./pomerium.yaml).

> **swap test IdP for real OIDC before a production deploy — fine for hackathon demo**

For today's demo (no full IdP), Pomerium proxies to the app and the FastAPI
middleware enforces `X-User-Role` / `X-User-Id` with the same deny-by-default
rules encoded in `pomerium.yaml`.

---

## 1. Install Pomerium

**macOS (Homebrew):**

```bash
brew tap pomerium/tap
brew install pomerium
pomerium --version
```

If the tap name fails, try the older tap:

```bash
brew tap pomerium/pomerium
brew install pomerium
```

**Linux / other (curl binary):**

```bash
# Pick the latest release asset for your OS/arch from:
#   https://github.com/pomerium/pomerium/releases
#
# Example (linux amd64) — replace VERSION:
VERSION=0.28.0
curl -L -o pomerium.tar.gz \
  "https://github.com/pomerium/pomerium/releases/download/v${VERSION}/pomerium-linux-amd64.tar.gz"
tar -xzf pomerium.tar.gz
sudo mv pomerium /usr/local/bin/
pomerium --version
```

**Docker (no local install):**

```bash
docker pull pomerium/pomerium:latest
```

---

## 2. Run Pomerium against localhost:8000

Start the FastAPI stub first (separate terminal):

```bash
cd backend
python3.11 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
uvicorn main:app --host 0.0.0.0 --port 8000
```

### Option A — Pomerium Zero (cloud-managed)

Put your cluster token in `pomerium/.env` (gitignored):

```bash
# pomerium/.env
POMERIUM_ZERO_TOKEN=<paste-from-console.pomerium.app>
```

**Docker (recommended — matches console install snippet):**

```bash
# Requires Docker Desktop or Colima
cd pomerium
docker compose --env-file .env up -d
docker compose logs -f pomerium
```

`compose.yaml` uses image `pomerium/pomerium:v0.32.8`, exposes **443**, and includes the
`verify.bright-mustang-5516.pomerium.app` alias + `pomerium/verify` service.

### Configure real routes + policies (email / authenticated_user)

```bash
cd pomerium
# Required in .env:
#   POMERIUM_API_TOKEN, POMERIUM_ORG_ID, POMERIUM_NAMESPACE_ID
#   POMERIUM_CASEWORKER_EMAILS=you@team.com,teammate@team.com
set -a && source .env && set +a
./setup_routes_and_policies.sh
```

Creates three API routes on `https://api.bright-mustang-5516.pomerium.app`:

| Route | Match | Policy |
|-------|--------|--------|
| `health-check` | prefix `/health` | public (`allowPublicUnauthenticatedAccess`) |
| `recovery-caseworker-only` | regex `^/case/[^/]+/(audit\|step)/?$` | `caseworker-only-policy` (email `in` list) |
| `recovery-family-view` | prefix `/case` | `family-view-policy` (`authenticated_user`) |

Regex routes are evaluated before prefix routes, so audit/step hit the caseworker policy.

### Legacy header-policy helper

```bash
./setup_policy.sh                 # older accept:true helper (superseded)
./teardown_policy.sh
```

**Homebrew (no Docker):**

```bash
set -a && source pomerium/.env && set +a
POMERIUM_ZERO_TOKEN="$POMERIUM_ZERO_TOKEN" pomerium
```

In [console.pomerium.app](https://console.pomerium.app), add a route whose upstream is
`http://host.docker.internal:8000` (Docker) or `http://127.0.0.1:8000` (Homebrew).
Until a route exists, logs will say `proxy: configuration has no policies`.

### Option B — Local Core config (header demo, no cloud)

```bash
# From repo root (family-voice-bridge-backend/)
pomerium -config pomerium/pomerium.yaml
```

Docker equivalent (Core / local yaml — not Zero):

```bash
docker run --rm -it \
  --network host \
  -v "$(pwd)/pomerium/pomerium.yaml:/pomerium/config.yaml:ro" \
  pomerium/pomerium:latest \
  -config /pomerium/config.yaml
```
Proxy listens on **https://localhost:8443** (`insecure_server: true` for local TLS-less convenience — do not use in production).

Sanity check (public health):

```bash
curl -sk https://localhost:8443/health
# → {"status":"ok","case_id":"demo"}
```

---

## 3. Prove role enforcement with curl

Family may only `GET /case/{their_own_id}/*`. Use `X-User-Id` as the owned case id.

**Blocked — family reading another family's case:**

```bash
curl -sk -o /dev/null -w "%{http_code}\n" \
  -H "X-User-Role: family" \
  -H "X-User-Id: demo" \
  https://localhost:8443/case/other-family-id

# → 403
```

**Allowed — caseworker reading that same case:**

```bash
curl -sk -o /dev/null -w "%{http_code}\n" \
  -H "X-User-Role: caseworker" \
  https://localhost:8443/case/other-family-id

# → 404 (authorized; case simply isn't in the DB yet) — NOT 403
```

**Allowed — family reading their own case:**

```bash
curl -sk -o /dev/null -w "%{http_code}\n" \
  -H "X-User-Role: family" \
  -H "X-User-Id: demo" \
  https://localhost:8443/case/demo

# → 404 or 200 (authorized) — NOT 403
```

**Blocked — family hitting audit:**

```bash
curl -sk -o /dev/null -w "%{http_code}\n" \
  -H "X-User-Role: family" \
  -H "X-User-Id: demo" \
  https://localhost:8443/case/demo/audit

# → 403
```

**Allowed — caseworker hitting audit:**

```bash
curl -sk \
  -H "X-User-Role: caseworker" \
  https://localhost:8443/case/demo/audit
```

> If Pomerium is not running, the same headers work against
> `http://localhost:8000` — the FastAPI gate still enforces the policy.

---

## 4. Confirm `audit.log` is populating

Every request (allowed or denied) appends one JSON line via
`integrations.pomerium.log_action`.

```bash
# Generate a few lines
curl -sk -H "X-User-Role: family" -H "X-User-Id: demo" \
  https://localhost:8443/case/other-family-id
curl -sk -H "X-User-Role: caseworker" \
  https://localhost:8443/health
curl -sk -H "X-User-Role: caseworker" \
  https://localhost:8443/case/demo/audit

# Tail the file
tail -n 20 backend/audit.log

# Or fetch via the API (caseworker only)
curl -sk -H "X-User-Role: caseworker" \
  https://localhost:8443/case/demo/audit | python3 -m json.tool
```

You should see objects shaped like:

```json
{"timestamp":"2026-07-17T20:00:00.000000+00:00","actor":"family","action":"GET","resource":"/case/other-family-id"}
```
