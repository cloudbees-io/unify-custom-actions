# smoke-test

Calls a URL until it returns the expected HTTP status (and optional text), with retries. Put it after a deploy and before a Promote or Abort decision, so a bad version is caught before traffic moves. Unify has no built-in verification step before promote.

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `url` | required | URL to call |
| `expected-status` | `200` | Status that counts as healthy |
| `contains` | empty | Text that must appear in the body |
| `retries` | `5` | Number of attempts |
| `delay-seconds` | `5` | Wait between attempts |
| `timeout-seconds` | `10` | Wait for one response |

## Outputs

| Output | Meaning |
|---|---|
| `passed` | `true` or `false` |
| `status` | Last HTTP status |

The step fails when the check does not pass, so the run stops before a promotion.

## Example

```yaml
- uses: cloudbees-io/unify-custom-actions/smoke-test@v0.9.1
  with:
    url: https://my-app.example.com/health
    contains: ok
```

## Limits
- The runner must be able to reach the URL. For a preview service inside a cluster, run the job on a runner inside that network.
- It checks one URL. For deeper checks (metrics, SLOs) use a dedicated tool.
- It installs `curl` into a small Alpine image at run time, so the runner needs access to the Alpine package mirror.

## Tested
See the [testing status](../docs/testing-status.md).
