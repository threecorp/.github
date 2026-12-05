#!/usr/bin/env bash
# Checks each call the gitleaks-action workflow made against what it should
# have done. Reads OUTCOMES (the steps context as JSON), the reports in
# $REPORTS and the planted secrets in $RUNNER_TEMP/planted.
set -euo pipefail

# <call> <outcome> <result> <report>, where the report is
#   stale   untouched: the call scanned nothing, so it must not replace it
#   clean   this run's empty JSON array, uploaded
#   leaks   this run's findings, uploaded, holding no planted secret
#   gone    removed before gitleaks failed: no report, nothing uploaded
EXPECTED="
clean         success clean leaks-none
empty-allowed success empty stale
empty         failure empty stale
bad-mode      failure -     stale
bad-base      failure -     stale
no-digest     failure -     stale
bad-config    failure -     gone
leaks         failure leaks leaks
all           failure leaks leaks
merge         failure leaks leaks
octopus       failure -     stale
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

while read -r call outcome result report; do
    [ -n "$call" ] || continue
    [ "$result" != - ] || result=""
    got_outcome=$(field "$call" .outcome)
    got_result=$(field "$call" .outputs.result)
    [ "$got_outcome" = "$outcome" ] || problem "$call" "outcome=$got_outcome, want $outcome"
    [ "$got_result" = "$result" ] || problem "$call" "result=$got_result, want ${result:-none}"
    check_report "$call" "$report"
    echo "checked $call"
done <<< "$EXPECTED"

exit "$failed"
