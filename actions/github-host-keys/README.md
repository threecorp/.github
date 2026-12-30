# GitHub host keys

A composite action that adds GitHub's SSH host keys to the runner's
`known_hosts`. GitHub's Ubuntu 24.04 image has them; the images of other runner
services can leave them out, and `git` or `go mod download` over ssh then stops
at `Host key verification failed`.

## Use

```yaml
steps:
  - uses: threecorp/.github/actions/github-host-keys@<sha>
```

Pin the action to a full commit SHA and put it before the first fetch over ssh.
`actions/checkout` with `ssh-key` brings its own copy and does not need it.

## The keys

`known_hosts` holds the `ssh_keys` of <https://api.github.com/meta>, whose
fingerprints are on [GitHub's page](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints).
They are kept in this repository, and not read with `ssh-keyscan` in the job,
because a scan would trust whichever server answers. When GitHub changes a key,
the test of this action fails; update the file from that address:

```bash
curl -fsS https://api.github.com/meta | jq -r '.ssh_keys[] | "github.com " + .' > actions/github-host-keys/known_hosts
```
