#!/usr/bin/env bash
# Creates the line, one credential per image provider, the generate endpoint
# pointed at provider A, and the API key the calling app sends.
#
# Required env:
#   API_HOST            management API host, e.g. https://api.echorelay.dev
#   API_TOKEN           project management token (er_mcp_...) with the read and
#                       config scopes; an account token is refused
#   PROVIDER_A_URL      provider A's image endpoint URL
#   PROVIDER_A_API_KEY  provider A's API key
#   PROVIDER_B_URL      provider B's image endpoint URL
#   PROVIDER_B_API_KEY  provider B's API key
#
# Optional env:
#   LINE_KEY   (default: swap-ai-provider)
set -euo pipefail

: "${API_HOST:?}"; : "${API_TOKEN:?}"
: "${PROVIDER_A_URL:?}"; : "${PROVIDER_A_API_KEY:?}"
: "${PROVIDER_B_URL:?}"; : "${PROVIDER_B_API_KEY:?}"
LINE_KEY="${LINE_KEY:-swap-ai-provider}"
DIR="$(cd "$(dirname "$0")" && pwd)"
export LINE_KEY

# shellcheck source=SCRIPTDIR/../api.sh
. "${DIR}/../api.sh"

# The credential is pinned to one host when it is created and can never be
# moved, so the host is derived from the provider URL rather than typed a
# second time. The key is named, not passed: an argument is world-readable in
# `ps`, an environment variable is not.
create_bearer_credential() {
  local name="$1" url="$2" key_var="$3"
  CREDENTIAL_NAME="${name}" TARGET_URL="${url}" TARGET_KEY_VAR="${key_var}" python3 -c '
import json, os, urllib.parse

print(json.dumps({
    "name": os.environ["CREDENTIAL_NAME"],
    "destinationHost": urllib.parse.urlsplit(os.environ["TARGET_URL"]).hostname,
    "auth": {"type": "bearer", "token": os.environ[os.environ["TARGET_KEY_VAR"]]},
}))
' | api POST /credentials
}

credential_id() {
  python3 -c 'import json, sys; print(json.load(sys.stdin)["credential"]["id"])'
}

python3 -c '
import json, os
print(json.dumps({"name": "Swap AI provider example", "lineKey": os.environ["LINE_KEY"]}))
' | api POST /lines | python3 -m json.tool

# One credential per provider. swap.sh looks provider B's up by name, so the
# names are fixed here rather than left to the reader. Each answer is read
# before it is parsed, so a failed call reports itself instead of turning into
# a parser error on an empty response.
CREDENTIAL_A_ANSWER="$(create_bearer_credential "${LINE_KEY}-provider-a" "${PROVIDER_A_URL}" PROVIDER_A_API_KEY)"
CREDENTIAL_A_ID="$(printf '%s' "${CREDENTIAL_A_ANSWER}" | credential_id)"
CREDENTIAL_B_ANSWER="$(create_bearer_credential "${LINE_KEY}-provider-b" "${PROVIDER_B_URL}" PROVIDER_B_API_KEY)"
CREDENTIAL_B_ID="$(printf '%s' "${CREDENTIAL_B_ANSWER}" | credential_id)"
export CREDENTIAL_A_ID
echo "credential ${LINE_KEY}-provider-a: ${CREDENTIAL_A_ID}"
echo "credential ${LINE_KEY}-provider-b: ${CREDENTIAL_B_ID}"

# Filled and piped, never written out: the document carries your provider URL
# and the credential id, and a copy in a temporary directory outlives the run.
endpoint_document() {
  python3 "${DIR}/../fill-placeholders.py" "${DIR}/endpoint.json" \
      PROVIDER_A_URL_PLACEHOLDER=PROVIDER_A_URL \
      CREDENTIAL_A_PLACEHOLDER=CREDENTIAL_A_ID
}

# Dry-run before creating: it evaluates both mappings against the sample
# request and the sample answer and writes nothing, so a mapping that cannot
# produce the reply shape fails here instead of on the app's first call. The
# answer is printed, and check_dry_run stops the script on a mapping the dry
# run could not evaluate, before the endpoint is created.
endpoint_document | python3 -c '
import json, sys

document = json.load(sys.stdin)
document["sample"] = json.load(open(sys.argv[1]))
document["answerSample"] = json.load(open(sys.argv[2]))
json.dump(document, sys.stdout)
' "${DIR}/request.json" "${DIR}/provider-a.answer.json" \
  | api POST "/lines/${LINE_KEY}/endpoints/dry-run" | check_dry_run

endpoint_document | api POST "/lines/${LINE_KEY}/endpoints" | python3 -m json.tool

# The plaintext is in this answer and nowhere else afterwards.
python3 -c '
import json, os
print(json.dumps({"name": os.environ["LINE_KEY"] + "-app", "mode": "live"}))
' | api POST /keys | python3 -m json.tool

echo "run.sh needs that plaintext as RELAY_API_KEY, plus PROJECT_SLUG."
