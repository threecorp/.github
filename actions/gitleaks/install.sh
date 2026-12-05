#!/usr/bin/env bash
# Installs the gitleaks CLI into $RUNNER_TEMP/gitleaks-bin after checking the
# release archive against a pinned SHA-256. Inputs: VERSION, SHA256 (needed
# for any version other than DEFAULT_VERSION).
set -euo pipefail

DEFAULT_VERSION=8.30.1
# From gitleaks_8.30.1_checksums.txt, checked against the downloaded archives.
DEFAULT_SHA256_X64=551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb
DEFAULT_SHA256_ARM64=e4a487ee7ccd7d3a7f7ec08657610aa3606637dab924210b3aee62570fb4b080

fail() {
    echo "::error::$*"
    exit 1
}

[ "$(uname -s)" = Linux ] || fail "this action runs on Linux runners only, not $(uname -s)"
case "$(uname -m)" in
    x86_64) arch=x64 pinned=$DEFAULT_SHA256_X64 ;;
    aarch64 | arm64) arch=arm64 pinned=$DEFAULT_SHA256_ARM64 ;;
    *) fail "no gitleaks archive for the architecture $(uname -m)" ;;
esac

digest=$SHA256
if [ -z "$digest" ]; then
    [ "$VERSION" = "$DEFAULT_VERSION" ] ||
        fail "gitleaks $VERSION needs the sha256 input; only $DEFAULT_VERSION has a pinned digest"
    digest=$pinned
fi

archive="gitleaks_${VERSION}_linux_${arch}.tar.gz"
dir="$RUNNER_TEMP/gitleaks-bin"
mkdir -p "$dir"
curl -sSfL --retry 3 -o "$dir/$archive" \
    "https://github.com/gitleaks/gitleaks/releases/download/v${VERSION}/$archive"
echo "$digest  $dir/$archive" | sha256sum -c -
tar -xzf "$dir/$archive" -C "$dir" gitleaks
"$dir/gitleaks" version
