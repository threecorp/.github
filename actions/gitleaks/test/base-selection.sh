#!/usr/bin/env bash
# Checks the order in scan.sh that picks the commit the range starts after when
# the base input is empty: the pull request's base, then the commit before a
# push (not when it is all zeros, as on a new branch), then the default branch.
# It sets the environment action.yml fills from the event; no event is sent. Run it in the
# test history of the gitleaks-action workflow, with HEAD at tag harmless.
set -euo pipefail

SCAN_SH=$(dirname "$0")/../scan.sh
BASE_SHA=$(git rev-parse base)
ZERO=0000000000000000000000000000000000000000
git update-ref refs/remotes/origin/main base # the default branch, as a checkout fetches it
failed=0

# expect <name> <range scan.sh must report> <env assignments...>
expect() {
    local name=$1 want=$2 out code=0
    shift 2
    out=$(env GITHUB_OUTPUT=/dev/null GITLEAKS="$RUNNER_TEMP/gitleaks-bin/gitleaks" SCAN=range \
        BASE= PR_BASE= PUSH_BEFORE= DEFAULT_BRANCH= ALLOW_EMPTY=false CONFIG= BASELINE= \
        REPORT_PATH="$RUNNER_TEMP/base-selection.json" "$@" bash "$SCAN_SH" 2>&1) || code=$?
    if [ "$code" = 0 ] && grep -qF "No secrets in the commits of $want." <<< "$out"; then
        echo "checked $name"
    else
        echo "::error::$name: want the range $want, got:"
        echo "$out" | tail -n 3
        failed=1
    fi
}

expect pull-request "$BASE_SHA..HEAD" PR_BASE="$BASE_SHA" PUSH_BEFORE=harmless DEFAULT_BRANCH=main
expect input-first "harmless~1..HEAD" BASE=harmless~1 PR_BASE=harmless
expect push "$BASE_SHA..HEAD" PUSH_BEFORE="$BASE_SHA" DEFAULT_BRANCH=main
expect new-branch "origin/main..HEAD" PUSH_BEFORE="$ZERO" DEFAULT_BRANCH=main
expect default-branch "origin/main..HEAD" DEFAULT_BRANCH=main

exit "$failed"
