# terraform-apply-if-approved

Plans again and applies only if the new plan is identical to the plan a person approved. It protects against changes that happen between the approval and the apply. Use it after a manual approval, with the fingerprint from `terraform-plan-gate`.

The action does not log in to any cloud and does not do the approval. See [docs/terraform-aws-oidc.md](../docs/terraform-aws-oidc.md) for a complete tested setup on AWS.

## Prerequisites
The same as `terraform-plan-gate` (see its README), plus a job that runs after the approval and logs in to the cloud again. A cloud session belongs to one job, so the apply job needs its own login.

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `approved-plan-hash` | required | Fingerprint returned by `terraform-plan-gate` for the approved plan |
| `working-directory` | `.` | Folder with the Terraform files, relative to the workspace |
| `plan-file` | `tfplan` | Name of the saved plan file |
| `backend-config` | empty | One `-backend-config` value per line. Use the same values as in `terraform-plan-gate` |
| `var-file` | empty | One variable file per line. Same values as in the plan |
| `workspace` | empty | Terraform workspace (created if missing). Same value as in the plan |
| `env-vars` | empty | `KEY=VALUE` per line, exported for Terraform. Same values as in the plan. The action does not print them, but Terraform can show variable values in the plan unless they are marked `sensitive` |
| `lock-timeout` | `120s` | How long to wait for the state lock before failing |
| `init-args` | empty | Extra `terraform init` arguments (split on spaces, no quoting) |
| `plan-args` | empty | Extra `terraform plan` arguments. Same values as in the plan, for example `-destroy` |

## Outputs

| Output | Meaning |
|---|---|
| `applied` | `true` when the plan was applied, `false` when the step ran but did not apply. Empty when the whole step was skipped (for example, no changes) |
| `plan-hash` | Fingerprint of the new plan |
| `state-serial-before` | Remote state serial before the apply |
| `state-serial-after` | Remote state serial after the apply (empty when nothing was applied) |

If the fingerprint does not match, nothing is applied and the step fails. The log shows the approved and the new fingerprint.

## Example

```yaml
jobs:
  plan:
    runs-on: <your-runner-label>
    outputs:
      plan-hash: ${{ steps.gate.outputs.plan-hash }}
      has-changes: ${{ steps.gate.outputs.has-changes }}
    steps:
      - uses: cloudbees-io/checkout@v2
      - id: gate
        uses: cloudbees-io/unify-custom-actions/terraform-plan-gate@v0.9.1

  approval:
    needs: plan
    if: ${{ needs.plan.outputs.has-changes == 'true' }}
    delegates: cloudbees-io/manual-approval/custom-job.yml@v1
    with:
      approvers: "approver@example.com"
      disallowLaunchByUser: true

  apply:
    needs: [plan, approval]
    if: ${{ needs.plan.outputs.has-changes == 'true' }}
    runs-on: <your-runner-label>
    steps:
      - uses: cloudbees-io/checkout@v2
      # the cloud login step goes here again
      - uses: cloudbees-io/unify-custom-actions/terraform-apply-if-approved@v0.9.1
        with:
          approved-plan-hash: ${{ needs.plan.outputs.plan-hash }}
```

`disallowLaunchByUser` and named `approvers` are Unify approval settings. They were not tested here.

## Quote the fingerprint
Pass the fingerprint from the plan job's output, as in the example. If you type one by hand in a workflow, put it in quotes: YAML reads a value made only of digits as a number (an all-zero value becomes `0`).

## Terraform version
The action runs `hashicorp/terraform:1.10.5`. The image tag is fixed inside the action, because Unify does not allow inputs inside the `uses:` value.

## Limits
- It compares a hash of `terraform show` of the plan, not Terraform's saved plan file. Each job has its own workspace, so the apply job plans again.
- A real change between approval and apply (code, state or the cloud) makes the fingerprint differ, and the apply stops. That is intended.
- When a plan fails, the error is printed before the step fails (the log starts with `terraform plan exit code: N`).

## Tested (v0.3.0)
Run in Unify on an Edge Runner (macOS laptop, Docker), with Terraform 1.10.5, the `hashicorp/aws` provider and an S3 backend with `use_lockfile=true`: apply after an approval for create (5 resources), change and destroy; the state serial went up by one each time; a plan identical to the approved one was applied; a rejected approval meant the apply job never started and the state was not written. Earlier on a Kubernetes backend, with an older version of the actions, a wrong fingerprint failed and applied nothing. An early version of the fingerprint (a hash of the raw plan output) refused an identical plan once, because the order of lines varied; this is fixed in v0.3.0 by hashing `terraform show`.

## Not tested
The same list as `terraform-plan-gate`: other clouds, `workspace`, `init-args`, several `var-file` lines, other runner types, a proxy or private CA, Terraform Cloud or Enterprise, secrets in plan output, and two real runs at the same moment. Also not tested: a change made between approval and apply on this version (the refusal was seen on the earlier version).
