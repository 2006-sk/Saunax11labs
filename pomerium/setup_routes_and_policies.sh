#!/usr/bin/env bash
# Create Climate Recovery Assistant routes + real PPL policies on Pomerium Zero.
#
# Uses email / authenticated_user criteria only (same identity mechanism as the
# Starter Policy). Does NOT use header criteria.
#
# Required env (pomerium/.env):
#   POMERIUM_API_TOKEN
#   POMERIUM_ORG_ID
#   POMERIUM_NAMESPACE_ID  (or POMERIUM_CLUSTER_ID)
#   POMERIUM_CASEWORKER_EMAILS  comma-separated, e.g. you@team.com,teammate@team.com
#
# Optional:
#   POMERIUM_FROM_HOST  default: https://api.bright-mustang-5516.pomerium.app
#   POMERIUM_UPSTREAM   default: http://host.docker.internal:8000
#
# Route matching (Zero / Console order): host → exact path → regex → prefix
# (descending). Regex routes therefore beat prefix routes for the same host,
# so recovery-caseworker-only (regex) wins over recovery-family-view (prefix
# /case) for /case/*/audit and /case/*/step.
#
# Public access field (from Pomerium GetRoute API / docs):
#   allowPublicUnauthenticatedAccess  (== allow_public_unauthenticated_access)
#
# Usage:
#   cd pomerium && set -a && source .env && set +a && ./setup_routes_and_policies.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATE_FILE="${SCRIPT_DIR}/.routes_policies_state.json"
API_BASE="https://console.pomerium.app/api/v0"

