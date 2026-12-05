#!/usr/bin/env bash
# Checks each call the gitleaks-action workflow made against what it should
# have done. Reads OUTCOMES (the steps context as JSON), the reports in
# $REPORTS and the planted secrets in $RUNNER_TEMP/planted.
set -euo pipefail

# <call> <outcome> <result> <report> <error>, where the report is
#   stale       untouched: the call scanned nothing, so it must not replace it
#   leaks-none  this run's empty JSON array, uploaded
#   leaks       this run's findings, uploaded, holding no planted secret
#   gone        removed before gitleaks failed: no report, nothing uploaded
# and the error output starts with the given words (- for none: no-digest
# fails in the install step, before the scan can write one).
EXPECTED="
clean         success clean leaks-none -
empty-allowed success empty stale      -
empty         failure empty stale      no commit in
bad-mode      failure -     stale      scan must be range or all
bad-base      failure -     stale      cannot resolve the base
no-digest     failure -     stale      -
bad-config    failure -     gone       gitleaks failed
leaks         failure leaks leaks      secrets found
suppressed    failure leaks leaks      secrets found
inline-allow  failure leaks leaks      secrets found
extends       failure -     gone       gitleaks failed
all           failure leaks leaks      secrets found
merge         failure leaks leaks      secrets found
octopus       failure -     stale      an octopus merge
"

failed=0
problem() {
    echo "::error::$1: $2"
    failed=1
}

# field <call> <jq path under the step> prints that value, or '' when unset.
field() {
    jq -r --arg id "$1" ".[\$id]$2 // \"\"" <<< "$OUTCOMES"
}

check_report() {
    local call=$1 want=$2 report="$REPORTS/$1.json" artifact findings
    artifact=$(field "$call" '.outputs["artifact-id"]')
    findings=$(field "$call" .outputs.findings)
    case "$want" in
        stale)
            [ "$(cat "$report")" = '[{"stale":true}]' ] || problem "$call" "replaced the earlier report without scanning"
            [ -z "$artifact" ] || problem "$call" "uploaded a report it did not write" ;;
        gone)
            [ ! -e "$report" ] || problem "$call" "left a report behind"
            [ -z "$artifact" ] || problem "$call" "uploaded a report" ;;
        leaks-none)
            [ "$(jq -c . "$report")" = '[]' ] || problem "$call" "report is not a new empty array"
            [ "$findings" = 0 ] || problem "$call" "findings=$findings, want 0"
            [ -n "$artifact" ] || problem "$call" "uploaded no report" ;;
        leaks)
            # In this order, so an empty report cannot pass the redaction check.
            [ -s "$report" ] || problem "$call" "wrote no report"
            [ "${findings:-0}" -ge 1 ] || problem "$call" "findings=$findings, want at least 1"
            if grep -qFf "$RUNNER_TEMP/planted" "$report"; then problem "$call" "report shows a planted secret"; fi
            [ -n "$artifact" ] || problem "$call" "uploaded no report" ;;
    esac
}

while read -r call outcome result report error; do
    [ -n "$call" ] || continue
    [ "$result" != - ] || result=""
    [ "$error" != - ] || error=""
    got_outcome=$(field "$call" .outcome)
    got_result=$(field "$call" .outputs.result)
    got_error=$(field "$call" .outputs.error)
    [ "$got_outcome" = "$outcome" ] || problem "$call" "outcome=$got_outcome, want $outcome"
    [ "$got_result" = "$result" ] || problem "$call" "result=$got_result, want ${result:-none}"
    if [ -z "$error" ]; then
        [ -z "$got_error" ] || problem "$call" "error=$got_error, want none"
    elif [ "${got_error#"$error"}" = "$got_error" ]; then
        problem "$call" "error=$got_error, want it to start with: $error"
    fi
    check_report "$call" "$report"
    echo "checked $call"
done <<< "$EXPECTED"

# The merge's secret must be found in the merge commit itself, where the
# conflict was resolved, not in a commit of either side. gitleaks 8.30.1 names
# a file of a remerge diff with the diff's "b/" prefix.
merge_sha=$(cat "$RUNNER_TEMP/merge-sha")
jq -e --arg sha "$merge_sha" 'any(.[]; .Commit == $sha and (.File == "c.txt" or .File == "b/c.txt"))' \
    "$REPORTS/merge.json" > /dev/null ||
    problem merge "no finding in c.txt of the merge commit $merge_sha"

# The full history reaches main's id_rsa, though HEAD is elsewhere; another
# branch's key alone would not show it.
jq -e 'any(.[]; .File == "id_rsa")' "$REPORTS/all.json" > /dev/null ||
    problem all "no finding in id_rsa, the key on main"

exit "$failed"
