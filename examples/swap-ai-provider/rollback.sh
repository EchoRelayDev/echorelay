#!/usr/bin/env bash
# Hands requests back to the version the line answered with before the swap.
# Requests go to the newest active version, so this switches that one off: the
# active version before it answers again after a moment. The newer version
# stays published, and the same call with "active": true switches it back on
# and puts its targets in front again. The app keeps the same request and the
# same reply either way.
#
# Required env:
#   API_HOST, API_TOKEN   management API (same as setup.sh)
#
# Optional env:
#   LINE_KEY   (default: swap-ai-provider)
set -euo pipefail

: "${API_HOST:?}"; : "${API_TOKEN:?}"
LINE_KEY="${LINE_KEY:-swap-ai-provider}"
DIR="$(cd "$(dirname "$0")" && pwd)"

# shellcheck source=SCRIPTDIR/../api.sh
. "${DIR}/../api.sh"

# The version list is read before it is parsed, so a failed call reports itself
# instead of turning into a parser error on an empty answer.
VERSIONS="$(api GET "/lines/${LINE_KEY}/versions")"

# The active versions sorted newest first. The newest is the one that answers
# now, and the one after it is the one that answers once the newest is off.
TAB="$(printf '\t')"
SUMMARY="$(
  printf '%s' "${VERSIONS}" | python3 -c '
import json, sys

versions = json.load(sys.stdin)["versions"]
active = sorted(
    (v for v in versions if v.get("active")),
    key=lambda v: v["version"],
    reverse=True,
)
if len(active) < 2:
    sys.exit(
        "no earlier active version to go back to: this line has "
        f"{len(active)} active version(s)"
    )

def names(version):
    found = [b["targetName"] for b in version.get("bindings", [])]
    return ", ".join(found) if found else "none"

off, answering = active[0], active[1]
print("\t".join([
    str(off["version"]), names(off),
    str(answering["version"]), names(answering),
]))
'
)"

IFS="${TAB}" read -r OFF_VERSION OFF_TARGETS ANSWERING_VERSION ANSWERING_TARGETS <<< "${SUMMARY}"
echo "switching version ${OFF_VERSION} off (targets: ${OFF_TARGETS}), version ${ANSWERING_VERSION} answers (targets: ${ANSWERING_TARGETS})"

# No confirmLineOffline here: the request is refused with a 409 if switching the
# newest version off would take the line offline, and that answer says why.
ANSWER="$(printf '{"active": false}' | api POST "/lines/${LINE_KEY}/versions/${OFF_VERSION}/switch")"
printf '%s\n' "${ANSWER}" | python3 -m json.tool
