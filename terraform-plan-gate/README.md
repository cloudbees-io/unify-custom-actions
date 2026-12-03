# terraform-plan-gate

Runs `terraform init` and `terraform plan`, saves the plan file, and returns a summary and a fingerprint of the plan text. Use it before a manual approval. After the approval, `terraform-apply-if-approved` plans again and applies only if the fingerprint matches.

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `working-directory` | `.` | Folder with the Terraform files, relative to the workspace |
| `plan-file` | `tfplan` | Name of the saved plan file |
| `init-args` | empty | Extra `terraform init` arguments |
| `plan-args` | empty | Extra `terraform plan` arguments |

## Outputs

| Output | Meaning |
|---|---|
| `summary` | The summary line, for example `Plan: 2 to add, 0 to change, 0 to destroy.` |
| `plan-hash` | SHA-256 of the plan text |
| `has-changes` | `true` or `false` |

## Example

```yaml
jobs:
  plan:
    outputs:
      summary: ${{ steps.gate.outputs.summary }}
      plan-hash: ${{ steps.gate.outputs.plan-hash }}
    steps:
      - uses: cloudbees-io/checkout@v2
      - id: gate
        uses: tdesai2705/unify-custom-actions/terraform-plan-gate@v0.1.0
```

## Terraform version
The action runs `hashicorp/terraform:1.9.8`. The image tag is fixed inside the action, because Unify does not allow inputs inside the `uses:` value. To use another version, change the tag in `action.yaml` and release a new tag of this repo.

## Limits
- The fingerprint covers the plan text, not Terraform's saved plan file. Unify has no built-in way to pass a file between jobs, so the apply job plans again.
- State and credentials are not handled here. Configure a remote backend and cloud login in earlier steps.

## Tested
- Run in Unify on a cloud runner against a small Terraform example with local providers (2 resources to add): init, plan, the summary line, the fingerprint and `has-changes` were returned and read correctly by a later step.
- Not tested: remote state backends, cloud credentials, a plan with no changes, a failing plan, and `init-args` / `plan-args`.
