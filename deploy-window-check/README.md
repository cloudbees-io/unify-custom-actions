# deploy-window-check

Fails (or warns) when the current time, in UTC, is outside an allowed deploy window. Unify has no built-in deploy window or freeze feature, so this step enforces one. Put it before a deploy job's first step, or in front of the production stage.

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `allowed-days` | `1,2,3,4,5,6,7` | Allowed weekdays, 1 is Monday, 7 is Sunday |
| `start-hour` | `0` | First allowed UTC hour (0 to 23) |
| `end-hour` | `23` | Last allowed UTC hour, inclusive |
| `mode` | `fail` | `fail` stops the run, `warn` only prints a warning |
| `override-weekday`, `override-hour` | empty | For tests only |

## Outputs

| Output | Meaning |
|---|---|
| `allowed` | `true` or `false` |

## Example

```yaml
- uses: tdesai2705/unify-custom-actions/deploy-window-check@main
  with:
    allowed-days: "1,2,3,4"
    start-hour: "8"
    end-hour: "15"
```

## Limits
- Times are UTC only. There is no holiday or freeze calendar.
- It checks the time when the step runs. A run that waits in an approval for hours is not re-checked after the approval. Put a second check after the approval if that matters.
- Someone who can edit the workflow can remove the step. For a hard control, use an environment approval or a policy.

## Tested
See the status table in the repository README.
