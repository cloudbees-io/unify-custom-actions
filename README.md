# unify-custom-actions

Reusable CloudBees Unify custom actions. Each folder is one action.

**Status: work in progress. Reference code, not a supported CloudBees product.** The table below says what has been run in Unify and what has not.

## How to use an action

Reference a folder with `owner/repo/folder@ref`. Pin a tag or commit SHA, not a branch.

```yaml
- uses: tdesai2705/unify-custom-actions/terraform-plan-gate@v0.3.0
  with:
    working-directory: .
```

## Guides

- [docs/terraform-aws-oidc.md](docs/terraform-aws-oidc.md): Terraform on AWS with the two Terraform actions and Unify OIDC (no stored AWS keys): setup, trust policy, the traps found in tests, the workflow shape.

## Layout

```
<action-name>/
  action.yaml    # kind: action, runs: using: composite
  README.md      # inputs, outputs, example, limits
```

## Actions

"Tested" means the action ran in a Unify workflow (cloud runner unless noted) and its outputs and failure behavior were read from the run logs. It does not mean it was run in your environment.

| Action | What it does | Tested in Unify | Not tested |
|---|---|---|---|
| `terraform-plan-gate` | Terraform init and plan, returns a summary, a fingerprint of the plan (a hash of `terraform show`), has-changes and the state serial | Yes (v0.3.0), on an Edge Runner (macOS laptop): AWS provider with an S3 state and native locking, AWS credentials from the Unify identity token. Create from empty, change, no changes, destroy plan, drift detected, a held lock fails with the holder's details. Earlier, on a Kubernetes backend (older version): `var-file`, `plan-args`, `env-vars`. See [docs/terraform-aws-oidc.md](docs/terraform-aws-oidc.md) | Other clouds, `workspace`, `init-args`, several `var-file` lines, Unify-hosted or Linux runners, a proxy or private CA, Terraform Cloud, Kubernetes backend on v0.3.0, secrets in plan output |
| `terraform-apply-if-approved` | Plans again and applies only if the plan matches the approved fingerprint | Yes (v0.3.0), same setup as above: apply after an approval for create, change and destroy, state serial up by one each time; a rejected approval meant no apply and no state write; a held lock stopped the plan. Earlier versions: a wrong fingerprint failed and applied nothing | A change made between approval and apply on v0.3.0, other clouds, other runner types, a proxy, two real runs at the same moment |
| `evidence-report` | Builds a Markdown evidence page and publishes it | Yes: table built, native evidence step ran | How the page looks in the UI, the 3,900 character cut |
| `read-release-manifest` | Reads id, version and deploy flag of one artifact from the manifest | Yes: with a fake manifest | A real release manifest, a missing component or artifact |
| `deploy-window-check` | Fails or warns outside an allowed UTC window | Yes: inside, outside in warn mode, outside in fail mode (pretended time) | The real clock path, daylight changes |
| `smoke-test` | Calls a URL with retries until it returns the expected status | Yes: pass against a public page with a text check, fail on a 404 | A URL inside a private network, the `timeout-seconds` path |
| `deploy-record` | Registers a deployed artifact and publishes a deploy evidence page | Partly: the evidence page and the skip of registration | The registration step with a real artifact id |
| `checkout-with-retry` | Retries a failed checkout with the branch by name (experimental) | Partly: on GitHub, a first attempt on a missing branch failed and the second succeeded | Bitbucket, pull request runs, the real "not our ref" failure |
| `k8s-login` | Writes a kubeconfig and checks the login | Yes: on an Edge Runner against a local k3s cluster, with a TLS server name | Cloud-provider logins (EKS, GKE, AKS) |
| `vault-k8s-login` | Signs in to Vault with an AppRole, asks the Kubernetes secrets engine for a short-lived token for one namespace, writes a kubeconfig | Yes (commit 8e0c52c, the same code as v0.5.0; later commits only changed the README), on an Edge Runner against a shared GKE cluster with Vault running inside it: a 900 second token for one namespace; it could deploy there (a real config map was created, read and deleted) and was refused for secrets, another namespace of the same project, and a namespace of another project. Vault sign-in token revoked after use | The other environments, a Vault behind a proxy or private CA (`vault-ca-cert`), a job longer than the token lifetime, Vault Enterprise namespaces, Vault outside the cluster |
| `vault-aws-login` | Signs in to Vault with an AppRole, asks the AWS secrets engine for short-lived assumed-role credentials, writes them to the runner's AWS files; `operation: logout` removes them | Yes (commit ae44599, the same code as v0.6.0; later commits only change the README), on an Edge Runner: 900 second credentials; AWS reported the assumed Terraform role; `terraform-plan-gate` v0.3.0 then initialized the S3 backend with them, read the real state and produced a plan (nothing applied); the files were removed at the end | An apply with these credentials, a Vault behind a proxy or private CA (`vault-ca-cert`), a job longer than the credentials' lifetime, Vault Enterprise namespaces, other regions, the `creds` and federation token types |
| `argo-rollouts` | Rolling, blue/green and canary on Argo Rollouts with Helm, one operation at a time | Yes, in simulation mode: promote path, and abort path with revert and summary still running. Real mode on a local k3s cluster with an Edge Runner: rolling install, blue/green with Promote, and blue/green with Abort (the decide step fails by design, revert and summary still run) | Canary with approval, a real EKS cluster |
| `k8s-lock` | A deploy lock kept in a Kubernetes ConfigMap | Locally against a fake kubectl: 15 scenarios pass. Real cluster (k3s, Edge Runner): status, acquire, a second holder refused after waiting, a wrong-holder release refused, release, re-acquire, forced cleanup. The step results matched; the printed output values were not read back | Two real runs competing at the same time. Note: a failed step with `continue-on-error` still marks the job as failed in Unify |
| `argocd-sync` | Argo CD sync, wait, status, with verification, rollback of manual-sync apps, evidence | Locally against a mock Argo CD: 95 checks pass (v0.8.0 adds `helm-parameters` and v0.8.1 rolls back by history id when the git revision is the same; both tested against the mock, and `helm-parameters` also in a real release). Live Argo CD from a Unify cloud runner, with a project-role token over plain HTTP: a read-only status, and a real sync of an app that was already Synced (waited for Healthy, evidence published) | A sync to a new revision, `expected-image`, a failed sync with rollback, HTTPS, a private CA or proxy, artifact registration |
| `bitbucket-status-action` | Posts a build status (in progress, successful, failed, stopped) to a commit in Bitbucket Cloud or Bitbucket Data Center, with clear errors for a bad token, a missing repository or commit, a private CA and a proxy | Locally against a mock Bitbucket: 51 checks (`tests/run_tests.sh`). Moved here from a separate repository | Bitbucket Data Center against a real server; a real Bitbucket Cloud result was not re-checked when this was moved |

