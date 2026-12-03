# unify-custom-actions

Reusable CloudBees Unify custom actions. Each folder is one action.

**Status: work in progress. Reference code, not a supported CloudBees product.** Each action says whether it has been run in Unify.

## How to use an action

Reference a folder with `owner/repo/folder@ref`. Pin a tag or commit SHA, not a branch.

```yaml
- uses: tdesai2705/unify-custom-actions/terraform-plan-gate@v0.1.0
  with:
    working-directory: .
```

## Layout

```
<action-name>/
  action.yaml    # kind: action, runs: using: composite
  README.md      # inputs, outputs, example, limits, what was tested
```

## Actions

| Action | What it does | Status |
|---|---|---|
| `terraform-plan-gate` | Terraform init and plan, returns a summary and a fingerprint of the plan | Run in Unify (basic case), see its README for what is not tested |

Planned: `terraform-apply-if-approved`, `evidence-report`, `k8s-login`, `argo-rollouts`, `read-release-manifest`, `deploy-record`, `deploy-window-check`, `k8s-lock`, `smoke-test`.

## How these actions are built
- Each action is `kind: action` with `runs: using: composite`.
- Each step runs a pinned `docker://` image, with `shell` and `run`. Inputs are read as `${{ inputs.name }}` and passed to the script as environment variables.
- The image in `uses:` must be fixed (a static tag, or `${{ action.scm.sha }}`). Unify does not evaluate `${{ inputs.* }}` there, so a version cannot be an input.
- Outputs map to step outputs with `value: ${{ steps.<id>.outputs.<name> }}`, and the script writes them to `$CLOUDBEES_OUTPUTS`.

## Rules for every action
- Pin images and refs. No `latest`.
- Never print secrets. Pass secrets as inputs from `${{ secrets.* }}`.
- Write outputs with `printf '%s'` (no trailing newline).
- Keep one action per folder, with its own README that says what was tested and what was not.
