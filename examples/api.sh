# shellcheck shell=bash
# Shared by the example scripts: one management API call, and the check that
# stops a script when its dry run found a mapping it cannot evaluate.
#
# Sourced, not run. It reads API_HOST and API_TOKEN from the script that
# sources it, and nothing at load time.

# The reply on stdout, or the reply body on stderr with a non-zero exit.
# --fail-with-body keeps that body, which is the only thing that says why a
# call was refused. The JSON body comes from stdin, and only for anything but
# GET: a GET reads no stdin, so a call with nothing to send cannot hang on a
# terminal. The body travels to curl on stdin rather than in an argument,
# because a credential body holds a secret and an argument sits in the
# process list.
api() {
    local method="$1" path="$2" body="" reply
    if [ "${method}" != "GET" ]; then
        body="$(cat)"
    fi
    local -a args=(-sS --fail-with-body -X "${method}" "${API_HOST}${path}"
                   -H "Authorization: Bearer ${API_TOKEN}")
    if [ -n "${body}" ]; then
        args+=(-H "Content-Type: application/json" --data-binary @-)
    fi
    if ! reply="$(printf '%s' "${body}" | curl "${args[@]}" 2>&1)"; then
        printf 'api %s %s failed\n%s\n' "${method}" "${path}" "${reply}" >&2
        return 1
    fi
    printf '%s\n' "${reply}"
}

# The dry-run answer on stdin, printed as it is, then a non-zero exit unless
# every target came back with an evaluated outgoing mapping and, where the
# target carries one, an evaluated answer mapping. A dry run answers HTTP 200
# and "ok": true even when a mapping failed on the sample, so the verdict is
# per target and has to be read: status "evaluated" is the only one that says
# the mapping produced a body. "evaluation_failed", "vet_failed", "refused"
# and "unavailable" all mean the publish that follows would ship a mapping
# nobody has seen work. Call this before anything is created or staged.
check_dry_run() {
    python3 -c '
import json
import sys

answer = json.load(sys.stdin)
print(json.dumps(answer, indent=2))


def reason(evaluation):
    parts = []
    for error in evaluation.get("errors") or []:
        fields = [
            str(error[field]) for field in ("nodeId", "kind", "detail")
            if error.get(field)
        ]
        parts.append(" ".join(fields) if fields else "no detail")
    return "; ".join(parts) or evaluation.get("detail") or "no detail"


failures = []
for target in (answer.get("resolved") or {}).get("targets") or []:
    name = target.get("name") or "unnamed"
    for mapping, required in (("outgoingMapping", True), ("answerMapping", False)):
        evaluation = target.get(mapping + "Evaluation")
        if not isinstance(evaluation, dict):
            if required:
                failures.append(
                    "target %s: %s status absent: the answer held no evaluation "
                    "for it" % (name, mapping)
                )
            continue
        status = evaluation.get("status")
        if status == "evaluated":
            continue
        failures.append(
            "target %s: %s status %s: %s"
            % (name, mapping, status, reason(evaluation))
        )

if failures:
    sys.exit("\n".join(
        ["the dry run reported a mapping it could not evaluate:"]
        + failures
        + ["the endpoint was not published"]
    ))
'
}
