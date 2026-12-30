#!/usr/bin/env bash
# Runs add.sh on known_hosts files in the states a runner can have.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
keys="$root/known_hosts"
dir=$(mktemp -d)
trap 'rm -rf "${dir:?}"' EXIT
file="$dir/.ssh/known_hosts"
failed=0

check() { # check <name> <text in the output> <lines wanted in the file>
    if [[ "$out" == *"$2"* ]] && [ "$(wc -l < "$file" | tr -d ' ')" = "$3" ] &&
        [ "$(ssh-keygen -F github.com -f "$file" | grep -vc '^#')" = "${4:-3}" ]; then
        echo "ok: $1"
    else
        echo "::error::$1: output: $out, file: $(cat "$file")"
        failed=1
    fi
}

out=$(bash "$root/add.sh" "$file")
check 'no file: all added' 'added 3' 3

out=$(bash "$root/add.sh" "$file")
check 'a second run adds nothing' 'added 0' 3

printf 'example.test %s' "$(sed -n '1s/^[^ ]* //p' "$keys")" > "$file"
out=$(bash "$root/add.sh" "$file")
check 'a line of another host without its newline is kept' 'added 3' 4
grep -q '^example.test ssh-ed25519 ' "$file" || { echo "::error::the other host's line changed"; failed=1; }

# As ssh writes them itself with HashKnownHosts: the same keys twice do no harm.
/bin/cp -f "$keys" "$file"
ssh-keygen -q -H -f "$file" 2> /dev/null
out=$(bash "$root/add.sh" "$file")
check 'hashed entries stay beside the plain ones' 'added 3' 6 6

exit "$failed"