if [[ -f "${SCRIPT_DIR}/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "${SCRIPT_DIR}/.env"
  set +a
fi

POMERIUM_ORG_ID="${POMERIUM_ORG_ID:-${POMERIUM_ORGANIZATION_ID:-}}"
POMERIUM_NAMESPACE_ID="${POMERIUM_NAMESPACE_ID:-${POMERIUM_CLUSTER_ID:-}}"
POMERIUM_FROM_HOST="${POMERIUM_FROM_HOST:-https://api.bright-mustang-5516.pomerium.app}"
POMERIUM_UPSTREAM="${POMERIUM_UPSTREAM:-http://host.docker.internal:8000}"

die() { echo "ERROR: $*" >&2; exit 1; }
need() { [[ -n "${!1:-}" ]] || die "$1 is required (set in pomerium/.env)"; }

need POMERIUM_API_TOKEN
need POMERIUM_ORG_ID
need POMERIUM_NAMESPACE_ID
need POMERIUM_CASEWORKER_EMAILS

json_get() {
  python3 -c "import json,sys; d=json.loads(sys.argv[1]); ${2}" "$1"
}

api() {
  local method="$1" path="$2"
  shift 2
  curl -sS -X "${method}" "${API_BASE}${path}" \
    -H "Authorization: Bearer ${ID_TOKEN}" \
    -H "Accept: application/json" \
    -H "Content-Type: application/json" \
    "$@"
}

echo "==> Exchanging POMERIUM_API_TOKEN for ID token..."
TOKEN_RESP="$(curl -sS "${API_BASE}/token" \
  -H "Content-Type: application/json" \
  -d "{\"refreshToken\":\"${POMERIUM_API_TOKEN}\"}")"
ID_TOKEN="$(json_get "${TOKEN_RESP}" 'print(d.get("idToken") or "")')"
[[ -n "${ID_TOKEN}" ]] || die "failed to obtain idToken: ${TOKEN_RESP}"

# --- email list → JSON array ---
EMAILS_JSON="$(python3 -c '
import json, os
raw = os.environ.get("POMERIUM_CASEWORKER_EMAILS", "")
emails = [e.strip() for e in raw.split(",") if e.strip()]
if not emails:
    raise SystemExit("POMERIUM_CASEWORKER_EMAILS is empty")
print(json.dumps(emails))
')"

echo "==> Caseworker emails: ${EMAILS_JSON}"

ROUTE_BASE_FIELDS="$(cat <<EOF
  "to": ["${POMERIUM_UPSTREAM}"],
  "namespaceId": "${POMERIUM_NAMESPACE_ID}",
  "passIdentityHeaders": true,
  "showErrorDetails": true,
  "allowWebsockets": true,
  "allowSpdy": false,
  "enableGoogleCloudServerlessAuthentication": false,
  "preserveHostHeader": false,
  "tlsSkipVerify": false,
  "tlsUpstreamAllowRenegotiation": false
EOF
)"

delete_policy_by_name() {
  local name="$1"
  local policies
  policies="$(api GET "/organizations/${POMERIUM_ORG_ID}/policies?namespaceId=${POMERIUM_NAMESPACE_ID}")"
  while read -r pid; do
    [[ -z "${pid}" ]] && continue
    echo "    delete policy '${name}' → ${pid}"
    api DELETE "/organizations/${POMERIUM_ORG_ID}/policies/${pid}" >/dev/null || true
  done < <(python3 -c '
import json,sys
want=sys.argv[2]
for p in json.loads(sys.argv[1]):
  if (p.get("name") or "").strip()==want:
    print(p["id"])
' "${policies}" "${name}")
}

delete_route_by_name() {
  local name="$1"
  local routes
  routes="$(api GET "/organizations/${POMERIUM_ORG_ID}/routes?namespaceId=${POMERIUM_NAMESPACE_ID}")"
  while read -r rid; do
    [[ -z "${rid}" ]] && continue
    echo "    delete route '${name}' → ${rid}"
    api DELETE "/organizations/${POMERIUM_ORG_ID}/routes/${rid}" >/dev/null || true
  done < <(python3 -c '
import json,sys
want=sys.argv[2].lower()
for r in json.loads(sys.argv[1]):
  if (r.get("name") or "").strip().lower()==want:
    print(r["id"])
' "${routes}" "${name}")
}

create_policy() {
  local name="$1"
  local payload="$2"
  local resp id
  echo "==> Creating policy: ${name}" >&2
  resp="$(api POST "/organizations/${POMERIUM_ORG_ID}/policies" --data "${payload}")"
  id="$(json_get "${resp}" 'print(d.get("id") or "")')"
  [[ -n "${id}" ]] || die "create policy ${name} failed: ${resp}"
  echo "    Policy ID: ${id}" >&2
  printf '%s' "${id}"
}

create_route() {
  local payload="$1"
  local resp id
  resp="$(api POST "/organizations/${POMERIUM_ORG_ID}/routes" --data "${payload}")"
  id="$(json_get "${resp}" 'print(d.get("id") or "")')"
  [[ -n "${id}" ]] || die "create route failed: ${resp}"
  printf '%s' "${id}"
}

# ---------------------------------------------------------------------------
# Cleanup probes / old open-access policy names (idempotent)
# ---------------------------------------------------------------------------
echo "==> Cleaning probe / placeholder policies (if present)..."
for n in \
  "email-in-probe" "auth-user-probe" "family-caseworker-access-probe" \
  "test-open" "schema-probe-delete-me"
do
  delete_policy_by_name "${n}"
done
delete_route_by_name "schema-probe-delete-me"

# Free quota: remove old accept:true policy after we create replacements
# (delete old catch-all route first so it can be recreated as three routes)

echo "==> Removing old catch-all API routes (Climate Recovery API / recovery-api)..."
delete_route_by_name "Climate Recovery API"
delete_route_by_name "recovery-api"
delete_route_by_name "health-check"
delete_route_by_name "recovery-family-view"
delete_route_by_name "recovery-caseworker-only"

echo "==> Removing old family-caseworker-access (accept:true) if present..."
delete_policy_by_name "family-caseworker-access"
delete_policy_by_name "family-view-policy"
delete_policy_by_name "caseworker-only-policy"
delete_policy_by_name "health-public-policy"

# ---------------------------------------------------------------------------
# STEP 2 — Policies (real PPL only)
# ---------------------------------------------------------------------------

FAMILY_VIEW_PAYLOAD="$(cat <<EOF
{
  "namespaceId": "${POMERIUM_NAMESPACE_ID}",
  "name": "family-view-policy",
  "enforced": false,
  "ppl": [
    {
      "allow": {
        "and": [
          { "authenticated_user": true }
        ]
      }
    }
  ],
  "description": "Any logged-in user may reach family case view / create paths",
  "explanation": "Sign in with Pomerium hosted authenticate",
  "remediation": "Log in via the Pomerium login page"
}
EOF
)"

CASEWORKER_PAYLOAD="$(python3 -c '
import json, os
emails = [e.strip() for e in os.environ["POMERIUM_CASEWORKER_EMAILS"].split(",") if e.strip()]
# PPL String Matcher supports "in" for email lists (confirmed via Zero API probe)
ppl = [{"allow": {"and": [{"email": {"in": emails}}]}}]
body = {
  "namespaceId": os.environ["POMERIUM_NAMESPACE_ID"],
  "name": "caseworker-only-policy",
  "enforced": False,
  "ppl": ppl,
  "description": "Caseworker-only paths (audit / step) — email allowlist via hosted IdP",
  "explanation": "Your email is not on the caseworker allowlist",
  "remediation": "Sign in with an approved caseworker account",
}
print(json.dumps(body))
')"

FAMILY_VIEW_ID="$(create_policy "family-view-policy" "${FAMILY_VIEW_PAYLOAD}")"
echo
CASEWORKER_ID="$(create_policy "caseworker-only-policy" "${CASEWORKER_PAYLOAD}")"
echo

# ---------------------------------------------------------------------------
# STEP 1 — Three routes
# ---------------------------------------------------------------------------

# A) health-check — try allowPublicUnauthenticatedAccess (API field name from
#    GetRoute schema). Zero often omits it on GET, so also attach a tiny
#    accept:true policy so LB probes work reliably.
echo "==> Creating policy: health-public-policy (accept:true for /health)" >&2
HEALTH_POL_PAYLOAD="$(cat <<EOF
{
  "namespaceId": "${POMERIUM_NAMESPACE_ID}",
  "name": "health-public-policy",
  "enforced": false,
  "ppl": [ { "allow": { "or": [ { "accept": true } ] } } ],
  "description": "Public /health for Akash/LB probes (complements allowPublicUnauthenticatedAccess)",
  "explanation": "n/a",
  "remediation": "n/a"
}
EOF
)"
HEALTH_POL_ID="$(create_policy "health-public-policy" "${HEALTH_POL_PAYLOAD}")"
echo

echo "==> Creating route: health-check (public /health)"
HEALTH_PAYLOAD="$(cat <<EOF
{
  "name": "health-check",
  "from": "${POMERIUM_FROM_HOST}",
  "prefix": "/health",
  "policyIds": ["${HEALTH_POL_ID}"],
  "allowPublicUnauthenticatedAccess": true,
  ${ROUTE_BASE_FIELDS}
}
EOF
)"
HEALTH_ID="$(create_route "${HEALTH_PAYLOAD}")"
echo "    Route ID: ${HEALTH_ID}"

