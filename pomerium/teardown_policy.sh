#!/usr/bin/env bash
# Delete the family-caseworker-access policy created by setup_policy.sh.
#
# Required env (from pomerium/.env — never hardcode secrets):
#   POMERIUM_API_TOKEN
#   POMERIUM_ORG_ID
#
# Policy ID resolution (first match wins):
#   1) CLI arg:  ./teardown_policy.sh <policy_id>
#   2) env:      POMERIUM_POLICY_ID
#   3) file:     pomerium/.policy_id  (written by setup_policy.sh)
#   4) lookup:   policy named "family-caseworker-access" in namespace
#
# Usage:
#   cd pomerium && set -a && source .env && set +a && ./teardown_policy.sh
#   ./teardown_policy.sh bXXXX...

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

die() { echo "ERROR: $*" >&2; exit 1; }
need() { [[ -n "${!1:-}" ]] || die "$1 is required (set in pomerium/.env or the environment)"; }

need POMERIUM_API_TOKEN
need POMERIUM_ORG_ID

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

POLICY_ID="${1:-${POMERIUM_POLICY_ID:-}}"
if [[ -z "${POLICY_ID}" && -f "${POLICY_ID_FILE}" ]]; then
  POLICY_ID="$(tr -d '[:space:]' < "${POLICY_ID_FILE}")"
fi

if [[ -z "${POLICY_ID}" ]]; then
  [[ -n "${POMERIUM_NAMESPACE_ID}" ]] || die "need policy ID arg or POMERIUM_NAMESPACE_ID to look up by name"
  echo "==> Looking up policy named family-caseworker-access..."
  POLICY_ID="$(api GET "/organizations/${POMERIUM_ORG_ID}/policies?namespaceId=${POMERIUM_NAMESPACE_ID}" \
    | python3 -c '
import json, sys
for p in json.load(sys.stdin):
    if (p.get("name") or "").strip() == "family-caseworker-access":
        print(p["id"])
        break
')"
fi

[[ -n "${POLICY_ID}" ]] || die "could not resolve policy ID (pass as arg, set POMERIUM_POLICY_ID, or run setup_policy.sh first)"

echo "==> Deleting policy ${POLICY_ID}..."
HTTP_CODE="$(curl -sS -o /tmp/pomerium_teardown_body.json -w "%{http_code}" -X DELETE \
  "${API_BASE}/organizations/${POMERIUM_ORG_ID}/policies/${POLICY_ID}" \
  -H "Authorization: Bearer ${ID_TOKEN}" \
  -H "Accept: application/json")"

if [[ "${HTTP_CODE}" != "200" && "${HTTP_CODE}" != "204" && "${HTTP_CODE}" != "404" ]]; then
  echo "Delete failed (HTTP ${HTTP_CODE}):"
  cat /tmp/pomerium_teardown_body.json
  echo
  exit 1
fi

rm -f "${POLICY_ID_FILE}"
echo "Deleted policy ${POLICY_ID} (HTTP ${HTTP_CODE})."
echo "Note: routes that referenced it may need a new policy attached via setup_policy.sh."
