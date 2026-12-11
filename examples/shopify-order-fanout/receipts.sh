# shellcheck shell=bash
# Delivery receipts, shared by run.sh and replay.sh. Sourced, not run: it calls
# the `api` helper of the script that sources it.
#
# A receipt is written a moment after the request is accepted, so asking once
# shows a target with no receipt yet, which reads as "nothing happened", the
# opposite of what these scripts exist to show. Hence one wait, in one place.

# True when every receipt has finished. $1 the receipts document, $2 a receipts
# document read before a replay ("" on a first send), $3 the target ids that
# replay re-sent, space separated.
receipts_settled() {
    RECEIPTS="$1" BASELINE="$2" CHANGED="$3" python3 - <<'PY'
import json
import os

receipts = json.loads(os.environ["RECEIPTS"])["receipts"]
if not receipts:
    raise SystemExit(1)

before = {}
for receipt in json.loads(os.environ.get("BASELINE") or '{"receipts": []}')["receipts"]:
    before[str(receipt.get("targetId", "")).lower()] = (receipt.get("attempt"), receipt.get("updatedAt"))

replayed = {name.lower() for name in os.environ.get("CHANGED", "").split()}
for receipt in receipts:
    # `available: false` is a target with no receipt yet; only delivered and
    # failed are finished.
    if not receipt.get("available") or receipt.get("status") not in ("delivered", "failed"):
        raise SystemExit(1)
    target = str(receipt.get("targetId", "")).lower()
    if target in replayed and before.get(target) == (receipt.get("attempt"), receipt.get("updatedAt")):
        # The receipt the failed delivery wrote is still in place: the replay
        # has not replaced it yet, so it says nothing about the replay.
        raise SystemExit(1)
PY
}

receipts_report() {
    RECEIPTS="$1" python3 - <<'PY'
import json
import os

for receipt in json.loads(os.environ["RECEIPTS"])["receipts"]:
    if not receipt.get("available"):
        print("%s  no receipt yet (%s)" % (receipt.get("targetURL"), receipt.get("reason")))
        continue
    # `attempt` counts from zero, so a delivery that succeeded first time
    # carries 0. The number of attempts made is that value plus one.
    print("%s  %s  attempts=%s" % (
        receipt.get("targetURL"), receipt.get("status"), receipt.get("attempt") + 1))
PY
}

# Polls until receipts_settled, then prints one line per target: URL, status,
# attempts. $1 request id, $2 baseline ("" on a first send), $3 replayed target
# ids, $4 seconds to wait (default 120).
await_receipts() {
    local request_id="$1" baseline="${2:-}" replayed="${3:-}" limit="${4:-120}"
    local deadline=$((SECONDS + limit)) receipts
    while :; do
        receipts="$(api GET "/requests/${request_id}/receipts")"
        if receipts_settled "${receipts}" "${baseline}" "${replayed}"; then
            receipts_report "${receipts}"
            return 0
        fi
        if [ "${SECONDS}" -ge "${deadline}" ]; then
            receipts_report "${receipts}"
            printf 'request %s still has an unfinished delivery after %ss\n' \
                "${request_id}" "${limit}" >&2
            return 1
        fi
        sleep 2
    done
}
