#!/usr/bin/env bash
# Installs, with apt, the packages of the commands given as arguments that are
# not on PATH. When all are there it only says so: no apt, no network.
set -euo pipefail

fail() {
    echo "::error::ensure-tools: $*"
    exit 1
}

# The Ubuntu 24.04 package of a command. To support another one, add it here.
package_of() {
    case "$1" in
        jq) echo jq ;;
        # The series GitHub's Ubuntu 24.04 image has.
        mysql | mysqldump) echo mysql-client-core-8.0 ;;
        xxd) echo xxd ;;
        *) return 1 ;;
    esac
}

[ $# -gt 0 ] || fail "no command given"

# Every name is checked, found or not, so a typo fails on every runner and not
# only on the one that lacks the tool.
missing=()
packages=()
for command in "$@"; do
    package=$(package_of "$command") || fail "no package known for '$command'; add it to ensure.sh"
    command -v "$command" > /dev/null && continue
    missing+=("$command")
    case " ${packages[*]-} " in
        *" $package "*) ;;
        *) packages+=("$package") ;;
    esac
done

if [ ${#missing[@]} -eq 0 ]; then
    echo "All on the runner: $*"
    exit 0
fi

echo "Not on the runner: ${missing[*]}. Installing ${packages[*]}"
sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends "${packages[@]}"

for command in "${missing[@]}"; do
    command -v "$command" > /dev/null || fail "$command is still missing after installing ${packages[*]}"
done
