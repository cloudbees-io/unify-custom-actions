# Cloudbees Unify custom actions (Beta)

Reusable Cloudbees actions for Unify workflows: deployments with Argo CD and Argo Rollouts, Terraform plan and apply with approval, Kubernetes and Vault logins, evidence pages and Bitbucket build status. Each folder is one action.

## Status

These actions are **Beta**. They are field-built, available for early use and feedback, and they are not generally available. Inputs, outputs and behavior can change between releases, and Beta actions are not covered by a GA support commitment. See [docs/testing-status.md](docs/testing-status.md) for what has and has not been tested.

## Usage

Reference an action with `owner/repo/folder@ref`. Pin a tag or a commit SHA, not a branch.

```yaml
- name: Plan
  uses: cloudbees-io/unify-custom-actions/terraform-plan-gate@v0.9.1
  with:
    working-directory: .
```

This repository is public, so a workflow can fetch the actions without an SCM integration for this repository. Each action folder has its own README with inputs, outputs, an example and limits.

## Actions

| Action | What it does |
|---|---|
| [terraform-plan-gate](terraform-plan-gate/) | Terraform init and plan, returns a summary, a fingerprint of the plan (a hash of `terraform show`), has-changes and the state serial |
| [terraform-apply-if-approved](terraform-apply-if-approved/) | Plans again and applies only if the plan matches the approved fingerprint |
| [evidence-report](evidence-report/) | Builds a Markdown evidence page and publishes it |
| [read-release-manifest](read-release-manifest/) | Reads id, version and deploy flag of one artifact from the manifest |
| [deploy-window-check](deploy-window-check/) | Fails or warns outside an allowed UTC window |
| [smoke-test](smoke-test/) | Calls a URL with retries until it returns the expected status |
| [deploy-record](deploy-record/) | Registers a deployed artifact and publishes a deploy evidence page |
| [checkout-with-retry](checkout-with-retry/) | Retries a failed checkout with the branch by name (experimental) |
| [k8s-login](k8s-login/) | Writes a kubeconfig and checks the login |
| [vault-k8s-login](vault-k8s-login/) | Signs in to Vault with an AppRole, asks the Kubernetes secrets engine for a short-lived token for one namespace, writes a kubeconfig |
| [vault-aws-login](vault-aws-login/) | Signs in to Vault with an AppRole, asks the AWS secrets engine for short-lived assumed-role credentials, writes them to the runner's AWS files; `operation: logout` removes them |
| [argo-rollouts](argo-rollouts/) | Rolling, blue/green and canary on Argo Rollouts with Helm, one operation at a time |
| [k8s-lock](k8s-lock/) | A deploy lock kept in a Kubernetes ConfigMap |
| [argocd-sync](argocd-sync/) | Argo CD sync, wait, status, with verification, rollback of manual-sync apps, evidence |
| [bitbucket-status-action](bitbucket-status-action/) | Posts a build status (in progress, successful, failed, stopped) to a commit in Bitbucket Cloud or Bitbucket Data Center, with clear errors for a bad token, a missing repository or commit, a private CA and a proxy |

## Guides

- [Terraform on AWS with Unify OIDC](docs/terraform-aws-oidc.md): the two Terraform actions with no stored AWS keys. Setup, trust policy, the traps found in tests, and the workflow shape.

## Layout

```
<action-name>/
  action.yaml    # kind: action, runs: using: composite
  README.md      # inputs, outputs, example, limits
docs/            # guides and testing status
```

## Development

### How these actions are built (and what Unify does not allow)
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

### Rules for every action
- Pin images and refs. No `latest`.
- Never print secrets. Pass secrets as inputs from `${{ secrets.* }}`.
- Parse the action file with a YAML parser before pushing.
- Keep one action per folder, with its own README that says what was tested and what was not.

## References

- Learn more about [using actions in Cloudbees workflows](https://docs.cloudbees.com/docs/cloudbees-platform/latest/actions).
- Learn about [the Cloudbees platform](https://docs.cloudbees.com/docs/cloudbees-platform/latest/).
