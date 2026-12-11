#!/usr/bin/env bash
# Creates the line, the signing-secret credential the sender's signature is
# checked against, one bearer credential per target, then the endpoint in
# endpoint.json, dry-run against order-paid.json first, so a mapping that
# ships the wrong shape fails here rather than on a real order.
#
# No API key is minted: a signed request is authenticated by its signature
# alone, so the endpoint refuses anything not signed with this secret.
#
# Required env:
#   API_HOST                management API host, e.g. https://api.echorelay.dev
#   API_TOKEN               project management token (er_mcp_...) with the
#                           read and config scopes; an account token is refused
#   SHOPIFY_WEBHOOK_SECRET  the signing secret from the Shopify webhook settings
#   ACCOUNTING_URL          the accounting system's endpoint
#   ACCOUNTING_API_KEY      its bearer token
#   FULFILMENT_URL          the fulfilment partner's address
#   FULFILMENT_API_KEY      its bearer token
#
# Optional env:
#   LINE_KEY   (default: shopify-orders)
set -euo pipefail

: "${API_HOST:?}"; : "${API_TOKEN:?}"; : "${SHOPIFY_WEBHOOK_SECRET:?}"
: "${ACCOUNTING_URL:?}"; : "${ACCOUNTING_API_KEY:?}"
: "${FULFILMENT_URL:?}"; : "${FULFILMENT_API_KEY:?}"
LINE_KEY="${LINE_KEY:-shopify-orders}"
DIR="$(cd "$(dirname "$0")" && pwd)"

# shellcheck source=SCRIPTDIR/../api.sh
. "${DIR}/../api.sh"

# destinationHost is a host alone, with no scheme, port or path, and it is
# fixed when the credential is created, so it comes from the URL instead of
# being typed a second time.
host_of() {
    TARGET_URL="$1" python3 -c '
import os, urllib.parse

print(urllib.parse.urlsplit(os.environ["TARGET_URL"]).hostname or "")
'
}

# The id of the credential created from the body on stdin. A call the API
# refused has already said what it refused, so an unreadable reply adds one
# plain line rather than a traceback.
created_credential_id() {
    python3 -c '
import json, sys

try:
    print(json.load(sys.stdin)["credential"]["id"])
except (ValueError, KeyError):
    sys.exit("the /credentials reply held no credential id")
'
}

# $1 credential name, $2 target URL, $3 the target's bearer token.
create_target_credential() {
    local name="$1" url="$2" token="$3" host
    host="$(host_of "${url}")"
    if [ -z "${host}" ]; then
        printf 'cannot read a host out of %s\n' "${url}" >&2
        return 1
    fi
    CREDENTIAL_NAME="${name}" DESTINATION_HOST="${host}" BEARER_TOKEN="${token}" python3 -c '
import json, os

print(json.dumps({
    "name": os.environ["CREDENTIAL_NAME"],
    "destinationHost": os.environ["DESTINATION_HOST"],
    "auth": {"type": "bearer", "token": os.environ["BEARER_TOKEN"]},
}))
' | api POST /credentials | created_credential_id
}

LINE_KEY="${LINE_KEY}" python3 -c '
import json, os

print(json.dumps({"name": "Shopify orders-paid fan-out", "lineKey": os.environ["LINE_KEY"]}))
' | api POST /lines
echo

# The secret is read from the environment inside python3 and travels to curl on
# stdin: never a command-line argument, never a file.
signing_id="$(
    SHOPIFY_WEBHOOK_SECRET="${SHOPIFY_WEBHOOK_SECRET}" python3 -c '
import json, os

print(json.dumps({
    "name": "shopify-webhook-secret",
    "auth": {"type": "signingSecret", "secret": os.environ["SHOPIFY_WEBHOOK_SECRET"]},
}))
' | api POST /credentials | created_credential_id
)"
echo "signing-secret credential ${signing_id}"

accounting_id="$(create_target_credential accounting-orders "${ACCOUNTING_URL}" "${ACCOUNTING_API_KEY}")"
fulfilment_id="$(create_target_credential fulfilment-partner "${FULFILMENT_URL}" "${FULFILMENT_API_KEY}")"
echo "target credentials ${accounting_id} ${fulfilment_id}"

# Piped through the shell, never written to disk: a copy of a credential id in a
# temporary file outlives the run that made it.
document="$(
    SENDER_SIGNATURE_CREDENTIAL_ID="${signing_id}" \
    ACCOUNTING_CREDENTIAL_ID="${accounting_id}" \
    FULFILMENT_CREDENTIAL_ID="${fulfilment_id}" \
    python3 "${DIR}/../fill-placeholders.py" "${DIR}/endpoint.json" \
        SENDER_SIGNATURE_CREDENTIAL_ID_PLACEHOLDER=SENDER_SIGNATURE_CREDENTIAL_ID \
        ACCOUNTING_CREDENTIAL_ID_PLACEHOLDER=ACCOUNTING_CREDENTIAL_ID \
        FULFILMENT_CREDENTIAL_ID_PLACEHOLDER=FULFILMENT_CREDENTIAL_ID \
        ACCOUNTING_URL_PLACEHOLDER=ACCOUNTING_URL \
        FULFILMENT_URL_PLACEHOLDER=FULFILMENT_URL
)"

# The dry-run is the reason a sample is worth keeping in the example: it prints
# the body each target would receive, so a mapping that drops a line item or
# sends a null street shows up before Shopify sends a real order. It writes
# nothing and sends nothing. check_dry_run then stops the script on a mapping
# the dry run could not evaluate, before the endpoint is created.
dry_run="$(
    printf '%s' "${document}" | python3 -c '
import json, sys

document = json.load(sys.stdin)
with open(sys.argv[1], encoding="utf-8") as handle:
    document["sample"] = json.load(handle)
print(json.dumps(document))
' "${DIR}/order-paid.json" | api POST "/lines/${LINE_KEY}/endpoints/dry-run"
)"
printf '%s\n' "${dry_run}" | check_dry_run

printf '%s' "${document}" | api POST "/lines/${LINE_KEY}/endpoints"
echo
