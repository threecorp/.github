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
  - uses: actions/checkout@<sha>
    with:
      # The pull request's own head, not the merge commit GitHub makes for it.
      ref: ${{ github.event.pull_request.head.sha }}
      # The whole history: a shallow clone is refused, since its missing
      # commits would go unscanned.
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
| `scan` | `range` | `range`: the commits after the base, up to the checked-out `HEAD`. `all`: every commit `git log --all` reaches in the clone (the fetched branches, tags and other refs) |
| `base` | (see below) | Commit the range starts after |
| `allow-empty` | `false` | Let an empty range pass as `result=empty` |
| `config` | (none) | gitleaks config; otherwise `.gitleaks.toml`, otherwise the built-in rules (see below) |
| `baseline` | (none) | gitleaks JSON report of known findings to ignore (see below) |
| `report-path` | `$RUNNER_TEMP/gitleaks-report.json` | Where the JSON report goes |

Without `base`, the range starts after the pull request's base, then the commit
before a push (not on a new branch), then `origin/<default branch>`.

## Outputs

`result` (above), `error` (why the scan step failed or found leaks; empty when
the install failed), `findings` (the number of findings in this run's report) and
`artifact-id` (the uploaded report, kept 7 days). Only a report this run wrote,
and only once it reads as one JSON array, is uploaded; a report left by an
earlier run is removed before the scan. A log with an `ERR` line counts as a
failed scan even when gitleaks also found secrets.

The report names the file, line and commit of each finding, with the commit
message and author; the value is redacted. Anyone who can read the repository
that ran the workflow can download it, so scan only history those readers can
already read.

## False positives

Add the finding's fingerprint, with the reason in a comment, to `.gitleaksignore`
at the repository root, and merge that first. The config, the baseline and the
ignore file are read from the commit the range starts after (for `scan: all`,
the one a range would start after), not from the checkout, and `gitleaks:allow`
comments are not honoured: otherwise the commits under scan could hide their
own secret. A path outside the checkout (a file the workflow writes) is read as
it is. A config that extends another file must not resolve that file inside
the checkout, by an absolute or a relative path: gitleaks opens it at run time,
and in the checkout it would be the scanned commits' own. gitleaks runs in a
directory of its own, so a plain relative name fails the scan instead; keep
the rules in one file. The
workflow itself still comes from the pull request, so a required check that a
pull request must not weaken also needs its workflow from a trusted commit.

## Tests

`.github/workflows/gitleaks-action.yml` makes every outcome happen on both
x64 and arm64 runners: it commits a freshly generated key and a secret written
while resolving a merge, and checks the outputs and the reports with
`test/check-outcomes.sh`. Three more run `scan.sh` directly:
`test/base-selection.sh` checks the order in which it picks the base from the
environment the event fills, `test/log-checks.sh` that an `ERR` line or a log
it could not write fails the scan, and `test/upload-copy.sh` the copy it hands
to the upload.
