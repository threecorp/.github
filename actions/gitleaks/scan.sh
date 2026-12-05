#!/usr/bin/env bash
# Runs gitleaks on the commits of this checkout and writes the action's
# outputs (result, findings, error, and the copy to upload) to $GITHUB_OUTPUT.
#
# Outcomes, kept apart so a scan that did not happen never reads as clean
# (a failure also writes its message to the output `error`):
#   result=clean   gitleaks exited 0 (no secret in the scanned commits)
#   result=leaks   gitleaks exited 2 (secrets found); this script exits 1
#   result=empty   the range has no commit; exits 1 unless ALLOW_EMPTY=true
#   no result      anything else (bad input, git failed, gitleaks failed); exits non-zero
#
# Inputs come from the environment (see action.yml): SCAN, BASE, PR_BASE,
# PUSH_BEFORE, DEFAULT_BRANCH, ALLOW_EMPTY, CONFIG, BASELINE, REPORT_PATH,
# GITLEAKS (the binary).
set -euo pipefail

LEAKS_EXIT=2 # gitleaks' own failures also exit 1, so the leaks get a code of their own
ZERO_SHA=0000000000000000000000000000000000000000

fail() {
    echo "::error::$*"
    output error "$*"
    exit 1
}

# output writes one line to $GITHUB_OUTPUT; a newline in a value (an input
# quoted in an error) would start a line of its own, so it becomes a space.
output() {
    printf '%s=%s\n' "$1" "${2//$'\n'/ }" >> "$GITHUB_OUTPUT"
}

# range_base sets BASE_REF to the commit the range starts after: the input,
# then the pull request's base, then the commit before a push (not on a new
# branch, whose "before" is all zeros), then the default branch.
range_base() {
    local candidate
    for candidate in "$BASE" "$PR_BASE" "$PUSH_BEFORE"; do
        if [ -n "$candidate" ] && [ "$candidate" != "$ZERO_SHA" ]; then
            BASE_REF=$candidate
            return
        fi
    done
    [ -n "$DEFAULT_BRANCH" ] || fail "no base for the range: give the base input"
    BASE_REF="origin/$DEFAULT_BRANCH"
}

# set_range sets RANGE to the `git log` range to scan, or to --all (every
# branch and tag, as gitleaks scans by default) for the full history. A shallow
# clone is refused for both: git lists only the commits it has, so the missing
# ones would go unscanned. A range with no commit stops here: zero commits
# scanned is not clean.
set_range() {
    [ "$(git rev-parse --is-shallow-repository)" = false ] ||
        fail "the checkout is shallow, so some commits are missing; check out with fetch-depth: 0"
    if [ "$SCAN" = all ]; then
        RANGE=--all
        return
    fi
    range_base
    git rev-parse --verify --quiet "$BASE_REF^{commit}" > /dev/null ||
        fail "cannot resolve the base $BASE_REF"
    # Kept in a variable first: inside [ -z "$(...)" ] a failing rev-list would read as empty.
    local commits
    commits=$(git rev-list "$BASE_REF..HEAD") || fail "git rev-list failed on $BASE_REF..HEAD"
    if [ -z "$commits" ]; then
        output result empty
        [ "$ALLOW_EMPTY" = true ] || fail "no commit in $BASE_REF..HEAD, so nothing was scanned (set allow-empty to accept this)"
        echo "No commit in $BASE_REF..HEAD; nothing scanned."
        exit 0
    fi
    RANGE="$BASE_REF..HEAD"
}

# refuse_octopus stops a scan that holds a merge of three or more branches:
# git has no remerge diff for one, so the lines it adds would go unscanned.
refuse_octopus() {
    local octopus
    octopus=$(git rev-list --min-parents=3 "$RANGE") || fail "git rev-list failed looking for octopus merges"
    [ -z "$octopus" ] || fail "an octopus merge is in the scanned commits, which gitleaks cannot scan; merge one branch at a time"
}

