#!/usr/bin/env bash
# Checks that scan.sh reads gitleaks' log, not only its exit code: gitleaks
# exits 0 when git log fails and only logs an ERR line. Runs scan.sh with
# test/fake-gitleaks.sh in the test history of the gitleaks-action workflow.
set -euo pipefail

HERE=$(dirname "$0")
WORK=$(mktemp -d)
failed=0

# expect_failure <name> <runner temp> <fake exit code> <fake log line>:
# scan.sh must fail as gitleaks failing, with no result.
expect_failure() {
    local out="$WORK/$1.out" code=0
    : > "$out"
    env GITHUB_OUTPUT="$out" RUNNER_TEMP="$2" GITLEAKS="$HERE/fake-gitleaks.sh" FAKE_EXIT="$3" FAKE_LOG="$4" \
        SCAN=range BASE=base PR_BASE= PUSH_BEFORE= DEFAULT_BRANCH= ALLOW_EMPTY=false CONFIG= BASELINE= \
        REPORT_PATH="$WORK/$1.json" bash "$HERE/../scan.sh" > /dev/null 2>&1 || code=$?
    if [ "$code" != 0 ] && ! grep -q '^result=' "$out" && grep -q '^error=gitleaks failed' "$out"; then
        echo "checked $1"
    else
        echo "::error::$1: want a failed scan with no result, got exit $code and: $(tr '\n' ' ' < "$out")"
        failed=1
    fi
}

expect_failure err-and-clean "$WORK" 0 '5:34PM ERR git log failed'
expect_failure err-and-leaks "$WORK" 2 '5:34PM ERR git log failed'
# A log tee cannot write is not a log to trust, even when the file left there
# (read-only, from before) reads clean.
mkdir -p "$WORK/readonly"
echo '5:34PM INF no leaks found' > "$WORK/readonly/gitleaks.log"
chmod 444 "$WORK/readonly/gitleaks.log"
expect_failure tee-failed "$WORK/readonly" 0 '5:34PM INF no leaks found'

exit "$failed"