# C) recovery-caseworker-only — regex BEFORE family prefix (regex group wins)
#    Matches /case/{id}/audit and /case/{id}/step (and trailing slash variants)
echo "==> Creating route: recovery-caseworker-only (regex audit|step)"
CASEWORKER_ROUTE_PAYLOAD="$(cat <<EOF
{
  "name": "recovery-caseworker-only",
  "from": "${POMERIUM_FROM_HOST}",
  "regex": "^/case/[^/]+/(audit|step)/?$",
  "policyIds": ["${CASEWORKER_ID}"],
  "allowPublicUnauthenticatedAccess": false,
  ${ROUTE_BASE_FIELDS}
}
EOF
)"
CASEWORKER_ROUTE_ID="$(create_route "${CASEWORKER_ROUTE_PAYLOAD}")"
echo "    Route ID: ${CASEWORKER_ROUTE_ID}"

# B) recovery-family-view — prefix /case (covers GET /case/{id}, POST /case, docs upload)
echo "==> Creating route: recovery-family-view (prefix /case)"
FAMILY_ROUTE_PAYLOAD="$(cat <<EOF
{
  "name": "recovery-family-view",
  "from": "${POMERIUM_FROM_HOST}",
  "prefix": "/case",
  "policyIds": ["${FAMILY_VIEW_ID}"],
  "allowPublicUnauthenticatedAccess": false,
  ${ROUTE_BASE_FIELDS}
}
EOF
)"
FAMILY_ROUTE_ID="$(create_route "${FAMILY_ROUTE_PAYLOAD}")"
echo "    Route ID: ${FAMILY_ROUTE_ID}"

