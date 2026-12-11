#!/usr/bin/env bash
# Signs order-paid.json the way Shopify signs a webhook and sends it to the
# orders-paid endpoint setup.sh created, then reports what each target did with
# it. The first send carries a wrong signature: that 401 is the check that
# stands in for an API key, so it is shown rather than assumed.
#
# Required env:
#   API_HOST, API_TOKEN     management API (read here only for receipts)
#   PROJECT_SLUG            the project slug; the line serves at
#                           https://{slug}.echorelay.cloud/{lineKey}
#   SHOPIFY_WEBHOOK_SECRET  the same secret setup.sh stored as a credential
#
# Optional env:
#   LINE_KEY      (default: shopify-orders)
#   RELAY_DOMAIN  (default: echorelay.cloud)
set -euo pipefail

: "${API_HOST:?}"; : "${API_TOKEN:?}"; : "${PROJECT_SLUG:?}"; : "${SHOPIFY_WEBHOOK_SECRET:?}"
LINE_KEY="${LINE_KEY:-shopify-orders}"
RELAY_DOMAIN="${RELAY_DOMAIN:-echorelay.cloud}"
DIR="$(cd "$(dirname "$0")" && pwd)"
ORDER="${DIR}/order-paid.json"
BASE="https://${PROJECT_SLUG}.${RELAY_DOMAIN}/${LINE_KEY}"

# shellcheck source=SCRIPTDIR/../api.sh
. "${DIR}/../api.sh"

# shellcheck source=SCRIPTDIR/receipts.sh
. "${DIR}/receipts.sh"

# Shopify's signature: base64 of the HMAC-SHA256 over the exact bytes it sent.
# The key is read inside python3 because openssl's -hmac flag would put the
# secret in the process list, where any local user can read it.
sign_body() {
    python3 - "$1" <<'PY'
import base64
import hashlib
import hmac
import os
import sys

with open(sys.argv[1], "rb") as handle:
    body = handle.read()
key = os.environ["SHOPIFY_WEBHOOK_SECRET"].encode()
print(base64.b64encode(hmac.new(key, body, hashlib.sha256).digest()).decode())
PY
}

# A signature that cannot match: the same body signed with a key that is not
# the secret. A 200 here would mean the endpoint takes orders from anyone who
# finds its address, so only the status code is read and the body is dropped.
wrong_code="$(curl -sS -o /dev/null -w '%{http_code}' -X POST "${BASE}/orders-paid" \
    -H "Content-Type: application/json" \
    -H "X-Shopify-Topic: orders/paid" \
    -H "X-Shopify-Hmac-Sha256: $(SHOPIFY_WEBHOOK_SECRET=not-the-webhook-secret sign_body "${ORDER}")" \
    --data-binary "@${ORDER}")"
echo "wrong signature: HTTP ${wrong_code}"
if [ "${wrong_code}" != "401" ]; then
    printf 'expected 401 for a wrong signature, got %s\n' "${wrong_code}" >&2
    exit 1
fi

# --data-binary @file, never -d: -d strips the newlines, and the signature
# covers the body byte for byte. No Authorization header: the signature is what
# authenticates this request.
if ! reply="$(curl -sS --fail-with-body -X POST "${BASE}/orders-paid" \
    -H "Content-Type: application/json" \
    -H "X-Shopify-Topic: orders/paid" \
    -H "X-Shopify-Hmac-Sha256: $(sign_body "${ORDER}")" \
    --data-binary "@${ORDER}" 2>&1)"; then
    printf 'the endpoint refused the signed request\n%s\n' "${reply}" >&2
    exit 1
fi
request_id="$(printf '%s' "${reply}" \
    | python3 -c 'import json, sys; print(json.load(sys.stdin)["requestId"])')"
echo "signed request accepted: requestId ${request_id}"

# Both targets are async: the request is answered before either delivery has
# happened, so the receipts are the only place the outcome is written.
await_receipts "${request_id}"
