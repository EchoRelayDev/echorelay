#!/usr/bin/env bash
# Replays every delivery held for one request and reports what each target did
# with the replay.
#
# Usage: replay.sh <requestId>
#
# Required env:
#   API_HOST, API_TOKEN   management API
set -euo pipefail

: "${API_HOST:?}"; : "${API_TOKEN:?}"
request_id="${1:-}"
if [ -z "${request_id}" ]; then
    printf 'usage: %s <requestId>\n' "$(basename "$0")" >&2
    exit 2
fi
DIR="$(cd "$(dirname "$0")" && pwd)"

# shellcheck source=SCRIPTDIR/../api.sh
. "${DIR}/../api.sh"

# Like api, but a 404 is an answer rather than a failure: it means nothing is
# held for retry for this request, which is the ordinary case. It does not mean
# every delivery settled: a delivery still being retried is not held, and a
# mistyped request id answers 404 too. It prints the body, or nothing at all
# when the answer was 404.
api_unless_absent() {
    local path="$1" reply code
    reply="$(curl -sS -w '\n%{http_code}' "${API_HOST}${path}" \
        -H "Authorization: Bearer ${API_TOKEN}" 2>&1)"
    code="${reply##*$'\n'}"
    reply="${reply%$'\n'*}"
    case "${code}" in
        404) return 0 ;;
        2*) printf '%s\n' "${reply}" ;;
        *)
            printf 'api GET %s failed with HTTP %s\n%s\n' "${path}" "${code}" "${reply}" >&2
            return 1
            ;;
    esac
}

# shellcheck source=SCRIPTDIR/receipts.sh
. "${DIR}/receipts.sh"

held="$(api_unless_absent "/dlq/by-request/${request_id}")"
if [ -z "${held}" ]; then
    echo "nothing is held for retry for request ${request_id}"
    echo "a delivery still being retried is not listed here"
    exit 0
fi

# Read the receipts before replaying. The receipt the failed delivery wrote
# stays in place until the replay overwrites it, so right after a replay it
# still says "failed": the earlier result, not this one.
baseline="$(api GET "/requests/${request_id}/receipts")"

replayed=""
while IFS=$'\t' read -r entry_id target_id failure_code failed_attempts; do
    [ -n "${entry_id}" ] || continue
    printf 'held %s  target %s  %s  after %s attempts\n' \
        "${entry_id}" "${target_id}" "${failure_code}" "${failed_attempts}"
    printf '{}' | api POST "/dlq/${entry_id}/retry" > /dev/null
    replayed="${replayed} ${target_id}"
done < <(printf '%s' "${held}" | python3 -c '
import json
import sys

for entry in json.load(sys.stdin)["entries"]:
    print("\t".join(str(entry.get(field)) for field in ("id", "targetId", "failureCode", "failedAttempts")))
')

await_receipts "${request_id}" "${baseline}" "${replayed}"
