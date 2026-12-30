#!/usr/bin/env bash
# Runs ensure.sh with a PATH that holds only the stand-ins a case needs. The
# stand-in for sudo writes its arguments to a log and, on an install, creates
# the commands named in INSTALLS.
set -euo pipefail

script="$(cd "$(dirname "$0")/.." && pwd)/ensure.sh"
bash=$(command -v bash)
dir=$(mktemp -d)
trap 'rm -rf "${dir:?}"' EXIT
failed=0

# try <commands on the runner> <commands apt brings> <arguments of ensure.sh...>
try() {
    local present=$1 command
    export INSTALLS=$2 BIN="$dir/bin" LOG="$dir/sudo.log"
    shift 2
    rm -rf "${BIN:?}" "$LOG"
    mkdir "$BIN"
    : > "$LOG"
    for command in $present; do stub "$BIN/$command" 'exit 0'; done
    stub "$BIN/sudo" 'echo "$*" >> "$LOG"
case "$*" in *" install "*) for c in $INSTALLS; do : > "$BIN/$c"; '"$(command -v chmod)"' +x "$BIN/$c"; done ;; esac
exit "${SUDO_EXIT:-0}"'
    code=0
    out=$(PATH="$BIN" "$bash" "$script" "$@" 2>&1) || code=$?
}

stub() {
    printf '#!%s\n%s\n' "$bash" "$2" > "$1"
    chmod +x "$1"
}

check() { # check <name> <wanted exit code> <text in the output> <apt calls>
    if [ "$code" = "$2" ] && [[ "$out" == *"$3"* ]] && [ "$(wc -l < "$dir/sudo.log" | tr -d ' ')" = "$4" ]; then
        echo "ok: $1"
    else
        echo "::error::$1: exit $code, sudo calls: $(cat "$dir/sudo.log"), output: $out"
        failed=1
    fi
}

try 'mysql jq' '' mysql jq
check 'all there: no apt' 0 'All on the runner: mysql jq' 0

try 'jq' 'mysql mysqldump xxd' mysql mysqldump jq xxd
check 'some missing: installed' 0 'Not on the runner: mysql mysqldump xxd. Installing mysql-client-core-8.0 xxd' 2
grep -qx 'DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends mysql-client-core-8.0 xxd' "$dir/sudo.log" ||
    { echo "::error::the install call is not the expected one: $(cat "$dir/sudo.log")"; failed=1; }

try '' '' jq
check 'still missing after the install' 1 'jq is still missing after installing jq' 2

SUDO_EXIT=100 try '' '' jq
check 'apt fails' 100 'Not on the runner: jq' 1

try 'mysql nosuch' '' mysql nosuch
check 'unknown command, though it is on the runner' 1 "no package known for 'nosuch'" 0

try '' ''
check 'no command' 1 'no command given' 0

exit "$failed"
