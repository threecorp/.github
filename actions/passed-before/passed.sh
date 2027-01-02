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
        # Values never reach the log: a line could be read as a workflow command.
        [[ "$line" =~ ^[A-Za-z0-9_-]+=.*[^[:space:]] ]] || { echo "Not known: a condition without a value"; return 1; }
        found=0
    done <<< "$CONDITIONS"
    return "$found"
}

api() {
    curl -fsS --retry 2 --max-time 20 -H "Authorization: Bearer $TOKEN" -H 'Accept: application/vnd.github+json' \
        "$GITHUB_API_URL/repos/$GITHUB_REPOSITORY/$1"
}

# set_name sets path and blob, the workflow's file and its version as this run uses it,
# and NAME, the artifact's: a hash of the conditions, the job and that file. The file
# holds the steps and the versions of the actions they call, so a run of another version
# never counts.
set_name() {
    path=${GITHUB_WORKFLOW_REF%%@refs/*} # a branch name can hold an @ of its own
    path=${path#"$GITHUB_REPOSITORY/"}
    blob=$(api "contents/$path?ref=$GITHUB_WORKFLOW_SHA" | jq -r .sha) && [[ "$blob" =~ ^[0-9a-f]{40}$ ]] ||
        { echo "Not known: the version of $path"; return 1; }
    NAME="passed-$GITHUB_JOB-$(printf 'workflow=%s@%s\njob=%s\n%s\n' "$path" "$blob" "$GITHUB_JOB" "$CONDITIONS" | sha256sum | cut -c1-40)"
}

# own_repository fails for a pull request from a fork (or from a deleted one).
own_repository() {
    jq -e '.pull_request == null or (.pull_request.head.repo.id != null
        and .pull_request.head.repo.id == .repository.id)' "$GITHUB_EVENT_PATH" > /dev/null ||
        { echo "A pull request from a fork always does its work."; return 1; }
}

# recorded prints the runs that recorded this name, newest first, five at most, each as
# <run id>,<when the record was made>. Not this run's own record: a re-run is asked for
# to do the work again. Not a fork's: its workflow file is not this repository's.
recorded() {
    api "actions/artifacts?per_page=100&name=$NAME" |
        jq -r --arg name "$NAME" --arg this "$GITHUB_RUN_ID" '[.artifacts[]
            | select(.name == $name and .expired == false)
            | select(.workflow_run | .head_repository_id != null and .head_repository_id == .repository_id)
            | select(.workflow_run.id | tostring != $this)]
            | sort_by(.workflow_run.id) | reverse | .[:5][] | "\(.workflow_run.id),\(.created_at)"'
}

# earlier_run sets RUN, the newest of them that ended as a success and is a run of
# this workflow. The record alone is not enough: it is uploaded before the job ends,
# and a later step, the clean-up of an action included, can still fail the job. A record
# older than the run's last attempt is of an attempt that did not succeed. The branch the
# run was of must hold the same workflow file: one with another file could write any name.
earlier_run() {
    local runs one id head
    runs=$(recorded) || return 1
    for one in $runs; do
        id=${one%%,*}
        head=$(api "actions/runs/$id" | jq -er --arg path "$path" --arg made "${one#*,}" '
            def time: type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$");
            select(.status == "completed" and .conclusion == "success" and .path == $path)
            | select((.run_started_at | time) and ($made | time) and .run_started_at <= $made)
            | .head_sha | strings') || continue
        [ "$(api "contents/$path?ref=$head" | jq -r .sha)" = "$blob" ] || continue
        RUN=$id
        return 0
    done
    return 1
}

look() {
    if own_repository && known && set_name && earlier_run; then
        output passed true
        output run-url "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$RUN"
        echo "Passed before under the same conditions: $GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$RUN"
    else
        output passed false
        echo "No earlier pass found under these conditions."
    fi
}

record() {
    known && set_name || { echo "::warning::A condition is not known, so this pass is not recorded."; return; }
    local file="$RUNNER_TEMP/passed-before.txt"
    printf '%s\n' "$NAME" > "$file" # the name says it all; the values stay out of the artifact
    output name "$NAME"
    output record "$file"
}

case "$MODE" in
    look) look ;;
    record) record ;;
    *) echo "::error::mode must be look or record, not '$MODE'"; exit 1 ;;
esac
