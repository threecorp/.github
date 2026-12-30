#!/usr/bin/env bash
# Adds GitHub's SSH host keys (known_hosts beside this script) to a known_hosts
# file, by default the one ssh reads for this user. Lines already there are not
# added again, and nothing that is there is changed.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
# ssh takes the home directory from the user database, not from $HOME.
target=${1:-$(getent passwd "$(id -u)" | cut -d: -f6)/.ssh/known_hosts}

mkdir -p "$(dirname "$target")"
chmod 700 "$(dirname "$target")"
touch "$target"
# A last line without its newline would run into the first one added.
[ -z "$(tail -c 1 "$target")" ] || echo >> "$target"

added=0
while IFS= read -r line; do
    grep -qxF -- "$line" "$target" && continue
    printf '%s\n' "$line" >> "$target"
    added=$((added + 1))
done < "$here/known_hosts"
echo "GitHub's host keys: added $added to $target"