# from_trusted <path> <copy> writes <path> as the trusted commit has it to
# <copy>, and fails when that commit has no such file. A path outside the
# checkout is the workflow's own file, not the repository's, and is copied as
# it is.
from_trusted() {
    local path=${1#"$(git rev-parse --show-toplevel)/"}
    if [ "${path:0:1}" = / ]; then
        cp "$path" "$2"
    else
        path=${path#./}
        git cat-file -e "$TRUSTED_REF:$path" 2> /dev/null && git show "$TRUSTED_REF:$path" > "$2"
    fi
}

# extend_path prints the [extend] path of a gitleaks config, if it has one. A
# config that does not parse prints nothing; gitleaks reports it.
extend_path() {
    python3 - "$1" << 'PY'
import sys, tomllib
try:
    config = tomllib.load(open(sys.argv[1], "rb"))
except (OSError, tomllib.TOMLDecodeError):
    sys.exit(0)
print(config.get("extend", {}).get("path", ""))
PY
}

# trusted_settings sets SETTINGS to gitleaks' config, ignore file and baseline,
# read from the commit a range would start after (for the full history too: a
# pull request's HEAD is the commits under scan), and turns off gitleaks:allow
# comments. Read from the checkout, they would be the
# scanned commits' own: a pull request could add an allowlist, an ignore entry
# or a comment for the secret it adds. gitleaks scans the git directory, not
# the checkout, because it always reads the .gitleaksignore of the directory
# it scans (cmd/root.go in 8.30.1), whatever --gitleaks-ignore-path says.
trusted_settings() {
    local dir="$RUNNER_TEMP/gitleaks-trusted"
    if [ "$SCAN" = all ]; then
        range_base
        git rev-parse --verify --quiet "$BASE_REF^{commit}" > /dev/null ||
            fail "cannot resolve the base $BASE_REF, whose config the full-history scan reads; give the base input"
    fi
    TRUSTED_REF=$BASE_REF
    mkdir -p "$dir"
    SETTINGS=(--ignore-gitleaks-allow --gitleaks-ignore-path "$dir/.gitleaksignore")
    from_trusted .gitleaksignore "$dir/.gitleaksignore" || : > "$dir/.gitleaksignore"
    if from_trusted "${CONFIG:-.gitleaks.toml}" "$dir/gitleaks.toml"; then
        SETTINGS+=(--config "$dir/gitleaks.toml")
        # gitleaks opens an extended config at run time, from the checkout.
        command -v python3 > /dev/null || fail "python3 is needed to read the config"
        [ -z "$(extend_path "$dir/gitleaks.toml")" ] ||
            fail "the config extends another file, which gitleaks would read from the checkout; put its rules in one file"
    elif [ -n "$CONFIG" ]; then
        fail "the config $CONFIG is not in $TRUSTED_REF, the commit the scan trusts"
    fi
    if [ -n "$BASELINE" ]; then
        from_trusted "$BASELINE" "$dir/baseline.json" ||
            fail "the baseline $BASELINE is not in $TRUSTED_REF, the commit the scan trusts"
        SETTINGS+=(--baseline-path "$dir/baseline.json")
    fi
}

# run_gitleaks sets CODE to gitleaks' exit code. It scans with the remerge
# diff, so a line written while resolving a merge conflict is scanned too (git
# log shows no patch for a merge by default). A log with an ERR line, or one
# tee could not finish, counts as gitleaks failing: gitleaks exits 0 when
# git log fails and only logs the error.
run_gitleaks() {
    local log="$RUNNER_TEMP/gitleaks.log" tee_code err_line
    local args=(git "$(git rev-parse --absolute-git-dir)" --log-opts="--diff-merges=remerge $RANGE" --redact --no-banner --no-color --verbose
        --exit-code "$LEAKS_EXIT" --report-format json --report-path "$REPORT_PATH" "${SETTINGS[@]}")
    set +e
    "$GITLEAKS" "${args[@]}" 2>&1 | tee "$log"
    CODE=${PIPESTATUS[0]} tee_code=${PIPESTATUS[1]}
    grep -q ' ERR ' "$log"
    err_line=$? # 0 = an ERR line, 1 = none, 2 = the log could not be read
    set -e
    if [ "$err_line" != 1 ] || [ "$tee_code" != 0 ]; then
        echo "gitleaks wrote an ERR line or its log is incomplete (exit $CODE), so the scan may be partial."
        CODE=1
    fi
}

# count_findings checks that this run's report is one JSON array and writes
# its length. Only then is the report copied for upload, into a directory of
# this action's own under a short hex name: the upload reads its path as a
# pattern and trims it, so it never sees the caller's path.
count_findings() {
    [ -s "$REPORT_PATH" ] || return 0
    local count slug upload
    count=$(jq -se 'if length == 1 and (.[0] | type) == "array" then .[0] | length else error("not one array") end' "$REPORT_PATH") ||
        fail "the report $REPORT_PATH is not a JSON array"
    output findings "$count"
    # Two calls in one job need two artifact names; a hash of the report path
    # tells them apart and stays short however long the path is.
    slug=$(printf '%s' "$REPORT_PATH" | sha256sum | cut -c1-12)
    upload="$RUNNER_TEMP/gitleaks-upload/$slug.json"
    { mkdir -p "$RUNNER_TEMP/gitleaks-upload" && cp "$REPORT_PATH" "$upload"; } ||
        fail "could not copy the report to $upload for upload"
    output slug "$slug"
    output upload "$upload"
}

main() {
    case "$SCAN" in
        range | all) ;;
        *) fail "scan must be range or all, not '$SCAN'" ;;
    esac
    # "-" is gitleaks' stdout; a newline or a glob character has no place in a file path.
    case "$REPORT_PATH" in
        *[$'\n'*?[]* | '' | -) fail "report-path must be one file path without newlines or the characters * ? [" ;;
    esac
    set_range
    refuse_octopus
    trusted_settings
    # A report left by an earlier run must not count as this run's.
    rm -f "$REPORT_PATH"
    run_gitleaks
    count_findings
    case "$CODE" in
        0) output result clean; echo "No secrets in the commits of $RANGE." ;;
        "$LEAKS_EXIT") output result leaks; fail "secrets found (values redacted above and in the report); rotate them, then remove them from the history" ;;
        *) fail "gitleaks failed (exit $CODE); the commits were not scanned, which is not clean" ;;
    esac
}

main
