#!/usr/bin/env bash
# Stands in for gitleaks in test/log-checks.sh: prints FAKE_LOG, writes an
# empty report where scan.sh asks for one, and exits with FAKE_EXIT.
set -euo pipefail

echo "$FAKE_LOG"
while [ $# -gt 0 ]; do
    if [ "$1" = --report-path ]; then echo '[]' > "$2"; fi
    shift
done
exit "$FAKE_EXIT"
