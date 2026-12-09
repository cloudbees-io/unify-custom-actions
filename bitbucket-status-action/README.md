# Bitbucket build status (CloudBees Unify action)

Posts a build status (`INPROGRESS`, `SUCCESSFUL`, `FAILED`, `STOPPED`) to a commit in **Bitbucket Cloud** or **Bitbucket Data Center**, so the result of a Unify workflow shows next to the commit and pull request in Bitbucket.

Status: reference action, tested against a mock Bitbucket (51 checks, `tests/run_tests.sh`). Real Bitbucket Cloud test: see the test notes in the repository history. Data Center is implemented from the documented API and has not been run against a real server.

## Before you use it
- **A Bitbucket access token** with repository write (and repository read if `verify-commit` stays `true`), stored as a Unify secret and passed in the `token` input.
- **The runner must reach Bitbucket.** For a private Bitbucket Data Center, run the job on an Edge Runner and, if a private CA signed the certificate, pass it in `ca-cert` or let the runner trust it with `trust_bundle`.
- **The container image `alpine:3.20` is pulled from a public registry,** and the action installs `curl`, `jq` and `ca-certificates` with `apk` at run time. If your network only allows an internal mirror (for example Artifactory), you need to mirror the image and the Alpine packages, or change the image in `action.yaml`.
- **Use the full commit sha** (`${{ cloudbees.scm.sha }}`), not a branch name.

## Example (Bitbucket Cloud)

```yaml
- name: Tell Bitbucket the build failed
  if: ${{ failure() }}
  uses: cloudbees-io/unify-custom-actions/bitbucket-status-action@v0.9.1
  with:
    workspace: my-workspace
    repository: my-repo
    commit: ${{ cloudbees.scm.sha }}
    state: FAILED
    key: unify-ci
    token: ${{ secrets.BITBUCKET_TOKEN }}
```

Use `if: ${{ failure() }}`, `if: ${{ success() }}` and `if: ${{ always() }}` on **steps** in the same job, so the report and any finalize work run even after a failed step. (In our tests, a separate job that `needs` a failed job did not run even with `always()`.)

## Inputs

| Input | Meaning |
|---|---|
| `server-type` | `cloud` (default) or `datacenter` |
| `api-url` | Cloud: leave empty. Data Center: base URL of your Bitbucket (required) |
| `workspace`, `repository` | Cloud only |
| `commit` | Full commit sha |
| `state` | `INPROGRESS`, `SUCCESSFUL`, `FAILED`, `STOPPED` (Data Center: no `STOPPED`) |
| `key`, `name`, `description`, `url` | What Bitbucket shows. Same `key` updates the earlier status |
| `token` | Bitbucket access token with repository write (sent as Bearer, never printed) |
| `username` | Only for a personal Atlassian API token: your account email. The token is then sent with Basic auth. Leave empty for repository, project or workspace access tokens (Bearer) |
| `verify-commit` | `true` (default): check first that the commit exists (Bitbucket Cloud only, needs repository read). Bitbucket Cloud accepts a status for a commit that does not exist and shows it nowhere, so a wrong sha would otherwise succeed silently. `false` skips the check |
| `ca-cert` | Optional PEM text of a private CA. On an Edge Runner, `trust_bundle` makes this unnecessary |
| `fail-on-error` | `false` to only warn if Bitbucket cannot be reached, so the real build result is not hidden |

## Outputs
`result` (`posted` or `failed`), `http-code`, `message`.

## Errors it explains
Bad or expired token (401), token without write access (403), workspace, repository or commit not found (404), rejected status (400), private CA not trusted, TLS handshake failure, DNS, refused connection, timeout, proxy.

## Tests
`tests/run_tests.sh` needs `ruby`, `python3`, `jq` and `curl`. It starts a mock Bitbucket on port 18780.
