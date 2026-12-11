#!/usr/bin/env bash
# Moves the generate endpoint from provider A to provider B: dry-runs the patch
# against the endpoint as it stands, stages it as a draft, shows what publishing
# would change, then publishes. The app keeps the same request and the same
# reply; only the configuration behind the endpoint moves.
#
# Required env:
#   API_HOST, API_TOKEN    management API (same as setup.sh)
#   PROVIDER_B_URL         provider B's image endpoint URL
#
# Optional env:
#   LINE_KEY   (default: swap-ai-provider)
set -euo pipefail

: "${API_HOST:?}"; : "${API_TOKEN:?}"; : "${PROVIDER_B_URL:?}"
LINE_KEY="${LINE_KEY:-swap-ai-provider}"
ENDPOINT_NAME="generate"
DIR="$(cd "$(dirname "$0")" && pwd)"

# shellcheck source=SCRIPTDIR/../api.sh
. "${DIR}/../api.sh"

# Each answer is read before it is parsed, so a failed call reports itself
# instead of turning into a parser error on an empty response.
ENDPOINTS="$(api GET "/lines/${LINE_KEY}/endpoints")"
ENDPOINT_ID="$(
  printf '%s' "${ENDPOINTS}" | python3 -c '
import json, sys

name = sys.argv[1]
matches = [e for e in json.load(sys.stdin)["endpoints"] if e["name"] == name]
if not matches:
    sys.exit(f"no endpoint named {name} on this line")
print(matches[0]["id"])
' "${ENDPOINT_NAME}"
)"
echo "endpoint ${ENDPOINT_NAME}: ${ENDPOINT_ID}"

# The new target carries a credential id, never a key, so the id is looked up
# by name here instead of being written into the patch.
CREDENTIALS="$(api GET /credentials)"
CREDENTIAL_B_ID="$(
  printf '%s' "${CREDENTIALS}" | python3 -c '
import json, sys

name = sys.argv[1]
matches = [c for c in json.load(sys.stdin)["credentials"] if c["name"] == name]
if not matches:
    sys.exit(f"no credential named {name}; run setup.sh first")
print(matches[0]["id"])
' "${LINE_KEY}-provider-b"
)"
export CREDENTIAL_B_ID

swap_document() {
  python3 "${DIR}/../fill-placeholders.py" "${DIR}/swap-to-b.json" \
      PROVIDER_B_URL_PLACEHOLDER=PROVIDER_B_URL \
      CREDENTIAL_B_PLACEHOLDER=CREDENTIAL_B_ID
}

# Dry-run the patch against the endpoint as it stands, with the same sample
# request and the answer provider B would send. It writes nothing and sends
# nothing, so a mapping that cannot produce the reply shape fails here, while
# the app is still being served by provider A. The answer is printed, and
# check_dry_run stops the script on a mapping the dry run could not evaluate,
# before anything is staged.
swap_document | python3 -c '
import json, sys

patch = json.load(sys.stdin)
patch["sample"] = json.load(open(sys.argv[1]))
patch["answerSample"] = json.load(open(sys.argv[2]))
json.dump(patch, sys.stdout)
' "${DIR}/request.json" "${DIR}/provider-b.answer.json" \
  | api POST "/lines/${LINE_KEY}/endpoints/${ENDPOINT_ID}/dry-run" | check_dry_run

# No draft yet means the revision to build on is 0.
CURRENT_DRAFT="$(api GET "/lines/${LINE_KEY}/draft")"
DRAFT_REVISION="$(
  printf '%s' "${CURRENT_DRAFT}" | python3 -c '
import json, sys

draft = json.load(sys.stdin)["draft"]
print(draft["draftRevision"] if draft else 0)
'
)"

DRAFTED="$(
  swap_document | DRAFT_REVISION="${DRAFT_REVISION}" python3 -c '
import json, os, sys

patch = json.load(sys.stdin)
patch["commitMode"] = "draft"
patch["draftRevision"] = int(os.environ["DRAFT_REVISION"])
json.dump(patch, sys.stdout)
' | api PATCH "/lines/${LINE_KEY}/endpoints/${ENDPOINT_ID}"
)"
printf '%s\n' "${DRAFTED}" | python3 -m json.tool

NEW_DRAFT_REVISION="$(
  printf '%s' "${DRAFTED}" | python3 -c 'import json, sys; print(json.load(sys.stdin)["draft"]["draftRevision"])'
)"

# Staged, not live: the diff prints what this publish changes.
api GET /config/diff | python3 -m json.tool

NEW_DRAFT_REVISION="${NEW_DRAFT_REVISION}" python3 -c '
import json, os
print(json.dumps({"draftRevision": int(os.environ["NEW_DRAFT_REVISION"])}))
' | api POST "/lines/${LINE_KEY}/draft/publish" | python3 -m json.tool
