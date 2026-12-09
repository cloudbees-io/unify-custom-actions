# checkout-with-retry (experimental)

Checks out the code. If the first attempt fails, it waits and tries a second time, checking out the branch by name. It is a workaround for pull request runs that fail at checkout with `not our ref`, where the native checkout asks the server for a commit it does not serve.

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `ref` | empty | Ref for the first attempt (empty means the native default) |
| `fallback-ref` | the branch of the run | Ref for the second attempt |
| `retry-wait-seconds` | `10` | Wait before the second attempt |

## Example

```yaml
- uses: cloudbees-io/unify-custom-actions/checkout-with-retry@v0.9.1
```

## Limits
- The second attempt checks out the branch tip, not the merge with the target branch, and it does not work for forks.
- Experimental. The failure it targets has not been reproduced on Bitbucket, so whether it fixes that case is unknown.
- Inside an action Unify exposes only `steps.<id>.outputs`, not `steps.<id>.outcome`. So the retry decides by checking whether the first checkout returned a `commit` output. It also depends on `continue-on-error` being honored for a step inside an action. See the [testing status](../docs/testing-status.md).

## Tested
See the [testing status](../docs/testing-status.md).
