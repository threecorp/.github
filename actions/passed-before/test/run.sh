#!/usr/bin/env bash
# Runs passed.sh with a stand-in for curl: the workflow file has the blob $BLOB, and
# a list of artifacts is $ANSWER, or a failure. Every run ended as $RUN_IS, except
# run 9, which ended as $RUN_9.
set -euo pipefail

script="$(cd "$(dirname "$0")/.." && pwd)/passed.sh"
dir=$(mktemp -d)
trap 'rm -rf "${dir:?}"' EXIT
mkdir "$dir/bin"
cat > "$dir/bin/curl" <<'C'
#!/usr/bin/env bash
case "${@: -1}" in */contents/*)
    case "${@: -1}" in
        "https://api.example.invalid/repos/o/r/contents/.github/workflows/${WF:-w}.yml?ref=merge") printf '{"sha":"%s"}' "$BLOB" ;;
        "https://api.example.invalid/repos/o/r/contents/.github/workflows/${WF:-w}.yml?ref=tip") printf '{"sha":"%s"}' "${TIP:-$BLOB}" ;;
        *) exit 22 ;;
    esac; exit ;;
*/actions/runs/9) printf '%s' "${RUN_9:-$RUN_IS}"; exit ;;
*/actions/runs/*) printf '%s' "$RUN_IS"; exit ;;
esac
echo "${@: -1}" > "$CALLED"
[ "$ANSWER" != fail ] || exit 22
name=${*: -1}
printf '%s' "${ANSWER//NAME/${name##*name=}}"
C
chmod +x "$dir/bin/curl"
export PATH="$dir/bin:$PATH" CALLED="$dir/called" GITHUB_OUTPUT="$dir/out" RUNNER_TEMP="$dir" TOKEN=t
export GITHUB_API_URL=https://api.example.invalid GITHUB_SERVER_URL=https://example.invalid GITHUB_REPOSITORY=o/r
export BLOB=1111111111111111111111111111111111111111 GITHUB_WORKFLOW_SHA=merge
export GITHUB_RUN_ID=50 GITHUB_JOB=job GITHUB_WORKFLOW_REF=o/r/.github/workflows/w.yml@refs/heads/a
good='{"status":"completed","conclusion":"success","path":".github/workflows/w.yml","run_started_at":"2027-01-02T00:00:00Z","head_sha":"tip"}'
export RUN_IS=$good GITHUB_EVENT_PATH="$dir/event"
echo '{"repository":{"id":1}}' > "$GITHUB_EVENT_PATH"
failed=0

run() { # run <mode> <conditions> <answer>
    rm -f "$GITHUB_OUTPUT" "$CALLED"
    : > "$GITHUB_OUTPUT"
    code=0
    MODE=$1 CONDITIONS=$2 ANSWER=$3 bash "$script" > "$dir/log" 2>&1 || code=$?
}

check() { # check <case> <wanted exit code> <line wanted in the outputs, or none>
    if [ "$code" = "$2" ] && { [ "$3" = none ] && [ ! -s "$GITHUB_OUTPUT" ] || grep -qxF "$3" "$GITHUB_OUTPUT"; }; then
        echo "ok: $1"
    else
        echo "::error::$1: exit $code, outputs: $(cat "$GITHUB_OUTPUT"), log: $(cat "$dir/log")"
        failed=1
    fi
}

artifact() { # artifact <run> <expired> <head repository> [name]
    printf '{"name":"%s","expired":%s,"created_at":'"${MADE-\"2027-01-02T00:10:00Z\"}"',"workflow_run":{"id":%s,"repository_id":1,"head_repository_id":%s}}' "${4:-NAME}" "$2" "$1" "$3"
}
list() { local IFS=,; printf '{"artifacts":[%s]}' "$*"; }

c=$'tree=abc\ndb=def'
run look "$c" "$(list "$(artifact 7 false 1)" "$(artifact 9 false 1)")"
check 'a recorded pass is found, the newest' 0 'run-url=https://example.invalid/o/r/actions/runs/9'
check 'and reads as passed' 0 passed=true
asked=$(cat "$CALLED")

run look "$c" "$(list)";                                    check 'no record' 0 passed=false
run look "$c" "$(list "$(artifact 9 true 1)")";             check 'an expired record' 0 passed=false
run look "$c" "$(list "$(artifact 9 false 2)")";            check "a fork's record" 0 passed=false
run look "$c" "$(list "$(artifact 9 false null)")";         check 'a record of a deleted repository' 0 passed=false
run look "$c" "$(list "$(artifact 50 false 1)")";           check "this run's own record" 0 passed=false
run look "$c" "$(list "$(artifact 9 false 1 other)")";      check 'another name in the answer' 0 passed=false
run look "$c" fail;                                         check 'the API fails' 0 passed=false
run look "$c" 'not json';                                   check 'the answer is not JSON' 0 passed=false
run look $'tree=abc\ndb=' "$(list "$(artifact 9 false 1)")"; check 'a value is missing' 0 passed=false
run look '' "$(list "$(artifact 9 false 1)")";              check 'no condition at all' 0 passed=false
both=$(list "$(artifact 7 false 1)" "$(artifact 9 false 1)")
RUN_9=${good/success/failure} run look "$c" "$both";        check 'the newest failed after it recorded: the one before' 0 'run-url=https://example.invalid/o/r/actions/runs/7'
RUN_IS=${good/success/failure} run look "$c" "$both";       check 'every run that recorded failed' 0 passed=false
RUN_IS='{"status":"in_progress","conclusion":null,"path":".github/workflows/w.yml"}' run look "$c" "$both"
check 'the run that recorded has not ended' 0 passed=false
RUN_IS=${good/w.yml/x.yml} run look "$c" "$both";           check 'a run of another workflow' 0 passed=false
RUN_IS=${good/T00:00/T00:20} run look "$c" "$both";         check 'a record of an earlier attempt of that run' 0 passed=false
RUN_IS=${good/\"2027-01-02T00:00:00Z\"/null} run look "$c" "$both"; check 'when the run started is not known' 0 passed=false
none=$(MADE=null; list "$(artifact 9 false 1)")
run look "$c" "$none";                                      check 'when the record was made is not known' 0 passed=false
TIP=2222222222222222222222222222222222222222 run look "$c" "$both"
check 'the branch that recorded holds another workflow file' 0 passed=false
TIP=null run look "$c" "$both";                             check "that branch's workflow file cannot be read" 0 passed=false
RUN_IS='not json' run look "$c" "$both";                    check 'the run cannot be read' 0 passed=false
for head in '{"id":2}' null; do
    echo "{\"repository\":{\"id\":1},\"pull_request\":{\"head\":{\"repo\":$head}}}" > "$GITHUB_EVENT_PATH"
    run look "$c" "$both";                                  check "a pull request from a fork ($head)" 0 passed=false
done
echo '{"repository":{"id":1},"pull_request":{"head":{"repo":{"id":1}}}}' > "$GITHUB_EVENT_PATH"
run look "$c" "$both";                                      check 'a pull request of the repository' 0 passed=true
GITHUB_WORKFLOW_REF=o/r/.github/workflows/w.yml@refs/heads/a@b run look "$c" "$both"
check 'a branch with an @ in its name' 0 passed=true
run look $'tree=abc\n::error::value' "$both";               check 'a line that is no condition' 0 passed=false
if grep -q '::error::value' "$dir/log"; then echo '::error::a rejected line reached the log'; failed=1; else echo 'ok: and stays out of the log'; fi
run record "$c" fail
if grep -rq 'abc' "$dir/log" "$dir/passed-before.txt"; then echo '::error::a value was written'; failed=1; else echo 'ok: no value in the log or the record'; fi
run record "$c" fail;                                       check 'record names the same artifact' 0 "name=${asked##*name=}"
run record $'tree=abc\ndb=' fail;                           check 'record with a missing value writes nothing' 0 none
run other "$c" fail;                                        check 'an unknown mode' 1 none
BLOB=null run look "$c" "$(list "$(artifact 9 false 1)")"; check 'the version of the workflow is not known' 0 passed=false
BLOB=null run record "$c" fail;                             check 'and then nothing is recorded' 0 none

differs() { # differs <case>: the lookup just made asked for another name
    if [ "$(cat "$CALLED")" != "$asked" ]; then echo "ok: $1"; else echo "::error::$1: same name"; failed=1; fi
}
run look $'tree=abc\ndb=deg' "$(list)";                     differs 'another value, another name'
GITHUB_JOB=job2 run look "$c" "$(list)";                    differs 'another job, another name'
WF=v GITHUB_WORKFLOW_REF=o/r/.github/workflows/v.yml@refs/heads/a run look "$c" "$(list)"; differs 'another workflow, another name'
BLOB=2222222222222222222222222222222222222222 run look "$c" "$(list)"; differs 'another version of the workflow, another name'
GITHUB_WORKFLOW_REF=o/r/.github/workflows/w.yml@refs/heads/b run look "$c" "$(list)"
if [ "$(cat "$CALLED")" = "$asked" ]; then echo 'ok: another branch, the same name'; else echo '::error::another branch: another name'; failed=1; fi
exit "$failed"
