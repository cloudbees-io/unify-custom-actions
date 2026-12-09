# argo-rollouts

Drives a rolling, blue/green or canary rollout with Helm and Argo Rollouts, one operation at a time. It is a workaround until Unify has a native Argo Rollouts action. Unify orchestrates, gates and records; Helm and Argo Rollouts do the work.

## Operations (run in this order)

| Operation | What it does |
|---|---|
| `plan` | Reads the live Helm revision and the rollout. Stops if an earlier rollout is unfinished. |
| `start` | Runs `helm upgrade --install` with the strategy and the new version. |
| `watch` | Waits until the rollout is ready, or paused for a decision (blue/green, or canary with `canary-approval`). Sets `needs-approval`. |
| `decide` | Reads the approver's decision (`Promote` or `Abort`) and promotes or aborts. An abort ends the step red, so the release does not move on. |
| `revert` | After a failure or an abort: aborts the rollout and rolls Helm back to the previous revision. Run it with `if: ${{ always() }}`. |
| `summary` | Builds the outcome text for an evidence page. Run it with `if: ${{ always() }}`. |

State is kept in `.state/state.json` in the workspace (same job) and in the `state` output (pass it to another job as the `state` input).

## Inputs

See `action.yaml`. The main ones: `operation`, `release`, `namespace`, `chart-dir`, `strategy` (`rolling`, `bluegreen`, `canary`), `version`, `canary-steps`, `canary-approval`, `kubeconfig` (from `k8s-login` or `vault-k8s-login`), `helm-driver` (set `configmap` when the deploy identity may not read Secrets; Helm then keeps its release records in config maps), `approval-inputs`, `deploy-tool` (`helm` by default, or `external`), `mode` (`real` or `sim`).

Other inputs: `canary-step-seconds` (pause after each canary step, default `20`), `watch-timeout` (seconds to wait for the rollout to become ready, default `240`), `poll-seconds` (seconds between checks, default `3`), `approval-comments` (the approver comment, shown in the log and the evidence), `fail-health` (set to `true` to make new pods never become ready, to test a failed rollout and the rollback). In simulation mode only: `sim-step-seconds` (seconds the simulated canary observes each step, default `5`) and `sim-fail-at` (step name at which a health check fails: `rolling`, `preview`, `canary-33`, or `none`).

## Outputs

| Output | Description |
|---|---|
| `state` | The rollout state. Pass it to another job as the `state` input. |
| `markdown` | Evidence page text, from `summary`. |
| `promoted` | `true` when the new version is live, from `summary`. |

## Example (one job)

```yaml
steps:
  - uses: cloudbees-io/checkout@v2
  - id: login
    uses: cloudbees-io/unify-custom-actions/k8s-login@v0.9.1
    with:
      server: ${{ vars.K8S_SERVER }}
      ca-cert: ${{ vars.K8S_CA }}
      token: ${{ secrets.K8S_TOKEN }}
      namespace: my-namespace
  - uses: cloudbees-io/unify-custom-actions/argo-rollouts@v0.9.1
    with: { operation: plan, strategy: bluegreen, version: 1.2.3, release: my-app, namespace: my-namespace, kubeconfig: "${{ steps.login.outputs.kubeconfig }}" }
  # then start, watch, an approval job, decide, and revert and summary with if: always()
```

In a real pipeline the approval is a separate job (manual approval with a `decision` choice input `Promote` or `Abort`), so `watch` and `decide` run in different jobs and pass `state` between them.

## The chart
`chart/progressive-app/` is a small example chart (a Rollout for all three strategies, plus the services). Copy it to your repo, or use your own chart: it must create an Argo Rollout named after the release and accept the values the script sets (`strategy`, `version`, `failHealth`, `canary.stepSeconds`, `canary.approval`, `canary.steps`). The Argo Rollouts controller must be installed in the cluster.

## How it runs
The script is embedded in `action.yaml`, so it is pinned to the action version (tag or commit) you reference, and the runner needs no download. The action runs one operation in the `alpine/k8s` image (Helm, kubectl, Python).

`progressive.py` is the readable source. `action.yaml` is generated from `action.template.yaml` and `progressive.py` by `python3 build.py`. Change the script or the template, run `build.py`, and commit all of them. Unify does not make an action's own files available to a step, which is why the script is embedded.

## Limits
- Not an official Argo Rollouts integration. The script is ours and needs an owner.
- Reject on the approval job (instead of choosing Abort) skips the later steps, because job-level `always()` is not supported. Use the `decision` choice.
- Without a traffic router, canary traffic follows the pod count.
- Helm 4 needs `--server-side=false` because Argo owns the Service selector. The script handles it.
- `setup` in the script is not used by this action. Use `k8s-login`.

## Tested
See the [testing status](../docs/testing-status.md).

## When another tool deploys (`deploy-tool: external`)

Set `deploy-tool: external` when Argo CD (or another tool) installs the chart instead of Helm. Then `plan` reads the live version and the pod hash from the Rollout itself (the version comes from the `VERSION` environment variable of the first container, or a `version` label), not from Helm's release record. `start` is refused (the other tool changes the version), `watch` and `decide` work as before, and `revert` and `summary` never run Helm. After an abort the tool that deployed must restore the previous version, because the Rollout is only told to abort. A live Rollout that is not Healthy still blocks a new release. Tested with a fake kubectl and helm (28 checks, `tests/run_external_tests.sh`); not yet proven on a real cluster.
