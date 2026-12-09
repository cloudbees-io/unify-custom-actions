# terraform-plan-gate

Runs `terraform init` and `terraform plan`, saves the plan, and returns a summary, a fingerprint of the plan, whether there are changes, and the state serial. Use it before a manual approval. After the approval, `terraform-apply-if-approved` plans again and applies only if the fingerprint matches.

The action does not log in to any cloud and does not do the approval. The login comes from an earlier step, and the approval is a separate job in your workflow. See [docs/terraform-aws-oidc.md](../docs/terraform-aws-oidc.md) for a complete tested setup on AWS.

## Prerequisites
- A runner that can run Docker containers and reach the image registry, the Terraform provider registry and your cloud API. Tested only on an Edge Runner on a macOS laptop.
- Terraform code with a configured backend. An empty block such as `backend "s3" {}` works: pass the settings in `backend-config`. For S3 native locking, `required_version` must be 1.10 or newer.
- The state storage (for example the S3 bucket) must already exist. The action does not create it.
- Cloud credentials that Terraform can read from the environment or from files, supplied by an earlier step.
- In Unify, an approval job between the plan and the apply, and the people who may approve.

## Inputs

All inputs are optional.

| Input | Default | Meaning |
|---|---|---|
| `working-directory` | `.` | Folder with the Terraform files, relative to the workspace |
| `plan-file` | `tfplan` | Name of the saved plan file |
| `backend-config` | empty | One `-backend-config` value per line, `key=value` or a file path |
| `var-file` | empty | One variable file per line (`-var-file`) |
| `workspace` | empty | Terraform workspace to select (created if missing) |
| `env-vars` | empty | `KEY=VALUE` per line, exported for Terraform (for example `TF_VAR_name=...`). Pass secrets from the workflow's secrets. The action does not print the values, but Terraform can show variable values in the plan unless they are marked `sensitive` |
| `lock-timeout` | `120s` | How long to wait for the state lock before failing |
| `init-args` | empty | Extra `terraform init` arguments (split on spaces, no quoting) |
| `plan-args` | empty | Extra `terraform plan` arguments (split on spaces, no quoting), for example `-destroy` or `-var=replicas=2` |

Use exactly the same values in `terraform-apply-if-approved`, or the fingerprints will not match.

## Outputs

| Output | Meaning |
|---|---|
| `summary` | The summary line, for example `Plan: 2 to add, 0 to change, 0 to destroy.` or `No changes. ...` |
| `plan-hash` | SHA-256 of `terraform show` of the saved plan |
| `has-changes` | `true` or `false` |
| `state-serial` | Serial of the remote state at plan time (empty when no state exists yet) |

## Example

```yaml
jobs:
  plan:
    runs-on: <your-runner-label>
    outputs:
      summary: ${{ steps.gate.outputs.summary }}
      plan-hash: ${{ steps.gate.outputs.plan-hash }}
      has-changes: ${{ steps.gate.outputs.has-changes }}
    steps:
      - uses: cloudbees-io/checkout@v2
      # a cloud login step goes here
      - id: gate
        uses: cloudbees-io/unify-custom-actions/terraform-plan-gate@v0.9.1
        with:
          working-directory: infra
          backend-config: |
            bucket=<state-bucket>
            key=<folder>/terraform.tfstate
            region=<region>
            use_lockfile=true
```

A destroy plan is the same action with `plan-args: -destroy`. It gets its own fingerprint and is approved like any other plan.

## How the fingerprint works
The fingerprint is a hash of `terraform show -no-color <plan file>`, the plan as Terraform renders it. It is not a hash of the raw `terraform plan` output: the "Refreshing state" lines in that output can come in a different order between two runs of the same plan, which made an identical plan look changed (found in a drift test, now fixed). Unify has no built-in way to pass a file between jobs, so the apply job plans again and compares the fingerprint.

## What the log shows
After the plan, the action prints `terraform plan exit code: N, output lines: M`, then the plan output. If the plan fails (a held lock, a code error, a missing permission), the error text is printed before the step fails.

## Terraform version
The action runs `hashicorp/terraform:1.10.5`. The image tag is fixed inside the action, because Unify does not allow inputs inside the `uses:` value. To use another version, change the tag in `action.yaml` and release a new tag of this repo.

## Tested (v0.3.0)
Run in Unify on an Edge Runner (macOS laptop, Docker), with Terraform 1.10.5, the `hashicorp/aws` provider, an S3 backend with `use_lockfile=true`, and AWS credentials from the Unify identity token:
- Create from empty state (5 resources), change of an existing resource, a plan with no changes, a destroy plan.
- Drift: a setting changed by hand in the AWS console showed up as one change and was repaired through an approved run.
- A held state lock (a lock file placed in the bucket): the plan waited `lock-timeout`, failed, and printed the lock holder's details.
- Env vars passed as `TF_VAR_*`, `lock-timeout`, `backend-config`, `plan-args: -destroy`.

Run earlier on a Kubernetes backend (state in a Secret, lock in a Lease, k3s with an Edge Runner) with an older version of the actions (Terraform 1.9.8 and the previous fingerprint method): `var-file`, `plan-args` with `-var`, `env-vars`. Not re-run on this version.

## Not tested
Other clouds (Azure, GCP), `workspace`, `init-args`, several `var-file` lines, runners that are not a macOS Edge Runner (Unify-hosted, Linux), a proxy or private CA, Terraform Cloud or Enterprise, Terragrunt, private module registries, secrets that appear in plan output, very large plans, and two real runs started at the same moment.
