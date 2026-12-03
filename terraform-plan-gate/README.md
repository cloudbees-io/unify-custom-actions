# terraform-plan-gate

Runs `terraform init` and `terraform plan`, saves the plan file, and returns a summary and a fingerprint of the plan text. Use it before a manual approval. After the approval, `terraform-apply-if-approved` plans again and applies only if the fingerprint matches.

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `working-directory` | `.` | Folder with the Terraform files, relative to the workspace |
| `plan-file` | `tfplan` | Name of the saved plan file |
| `backend-config` | empty | One `-backend-config` value per line, `key=value` or a file path |
| `var-file` | empty | One variable file per line (`-var-file`) |
| `workspace` | empty | Terraform workspace to select (created if missing) |
| `env-vars` | empty | `KEY=VALUE` per line, exported for Terraform (for example `KUBE_CONFIG_PATH`, `AWS_REGION`). Pass secrets from the workflow's secrets. Values are never printed |
| `lock-timeout` | `120s` | How long to wait for the state lock |
| `init-args` | empty | Extra `terraform init` arguments (split on spaces) |
| `plan-args` | empty | Extra `terraform plan` arguments (split on spaces), for example `-destroy` or `-var=replicas=2` |

## Outputs

| Output | Meaning |
|---|---|
| `summary` | The summary line, for example `Plan: 2 to add, 0 to change, 0 to destroy.` |
| `plan-hash` | SHA-256 of the plan text |
| `has-changes` | `true` or `false` |
| `state-serial` | Serial of the remote state at plan time (empty when no state exists yet) |

## Why these inputs
They follow how a shared Terraform pipeline is usually called: an environment-specific variable file, a backend configuration (for example an S3 or Kubernetes backend), credentials as environment variables, and a state lock. `plan-args: -destroy` gives a destroy plan with its own fingerprint, so a destroy can be approved the same way as an apply.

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
        uses: tdesai2705/unify-custom-actions/terraform-plan-gate@v0.3.0
```

## Terraform version
The action runs `hashicorp/terraform:1.10.5`. The image tag is fixed inside the action, because Unify does not allow inputs inside the `uses:` value. To use another version, change the tag in `action.yaml` and release a new tag of this repo.

## Limits
- The fingerprint is a hash of `terraform show` of the saved plan (the plan as Terraform renders it, in a fixed order). It is not a hash of the raw plan output, because the "Refreshing state" lines in that output can come in a different order between two runs of the same plan, which made an identical plan look changed (found in a drift test on AWS). Unify has no built-in way to pass a file between jobs, so the apply job plans again.
- Cloud login is not done here. Pass credentials as `env-vars` from an earlier step (for example a Vault or OIDC step) or from secrets.

## Tested
See the status table in the repository README for what has been run in Unify, and against what.
