#!/usr/bin/env bash
# Checks the copy scan.sh hands to the upload: a short name of its own in the
# action's directory, with the report's content, even when the report path is
# longer than one file name may be or ends in a space. Runs scan.sh with
# test/fake-gitleaks.sh in the test history of the gitleaks-action workflow.
set -euo pipefail

HERE=$(dirname "$0")
WORK=$(mktemp -d)
LONG=$(printf 'd%.0s' {1..130})
REPORT="$WORK/$LONG/$LONG/report.json "
mkdir -p "$(dirname "$REPORT")"
out="$WORK/out"
: > "$out"

env GITHUB_OUTPUT="$out" RUNNER_TEMP="$WORK" GITLEAKS="$HERE/fake-gitleaks.sh" FAKE_EXIT=0 FAKE_LOG='5:34PM INF no leaks found' \
    SCAN=range BASE=base PR_BASE= PUSH_BEFORE= DEFAULT_BRANCH= ALLOW_EMPTY=false CONFIG= BASELINE= \
    REPORT_PATH="$REPORT" bash "$HERE/../scan.sh" > /dev/null 2>&1 ||
    { echo "::error::long-path: scan.sh failed: $(tr '\n' ' ' < "$out")"; exit 1; }

upload=$(sed -n 's/^upload=//p' "$out")
if [ "$(dirname "$upload")" = "$WORK/gitleaks-upload" ] && cmp -s "$REPORT" "$upload"; then
    echo "checked long-path"
else
    echo "::error::long-path: want a copy of the report in $WORK/gitleaks-upload, got '$upload'"
    exit 1
fi
