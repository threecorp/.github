# Secret scan (gitleaks)

A composite action that scans git commits for secrets with the gitleaks CLI.
It keeps four outcomes apart, so a scan that did not happen never passes as clean:

| `result` | Meaning | Step |
|---|---|---|
| `clean` | gitleaks found nothing in the scanned commits | passes |
| `leaks` | gitleaks found secrets (values redacted in the log and the report) | fails |
| `empty` | the range has no commit, so nothing was scanned | fails, unless `allow-empty: 'true'` |
| (empty) | the scan itself failed: a bad input, git or gitleaks failing | fails |

Merge commits are scanned with git's remerge diff, so a secret written while
resolving a conflict is found. A range holding an octopus merge (three or more
parents) fails, because git has no remerge diff for it.

## Use

```yaml
permissions:
  contents: read
steps:
  - uses: actions/checkout@<sha> # fetch-depth 0: the range needs its base commit
    with:
      fetch-depth: 0
      persist-credentials: false
  - uses: threecorp/.github/actions/gitleaks@<sha>
```

Pin the action to a full commit SHA, as for any third-party action.

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `version` | `8.30.1` | gitleaks version |
| `sha256` | (pinned) | SHA-256 of the linux archive; required for any other version |
| `scan` | `range` | `range`: the commits after the base. `all`: the whole history (refuses a shallow clone) |
| `base` | (see below) | Commit the range starts after |
| `allow-empty` | `false` | Let an empty range pass as `result=empty` |
| `config` | (none) | gitleaks config; otherwise `.gitleaks.toml`, otherwise the built-in rules |
| `baseline` | (none) | gitleaks JSON report of known findings to ignore |
| `report-path` | `$RUNNER_TEMP/gitleaks-report.json` | Where the JSON report goes |

Without `base`, the range starts after the pull request's base, then the commit
before a push (not on a new branch), then `origin/<default branch>`.

## Outputs

`result` (above), `findings` (the number of findings in this run's report) and
`artifact-id` (the uploaded report, kept 7 days). Only a report this run wrote
is uploaded; a report left by an earlier run is removed before the scan.

## False positives

Add the finding's fingerprint, with the reason in a comment, to `.gitleaksignore`
at the repository root.

## Tests

`.github/workflows/gitleaks-action.yml` makes every outcome happen on both
x64 and arm64 runners: it commits a freshly generated key and a secret written
while resolving a merge, and checks the outputs and the reports with
`test/check-outcomes.sh`.
