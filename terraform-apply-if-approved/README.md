# terraform-apply-if-approved

Plans again and applies only if the new plan is identical to the plan a person approved. It protects against changes that happen between the approval and the apply. Use it after a manual approval, with the fingerprint from `terraform-plan-gate`.

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `approved-plan-hash` | required | Fingerprint returned by `terraform-plan-gate` for the approved plan |
| `working-directory` | `.` | Folder with the Terraform files, relative to the workspace |
| `plan-file` | `tfplan` | Name of the saved plan file |
| `init-args` | empty | Extra `terraform init` arguments |
| `plan-args` | empty | Extra `terraform plan` arguments |

## Outputs

| Output | Meaning |
|---|---|
| `applied` | `true` when the plan was applied, `false` otherwise |
| `plan-hash` | Fingerprint of the new plan |

If the fingerprint does not match, nothing is applied and the step fails.

## Example

```yaml
jobs:
  plan:
    outputs:
      plan-hash: ${{ steps.gate.outputs.plan-hash }}
    steps:
      - uses: cloudbees-io/checkout@v2
      - id: gate
        uses: tdesai2705/unify-custom-actions/terraform-plan-gate@v0.1.0

  approval:
    needs: plan
    delegates: cloudbees-io/manual-approval/custom-job.yml@v1
    with:
      approvers: "approver@example.com"
      disallowLaunchByUser: true

  apply:
    needs: [plan, approval]
    steps:
      - uses: cloudbees-io/checkout@v2
      - uses: tdesai2705/unify-custom-actions/terraform-apply-if-approved@main
        with:
          approved-plan-hash: ${{ needs.plan.outputs.plan-hash }}
```

## Quote the fingerprint
Pass the fingerprint from the plan job's output, as in the example. If you type one by hand in a workflow, put it in quotes: YAML reads a value made only of digits as a number (an all-zero value becomes `0`).

## Terraform version
The action runs `hashicorp/terraform:1.9.8`. The image tag is fixed inside the action, because Unify does not allow inputs inside the `uses:` value.

## Limits
- It compares the plan text, not Terraform's saved plan file. Each job has its own workspace, so the apply job plans again.
- State and credentials are not handled here. Configure a remote backend and cloud login in earlier steps. With a remote state, a real change between approval and apply makes the fingerprint differ, and the apply stops. That is intended.

## Tested
See the status table in the repository README.
