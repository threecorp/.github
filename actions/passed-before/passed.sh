#!/usr/bin/env bash
# The two modes of the action (action.yml). Inputs come from the environment:
# MODE, CONDITIONS, TOKEN. Writes the outputs to $GITHUB_OUTPUT:
#   look    passed=true|false, run-url
#   record  name and record (the file to upload); neither when a value is not known
# Neither fails the job. In `look`, whatever it cannot find out is passed=false, and
# the job then does its work.
set -euo pipefail

output() { printf '%s=%s\n' "$1" "$2" >> "$GITHUB_OUTPUT"; }

# known fails unless there is a condition and each line is name=value with a value.
known() {
    local line found=1
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        [[ "$line" =~ ^[A-Za-z0-9_-]+=.*[^[:space:]] ]] || { echo "Not known: $line"; return 1; }
        found=0
    done <<< "$CONDITIONS"
    return "$found"
}

api() {
    curl -fsS --retry 2 --max-time 20 -H "Authorization: Bearer $TOKEN" -H 'Accept: application/vnd.github+json' \
        "$GITHUB_API_URL/repos/$GITHUB_REPOSITORY/$1"
}

# set_name sets NAME, the artifact's: a hash of the conditions, the job and the
# workflow's file as this run uses it. The file holds the steps and the versions of
# the actions they call, so a run of another version never counts.
set_name() {
    local path blob
    path=${GITHUB_WORKFLOW_REF%@*}
    path=${path#"$GITHUB_REPOSITORY/"}
    blob=$(api "contents/$path?ref=$GITHUB_WORKFLOW_SHA" | jq -r .sha) && [[ "$blob" =~ ^[0-9a-f]{40}$ ]] ||
        { echo "Not known: the version of $path"; return 1; }
    NAME="passed-$GITHUB_JOB-$(printf 'workflow=%s@%s\njob=%s\n%s\n' "$path" "$blob" "$GITHUB_JOB" "$CONDITIONS" | sha256sum | cut -c1-40)"
}

# earlier_run prints the id of the newest run that recorded this name, or nothing.
# Not this run's own record: a re-run is asked for to do the work again. Not a
# fork's: its workflow file is not this repository's.
earlier_run() {
    api "actions/artifacts?per_page=100&name=$1" |
        jq -r --arg name "$1" --arg this "$GITHUB_RUN_ID" '[.artifacts[]
            | select(.name == $name and .expired == false)
            | .workflow_run
            | select(.head_repository_id != null and .head_repository_id == .repository_id)
            | .id | select(tostring != $this)] | max // empty'
}

look() {
    local run
    if known && set_name && run=$(earlier_run "$NAME") && [[ "$run" =~ ^[0-9]+$ ]]; then
        output passed true
        output run-url "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$run"
        echo "Passed before under the same conditions: $GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$run"
    else
        output passed false
        echo "No earlier pass found under these conditions."
    fi
    printf '%s\n' "$CONDITIONS"
}

record() {
    known && set_name || { echo "::warning::A condition is not known, so this pass is not recorded."; return; }
    local file="$RUNNER_TEMP/passed-before.txt"
    printf '%s\n' "$CONDITIONS" > "$file"
    output name "$NAME"
    output record "$file"
}

case "$MODE" in
    look) look ;;
    record) record ;;
    *) echo "::error::mode must be look or record, not '$MODE'"; exit 1 ;;
esac