## How these actions are built (and what Unify does not allow)
- Each action is `kind: action` with `runs: using: composite`. Each step runs a pinned `docker://` image, or another action, with `shell` and `run`.
- Inputs are read as `${{ inputs.name }}` in a step's `env` or `with`, and passed to the script as environment variables.
- Outputs map to step outputs with `value: ${{ steps.<id>.outputs.<name> }}`, and scripts write them to `$CLOUDBEES_OUTPUTS` (use `printf '%s'`, no trailing newline).
- The image in `uses:` must be fixed (a static tag, or `${{ action.scm.sha }}`). Unify does not evaluate `${{ inputs.* }}` there, so a tool version cannot be an input.
- Inside an action, a step exposes only `steps.<id>.outputs`, not `.outcome`. To react to a failed step, use `continue-on-error: true` and test an output of that step.
- Every output an action declares must exist after every run of the step that feeds it. If a run does not write one, the step fails with "steps.<id>.outputs.<name> is undefined". Write all declared outputs on every run (for example create them empty first).
- `action.scm.sha` can be used in the `uses:` value only, not in a step's `env`. So an action cannot read its own commit; embed what it needs instead.
- Cluster access with a TLS name: a login by an address that is not on the cluster certificate needs `tls-server-name` (this showed up as a failed login against a local k3s cluster).
- `if:` on steps inside an action works. A composite action can call native actions such as `publish-evidence-item`.
- A value in an input that looks like a number is read as a number (an all-zero hash becomes `0`). Quote such values.
- An unquoted `: ` inside a YAML description breaks the action file. Quote those descriptions.
- A private action repository must be readable by Unify. If the GitHub connection of the organization does not cover the repo's owner, the run fails with "could not get git credentials from platform".

## Rules for every action
- Pin images and refs. No `latest`.
- Never print secrets. Pass secrets as inputs from `${{ secrets.* }}`.
- Parse the action file with a YAML parser before pushing.
- Keep one action per folder, with its own README that says what was tested and what was not.
