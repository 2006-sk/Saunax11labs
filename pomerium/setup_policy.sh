#!/usr/bin/env bash
# Configure Pomerium Zero policy "family-caseworker-access" via REST API
# and attach it to the recovery API route (replacing temporary test-open).
#
# Required env (from pomerium/.env — never hardcode secrets):
#   POMERIUM_API_TOKEN   API User token from console → Account → API Tokens
#   POMERIUM_ORG_ID      Organization ID
#
# Optional:
#   POMERIUM_NAMESPACE_ID / POMERIUM_CLUSTER_ID  namespace for the policy
#   POMERIUM_ROUTE_NAME   route to update (default: recovery-api; also matches
#                         "Climate Recovery API" / api.*.pomerium.app)
#   POMERIUM_ROUTE_ID     skip name lookup if set
#   POMERIUM_POLICY_FALLBACK_ACCEPT=1  if Zero rejects header PPL, use accept:true
#
# Usage:
#   cd pomerium && set -a && source .env && set +a && ./setup_policy.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
POLICY_ID_FILE="${SCRIPT_DIR}/.policy_id"
API_BASE="https://console.pomerium.app/api/v0"

if [[ -f "${SCRIPT_DIR}/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "${SCRIPT_DIR}/.env"
  set +a
fi

POMERIUM_ORG_ID="${POMERIUM_ORG_ID:-${POMERIUM_ORGANIZATION_ID:-}}"
POMERIUM_NAMESPACE_ID="${POMERIUM_NAMESPACE_ID:-${POMERIUM_CLUSTER_ID:-}}"
POMERIUM_ROUTE_NAME="${POMERIUM_ROUTE_NAME:-recovery-api}"
POMERIUM_POLICY_FALLBACK_ACCEPT="${POMERIUM_POLICY_FALLBACK_ACCEPT:-1}"

die() { echo "ERROR: $*" >&2; exit 1; }
need() { [[ -n "${!1:-}" ]] || die "$1 is required (set in pomerium/.env or the environment)"; }

need POMERIUM_API_TOKEN
need POMERIUM_ORG_ID

if [[ -z "${POMERIUM_NAMESPACE_ID}" ]]; then
  echo "POMERIUM_NAMESPACE_ID (or POMERIUM_CLUSTER_ID) is not set."
  read -r -p "Enter Pomerium Zero namespace ID: " POMERIUM_NAMESPACE_ID
  [[ -n "${POMERIUM_NAMESPACE_ID}" ]] || die "namespace ID is required"
fi

json_get() {
  local raw="$1"
  local expr="$2"
  python3 -c "import json,sys; d=json.loads(sys.argv[1]); ${expr}" "$raw"
}

api() {
  local method="$1"
  local path="$2"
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

list_unused_deletable_policy_ids() {
  local policies="$1"
  python3 -c '
import json, sys
kill = {
  "test-open",
  "Allow Only on Wednesday",
  "Allow Only Working Hours",
  "Allow Only Verified Email",
  "family-caseworker-access-probe",
}
for p in json.loads(sys.argv[1]):
    name = (p.get("name") or "").strip()
    if name in kill and not (p.get("routes") or []):
        print(p["id"] + "\t" + name)
' "${policies}"
}

free_policy_slot_if_needed() {
  local policies count
  policies="$(api GET "/organizations/${POMERIUM_ORG_ID}/policies?namespaceId=${POMERIUM_NAMESPACE_ID}")"
  count="$(json_get "${policies}" 'print(len(d) if isinstance(d, list) else 0)')"
  if [[ "${count}" -lt 5 ]]; then
    return 0
  fi
  echo "==> Policy quota looks full (${count}). Removing unused 0-route policies..."
  while IFS=$'\t' read -r pid pname; do
    [[ -z "${pid:-}" ]] && continue
    echo "    deleting unused policy: ${pname} (${pid})"
    api DELETE "/organizations/${POMERIUM_ORG_ID}/policies/${pid}" >/dev/null || true
  done < <(list_unused_deletable_policy_ids "${policies}")
}

delete_existing_named_policy() {
  local policies
  policies="$(api GET "/organizations/${POMERIUM_ORG_ID}/policies?namespaceId=${POMERIUM_NAMESPACE_ID}")"
  while read -r pid; do
    [[ -z "${pid}" ]] && continue
    echo "==> Removing existing family-caseworker-access policy ${pid}..."
    api DELETE "/organizations/${POMERIUM_ORG_ID}/policies/${pid}" >/dev/null || true
  done < <(python3 -c '
import json, sys
for p in json.loads(sys.argv[1]):
    if (p.get("name") or "").strip() == "family-caseworker-access":
        print(p["id"])
' "${policies}")
}

create_policy_payload() {
  local mode="$1" # header | accept
  if [[ "${mode}" == "header" ]]; then
    cat <<EOF
{
  "namespaceId": "${POMERIUM_NAMESPACE_ID}",
  "name": "family-caseworker-access",
  "enforced": false,
  "ppl": {
    "allow": {
      "or": [
        {"header": {"X-User-Role": {"is": "caseworker"}}},
        {"header": {"X-User-Role": {"is": "family"}}}
      ]
    }
  },
  "description": "Hackathon header-mode role gate — family and caseworker allowed, everything else denied by default",
  "explanation": "Missing or invalid X-User-Role header",
  "remediation": "Include X-User-Role: family or X-User-Role: caseworker"
}
EOF
  else
    cat <<EOF
{
  "namespaceId": "${POMERIUM_NAMESPACE_ID}",
  "name": "family-caseworker-access",
  "enforced": false,
  "ppl": [
    {
      "allow": {
        "or": [
          {"accept": true}
        ]
      }
    }
  ],
  "description": "Hackathon edge-open (accept) — FastAPI enforces X-User-Role family|caseworker (Zero PPL has no header criterion)",
  "explanation": "Edge allows; upstream role gate denied the request",
  "remediation": "Include X-User-Role: family or X-User-Role: caseworker on the request to FastAPI"
}
EOF
  fi
}

find_route_json() {
  local routes
  routes="$(api GET "/organizations/${POMERIUM_ORG_ID}/routes?namespaceId=${POMERIUM_NAMESPACE_ID}")"
  if [[ -n "${POMERIUM_ROUTE_ID:-}" ]]; then
    json_get "${routes}" "
matches=[r for r in d if r.get('id')=='''${POMERIUM_ROUTE_ID}''']
import json as _j
print(_j.dumps(matches[0]) if matches else '')
"
    return
  fi
  python3 -c '
import json, sys
routes = json.loads(sys.argv[1])
want = (sys.argv[2] or "").strip().lower()
for r in routes:
    if (r.get("name") or "").strip().lower() == want:
        print(json.dumps(r)); raise SystemExit
aliases = {want, "recovery-api", "climate recovery api", "climate-recovery-api"}
for r in routes:
    name = (r.get("name") or "").strip().lower()
    frm = (r.get("from") or "").lower()
    if name in aliases or "recovery" in name or "/api." in frm or frm.startswith("https://api."):
        print(json.dumps(r)); raise SystemExit
print("")
' "${routes}" "${POMERIUM_ROUTE_NAME}"
}

free_policy_slot_if_needed
delete_existing_named_policy
free_policy_slot_if_needed

echo "==> Creating policy family-caseworker-access (header PPL as requested)..."
POLICY_RESP="$(api POST "/organizations/${POMERIUM_ORG_ID}/policies" \
  --data "$(create_policy_payload header)")"
POLICY_ID="$(json_get "${POLICY_RESP}" 'print(d.get("id") or "")' 2>/dev/null || true)"

if [[ -z "${POLICY_ID}" ]]; then
  echo "Header PPL rejected by API (Zero PPL has no 'header' criterion):"
  echo "${POLICY_RESP}" | python3 -m json.tool 2>/dev/null || echo "${POLICY_RESP}"
  if [[ "${POMERIUM_POLICY_FALLBACK_ACCEPT}" == "1" ]]; then
    echo "==> Falling back to accept:true PPL — FastAPI still enforces X-User-Role..."
    free_policy_slot_if_needed
    POLICY_RESP="$(api POST "/organizations/${POMERIUM_ORG_ID}/policies" \
      --data "$(create_policy_payload accept)")"
    POLICY_ID="$(json_get "${POLICY_RESP}" 'print(d.get("id") or "")')"
  fi
fi

[[ -n "${POLICY_ID}" ]] || die "policy create failed: ${POLICY_RESP}"

echo ""
echo "Policy ID: ${POLICY_ID}"
echo "${POLICY_ID}" > "${POLICY_ID_FILE}"
echo "(saved to ${POLICY_ID_FILE} for teardown_policy.sh)"

echo "==> Looking up route (name=${POMERIUM_ROUTE_NAME})..."
ROUTE_JSON="$(find_route_json)"
[[ -n "${ROUTE_JSON}" ]] || die "could not find route '${POMERIUM_ROUTE_NAME}' (set POMERIUM_ROUTE_ID or POMERIUM_ROUTE_NAME)"

ROUTE_ID="$(json_get "${ROUTE_JSON}" 'print(d["id"])')"
ROUTE_FROM="$(json_get "${ROUTE_JSON}" 'print(d["from"])')"
ROUTE_NAME_RESOLVED="$(json_get "${ROUTE_JSON}" 'print(d["name"])')"
echo "    found: ${ROUTE_NAME_RESOLVED} (${ROUTE_ID})"
echo "    from:  ${ROUTE_FROM}"

PUT_BODY="$(python3 -c '
import json, sys
route = json.loads(sys.argv[1])
new_id = sys.argv[2]
body = {
  "name": route["name"],
  "from": route["from"],
  "to": route["to"],
  "namespaceId": route["namespaceId"],
  "policyIds": [new_id],
  "passIdentityHeaders": route.get("passIdentityHeaders", True),
  "showErrorDetails": route.get("showErrorDetails", True),
  "allowWebsockets": route.get("allowWebsockets", False),
  "allowSpdy": route.get("allowSpdy", False),
  "enableGoogleCloudServerlessAuthentication": route.get(
      "enableGoogleCloudServerlessAuthentication", False
  ),
  "preserveHostHeader": route.get("preserveHostHeader", False),
  "tlsSkipVerify": route.get("tlsSkipVerify", False),
  "tlsUpstreamAllowRenegotiation": route.get("tlsUpstreamAllowRenegotiation", False),
}
print(json.dumps(body))
' "${ROUTE_JSON}" "${POLICY_ID}")"

echo "==> Updating route policyIds → [${POLICY_ID}] (replacing prior / test-open policies)..."
UPDATED="$(api PUT "/organizations/${POMERIUM_ORG_ID}/routes/${ROUTE_ID}" --data "${PUT_BODY}")"
UPDATED_FROM="$(json_get "${UPDATED}" 'print(d.get("from") or "")')"
UPDATED_POLICIES="$(json_get "${UPDATED}" 'print(",".join(d.get("policyIds") or []))')"
[[ -n "${UPDATED_FROM}" ]] || die "route update failed: ${UPDATED}"

# Delete leftover temporary test-open if present
TEST_OPEN_ID="$(api GET "/organizations/${POMERIUM_ORG_ID}/policies?namespaceId=${POMERIUM_NAMESPACE_ID}" \
  | python3 -c '
import json, sys
for p in json.load(sys.stdin):
    if (p.get("name") or "").strip() == "test-open":
        print(p["id"])
        break
')"
if [[ -n "${TEST_OPEN_ID}" ]]; then
  echo "==> Deleting temporary test-open policy ${TEST_OPEN_ID}..."
  api DELETE "/organizations/${POMERIUM_ORG_ID}/policies/${TEST_OPEN_ID}" >/dev/null || true
fi

echo ""
echo "=============================================="
echo " SUCCESS"
echo " Policy: family-caseworker-access"
echo " Policy ID: ${POLICY_ID}"
echo " Route:     ${ROUTE_NAME_RESOLVED}"
echo " PolicyIds: ${UPDATED_POLICIES}"
echo " From URL:  ${UPDATED_FROM}"
echo "=============================================="
echo ""
echo "Jayvart base URL: ${UPDATED_FROM}"
echo "Remember: FastAPI still requires X-User-Role: family|caseworker"
