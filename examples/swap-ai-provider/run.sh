#!/usr/bin/env bash
# The calling app: sends one request to the generate endpoint and prints the
# reply. It knows the request shape and the reply shape, and nothing about what
# answers behind the endpoint.
#
# Required env:
#   PROJECT_SLUG    the project slug; the line serves at
#                   https://{slug}.echorelay.cloud/{lineKey}
#   RELAY_API_KEY   the API key setup.sh printed
#
# Optional env:
#   LINE_KEY      (default: swap-ai-provider)
#   RELAY_DOMAIN  (default: echorelay.cloud)
set -euo pipefail

: "${PROJECT_SLUG:?}"; : "${RELAY_API_KEY:?}"
LINE_KEY="${LINE_KEY:-swap-ai-provider}"
RELAY_DOMAIN="${RELAY_DOMAIN:-echorelay.cloud}"
DIR="$(cd "$(dirname "$0")" && pwd)"

if ! reply="$(curl -sS --fail-with-body -X POST \
      "https://${PROJECT_SLUG}.${RELAY_DOMAIN}/${LINE_KEY}/generate" \
      -H "Authorization: Bearer ${RELAY_API_KEY}" \
      -H "Content-Type: application/json" \
      --data-binary "@${DIR}/request.json")"; then
  echo "request to ${LINE_KEY}/generate failed: ${reply}" >&2
  exit 1
fi

printf '%s\n' "${reply}"
