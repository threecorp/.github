# Passed before

A composite action that lets a job skip work an earlier run already did. The
last step of a passing job records the conditions it passed under; the next run
of the same job looks for a record with the same conditions.

## Use

```yaml
permissions:
  contents: read
  actions: read # lists the records and reads the runs that made them

steps:
  - id: before
    uses: threecorp/.github/actions/passed-before@<sha>
    with:
      mode: look
      conditions: &conditions |
        head=${{ github.event.pull_request.head.sha }}
        base=${{ github.event.pull_request.base.sha }}

  - if: steps.before.outputs.passed != 'true'
    run: the work

  - if: steps.before.outputs.passed != 'true'
    uses: threecorp/.github/actions/passed-before@<sha>
    with:
      mode: record
      conditions: *conditions
```

Pin the action to a full commit SHA. Put the `if` on every later step: a step
without one runs whatever the lookup said. `record` is the last step, and its
`if` must not use `always()` or `!cancelled()`, so that only a job whose steps
all passed is recorded.

## What belongs in the conditions

Everything the result depends on: the tree of the checkout (`git rev-parse
HEAD^{tree}`, not the commit, when the history does not matter), and the resolved
commit of every other repository the job checks out. The workflow file as the run
uses it, and with it the steps and the pinned actions, is added by the action.

What the conditions do not say is not compared: a service image without a digest,
the time of day, the runner.

The runner prints an action's inputs to the log, which anyone can read in a public
repository. Put commit and tree ids there, never a secret or a person's data.

## When it does not find a pass

A record counts only when the whole run that made it has ended as a success, so a
run of several jobs counts once all of them passed. Nor does a record of an earlier
attempt of that run count.

The branch of that run must hold the same workflow file as the job that looks, so a
branch that changes the workflow cannot record a pass for another one. This keeps out
mistakes, not a determined person who can push to the repository.

A record says that the work passed, not that every later try did: a later run that
stopped on a lost connection does not take it back.

`passed` is `false` when there is no such record, and also when the lookup failed or took over a minute,
a value is empty, the record is older than seven days, it came from a fork or from
an earlier attempt of the same run, or the job itself runs for a pull request from
a fork. The job then does its work. Neither mode fails the job.
