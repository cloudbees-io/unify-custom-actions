# Terraform on AWS with the Terraform actions and Unify OIDC (no stored AWS keys)

This page describes the setup that was run end to end with `terraform-plan-gate` and `terraform-apply-if-approved`: an S3 state bucket with native locking, the AWS provider, and AWS credentials from the Unify identity token (OIDC). It is a tested starting point, not an official CloudBees guide. Every value in angle brackets is yours to fill in.

## What was tested, and where
- Runner: an Edge Runner on a macOS laptop (Docker). Unify-hosted runners, Linux Edge Runners and runners behind a proxy were not tried.
- Terraform 1.10.5 (fixed in the actions), `hashicorp/aws` 5.x, backend `s3` with `use_lockfile=true`.
- AWS login: `cloudbees-io/configure-aws-credentials@v1` with `role-to-assume`.

## One-time setup in AWS
1. **State bucket** (a person or a bootstrap script creates it, the actions do not): versioning enabled, public access blocked, encryption on. Versioning keeps old copies of the state file, so a bad run can be undone.
2. **Identity provider** `https://api.cloudbees.io` with audience `sts.amazonaws.com`. It may already exist in the account. Reuse it, do not create a second one.
3. **A role** for the pipeline. Start from this trust policy and keep the conditions exact:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": { "Federated": "arn:aws:iam::<AWS_ACCOUNT_ID>:oidc-provider/api.cloudbees.io" },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "api.cloudbees.io:oaud": "cbp://<UNIFY_ORG_ID>@sts.amazonaws.com",
          "api.cloudbees.io:sub": [
            "provider:github:repo:<OWNER>/<REPO>:ref:refs/heads/<BRANCH>",
            "provider:github:repo:<OWNER>/<REPO>:ref:<BRANCH>"
          ]
        }
      }
    }
  ]
}
```

4. **Permissions** for that role: list the state bucket, read, write and delete objects under the state folder only, plus what your Terraform creates. Start small and add only what a failed run names.
5. **Maximum session duration** of the role: at least as long as the session you request (see the traps below).

## Read the real token claims before you write the trust policy
The documentation example for `sub` did not match real tokens, and the value depends on how the run was started. In the tests:

| How the run started | `sub` looked like |
|---|---|
| Push to a branch | `provider:github:repo:<owner>/<repo>:ref:refs/heads/<branch>` |
| Manual run (workflow_dispatch, including the API) | `provider:github:repo:<owner>/<repo>:ref:<branch>` (no `refs/heads/`) |

Runs started from releases or called workflows may give other forms. Do not guess. Run a job that calls the AWS action against a role that does not exist yet: AWS refuses it and the action prints the token claims (not the token). Copy the real `sub` from that output.

The organization claim (`cbp://<UNIFY_ORG_ID>@sts.amazonaws.com`) carried the id of the top-level Unify organization in the tests, the same for every sub-organization under it. The `oaud` check alone therefore cannot tell two teams of one tenant apart. The exact `sub` line (repository and branch) is what limits the role. Do not use wildcards you do not need. A `sub` without `refs/heads/` is not marked as a branch, so a tag with the same name in the same repository could match it.

## Unify setup
- A Property (not a secret) for the account id, for example `AWS_ACCOUNT_ID`. No AWS keys are stored anywhere.
- On every job that logs in: `permissions: id-token: write`. Add `scm-token-own: read` on jobs that check out code.
- Whoever approves needs the approval permission in Unify.

## Traps in the AWS login action (found in tests)
1. Every input of `configure-aws-credentials` must be given, even when empty. A missing input fails the step with `inputs.<name> is undefined`. Pass `aws-access-key-id`, `aws-secret-access-key`, `aws-session-token`, `web-identity-token-file`, `role-external-id` and `http-proxy` as `""`.
2. Set `role-duration-seconds`. Without it the action asks for a session longer than one hour, and a role with the default maximum refuses it ("DurationSeconds exceeds the MaxSessionDuration"). The tests used `"1800"`.
3. The temporary credentials are written to `$HOME/.aws/config` and `$HOME/.aws/credentials`, and later Docker steps can read them. Delete both files in a last step with `if: ${{ always() }}`.
4. Each job logs in again. A session belongs to one job.

## The workflow shape
Plan, Approve, Apply, Verify as four jobs (stages). The login block is repeated in every job that talks to AWS.

```yaml
metadata:
  stages/v1alpha1:
    - name: Plan
      jobs: [plan]
    - name: Approve
      jobs: [approve]
    - name: Apply
      jobs: [apply]

jobs:
  plan:
    runs-on: <your-runner-label>
    permissions:
      id-token: write
      scm-token-own: read
    outputs:
      plan-hash: ${{ steps.gate.outputs.plan-hash }}
      has-changes: ${{ steps.gate.outputs.has-changes }}
      summary: ${{ steps.gate.outputs.summary }}
    steps:
      - uses: cloudbees-io/checkout@v2
      - name: AWS login (OIDC)
        uses: cloudbees-io/configure-aws-credentials@v1
        with:
          aws-region: <region>
          role-to-assume: arn:aws:iam::${{ vars.AWS_ACCOUNT_ID }}:role/<role-name>
          role-duration-seconds: "1800"
          aws-access-key-id: ""
          aws-secret-access-key: ""
          aws-session-token: ""
          web-identity-token-file: ""
          role-external-id: ""
          http-proxy: ""
      - id: gate
        uses: cloudbees-io/unify-custom-actions/terraform-plan-gate@v0.9.1
        with:
          working-directory: <terraform-folder>
          backend-config: |
            bucket=<state-bucket>
            key=<folder>/terraform.tfstate
            region=<region>
            use_lockfile=true
            encrypt=true
      - name: Remove the temporary AWS credentials
        if: ${{ always() }}
        uses: docker://alpine:3.20
        shell: sh
        run: rm -f "$HOME/.aws/credentials" "$HOME/.aws/config"

  approve:
    needs: plan
    if: ${{ needs.plan.outputs.has-changes == 'true' }}
    delegates: cloudbees-io/manual-approval/custom-job.yml@v1
    with:
      approvers: ""
      instructions: |
        ${{ needs.plan.outputs.summary }}
        Plan fingerprint: ${{ needs.plan.outputs.plan-hash }}

  apply:
    needs: [plan, approve]
    if: ${{ needs.plan.outputs.has-changes == 'true' }}
    # same login block as above, then:
    #   uses: cloudbees-io/unify-custom-actions/terraform-apply-if-approved@v0.9.1
    #   with: approved-plan-hash: ${{ needs.plan.outputs.plan-hash }}
    #         plus the SAME working-directory, backend-config, var-file, env-vars and plan-args as the plan step
```

For a destroy, pass `plan-args: -destroy` to both actions. The approval text should say clearly that it deletes things.

## Known behavior and limits seen in the tests
- A plan with no changes: has-changes is `false`, the approval job is skipped (nothing to click), and a later job that depends on the skipped jobs still runs.
- A rejected approval stops the run: the apply job never starts and the state is not written. No evidence page is produced for a rejected run, because job-level `always()` does not override a failed dependency in Unify.
- A held state lock: the plan waits `lock-timeout`, then fails with Terraform's "Error acquiring the state lock" message and the lock holder's details. This was tested by placing a lock file in the bucket. Two real runs at the same moment were not tested (the test runner runs one job at a time).
- Each job downloads the Terraform provider again (about 1.5 minutes for the AWS provider). There is no cache.
- The Terraform version is fixed inside the actions (1.10.5).
- Pin the actions to a tag or a commit, not a branch.
