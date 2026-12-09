# deploy-window-check

Fails (or warns) when the current time, in a time zone you choose, is outside an allowed deploy window or falls on a blackout date. Unify has no built-in deploy window or freeze feature, so this step enforces one. Put it before a deploy job's first step, or in front of the production stage.

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `allowed-days` | `1,2,3,4,5,6,7` | Weekdays on which a window may open: 1 is Monday, 7 is Sunday |
| `start-hour` | `0` | First allowed hour (0 to 23) in the chosen time zone |
| `end-hour` | `23` | Last allowed hour (0 to 23), inclusive. **Smaller than `start-hour` means an overnight window** |
| `timezone` | `UTC` | A rule string such as `EST5EDT,M3.2.0,M11.1.0`. See below |
| `blackout-dates` | empty | Dates with no deploys: `YYYY-MM-DD` or `YYYY-MM-DD..YYYY-MM-DD`, separated by commas, spaces or new lines |
| `mode` | `fail` | `fail` stops the run, `warn` only prints a warning |
| `override-epoch`, `override-weekday`, `override-hour` | empty | For tests only |

## Outputs

| Output | Meaning |
|---|---|
| `allowed` | `true` or `false` |
| `reason` | Why it is not allowed (empty when allowed) |
| `local-time` | The current time in the chosen zone, for example `2026-12-04 02:06 EST` |
| `window-day` | The date the current window opened |

## Time zones
The action runs in `alpine:3.20`, which has **no time zone data files**. A name like `America/New_York` would silently fall back to UTC, so the action **stops with an error** instead. Use a rule string, which needs no data:

| Zone | `timezone` value |
|---|---|
| UTC | `UTC` |
| US Eastern | `EST5EDT,M3.2.0,M11.1.0` |
| US Central | `CST6CDT,M3.2.0,M11.1.0` |
| US Mountain | `MST7MDT,M3.2.0,M11.1.0` |
| US Pacific | `PST8PDT,M3.2.0,M11.1.0` |
| India | `IST-5:30` |

These are examples. Any POSIX rule string works. A name from the tz database works if you run the action in an image that has the data.

## Overnight windows
With `start-hour: 18`, `end-hour: 6` and `allowed-days: 4,5,6` (Thursday to Saturday), the window opens at 18:00 on Thursday, Friday and Saturday and closes at 06:59 the next morning. The hours after midnight belong to the day the window opened. So Friday 02:00 is allowed (it belongs to Thursday) and Sunday 03:00 is allowed (it belongs to Saturday).

## Example

```yaml
- id: window
  uses: cloudbees-io/unify-custom-actions/deploy-window-check@v0.9.1
  with:
    timezone: ${{ vars.DEPLOY_TIMEZONE }}
    allowed-days: ${{ vars.DEPLOY_DAYS }}
    start-hour: ${{ vars.DEPLOY_START_HOUR }}
    end-hour: ${{ vars.DEPLOY_END_HOUR }}
    blackout-dates: ${{ vars.DEPLOY_BLACKOUT_DATES }}
```

Every value comes from a Unify property, so each team and environment sets its own window without changing the workflow.

## Limits
- Hours only, no minutes. The window is whole hours.
- A blackout date blocks today **and** the day the current window opened, so a blackout on 25 December also blocks the early hours of 25 December.
- It checks the time when the step runs. A run that waits in an approval for hours is not re-checked after the approval. Put a second check after the approval if that matters.
- Someone who can edit the workflow can remove the step. For a hard control, use an environment approval or a policy.
- A rule string does not follow later changes to daylight saving laws. It is only as current as the rule you write.
- Behavior change from the earlier version: `start-hour` larger than `end-hour` used to mean "never allowed". It now means an overnight window.

## Tested
Run in the `alpine:3.20` image the action uses, with 34 cases and a fixed clock: overnight window boundaries, weekday handling after midnight, blackout dates and ranges (including the early hours of a blackout day), both daylight-saving changes in US Eastern, India, the old UTC behavior, warn mode, and bad configuration (unknown zone name, bad hours, bad weekday, bad dates), which must stop the step. All 34 passed. The Unify run is recorded in the [testing status](../docs/testing-status.md).

Not tested: a real run in a customer environment, a zone name from the tz database in an image that has the data, and windows measured in minutes.