# ---------------------------------------------------------------------------
# STEP 4 — Confirm cleanup of accept:true leftovers
# ---------------------------------------------------------------------------
delete_policy_by_name "family-caseworker-access"
delete_policy_by_name "test-open"

# Persist state for teardown helpers
FAMILY_VIEW_ID="${FAMILY_VIEW_ID}" CASEWORKER_ID="${CASEWORKER_ID}" \
HEALTH_ID="${HEALTH_ID}" FAMILY_ROUTE_ID="${FAMILY_ROUTE_ID}" \
CASEWORKER_ROUTE_ID="${CASEWORKER_ROUTE_ID}" HEALTH_POL_ID="${HEALTH_POL_ID}" \
POMERIUM_FROM_HOST="${POMERIUM_FROM_HOST}" STATE_FILE="${STATE_FILE}" \
python3 -c '
import json, os
state = {
  "policies": {
    "family-view-policy": os.environ["FAMILY_VIEW_ID"],
    "caseworker-only-policy": os.environ["CASEWORKER_ID"],
    "health-public-policy": os.environ.get("HEALTH_POL_ID", ""),
  },
  "routes": {
    "health-check": os.environ["HEALTH_ID"],
    "recovery-family-view": os.environ["FAMILY_ROUTE_ID"],
    "recovery-caseworker-only": os.environ["CASEWORKER_ROUTE_ID"],
  },
  "from": os.environ["POMERIUM_FROM_HOST"],
}
open(os.environ["STATE_FILE"], "w").write(json.dumps(state, indent=2) + "\n")
print("state →", os.environ["STATE_FILE"])
'

# ---------------------------------------------------------------------------
# STEP 5 — Summary for Devpost
# ---------------------------------------------------------------------------
echo ""
echo "=============================================="
echo " FINAL POLICIES"
echo "=============================================="
api GET "/organizations/${POMERIUM_ORG_ID}/policies?namespaceId=${POMERIUM_NAMESPACE_ID}" \
  | python3 -c '
import json,sys
print(f"{chr(10)}NAME                                     ID                             CHECKS")
print("-"*100)
for p in json.load(sys.stdin):
    name=p.get("name") or ""
    pid=p.get("id") or ""
    ppl=json.dumps(p.get("ppl"))
    if "authenticated_user" in ppl:
        check="authenticated_user (any logged-in IdP user)"
    elif "\"in\"" in ppl and "email" in ppl:
        check="email in allowlist (caseworker IdP emails)"
    elif "email" in ppl:
        check="email is (starter / specific account)"
    elif "accept" in ppl:
        check="accept:true (OPEN — should not remain for API)"
    else:
        check=ppl[:60]
    print(f"{name:40.40} {pid:30} {check}")
'

echo ""
echo "=============================================="
echo " FINAL ROUTES (paste into Devpost)"
echo "=============================================="
api GET "/organizations/${POMERIUM_ORG_ID}/routes?namespaceId=${POMERIUM_NAMESPACE_ID}" \
  | python3 -c '
import json,sys
for r in json.load(sys.stdin):
    name=r.get("name") or ""
    if name not in ("health-check","recovery-family-view","recovery-caseworker-only","SSH","Verify"):
        continue
    frm=r.get("from") or ""
    prefix=r.get("prefix") or ""
    regex=r.get("regex") or ""
    pubs=r.get("allowPublicUnauthenticatedAccess")
    pols=",".join(r.get("policyIds") or []) or "(none / public)"
    match = ("regex=" + regex) if regex else (("prefix=" + prefix) if prefix else "(host)")
    print("- " + name)
    print("    From:   " + frm)
    print("    Match:  " + match)
    print("    Public: " + str(pubs))
    print("    Policies: " + pols)
    print("    To:     " + str(r.get("to")))
    print()
'

echo "Public health URL:     ${POMERIUM_FROM_HOST}/health"
echo "Family case API base:  ${POMERIUM_FROM_HOST}/case/..."
echo "Caseworker audit/step: ${POMERIUM_FROM_HOST}/case/{id}/audit|step"
echo ""
echo "Done. Backend still enforces roles; Prefer X-Pomerium-Claim-Email when present."
