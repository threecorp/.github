# Ensure tools

A composite action that installs the commands a job calls when the runner's
image does not have them. GitHub's Ubuntu 24.04 image has `mysql`, `jq` and
others; the images of other runner services leave some out, and the job then
stops at `command not found`.

- All commands on `PATH`: it prints one line and does nothing else.
- Some missing: it installs their packages with apt, then checks that they are there.
- A name it has no package for: it fails, on every runner.

## Use

```yaml
steps:
  - uses: threecorp/.github/actions/ensure-tools@<sha>
    with:
      commands: mysql jq
```

Pin the action to a full commit SHA. List only what the job calls and does not
install itself.

It knows `jq`, `mysql`, `mysqldump` and `xxd`. Add a command and its package in
`ensure.sh`. The packages are Ubuntu 24.04's; installing needs `sudo`.
