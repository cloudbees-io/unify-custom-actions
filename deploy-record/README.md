# deploy-record

After a deploy, records the deployed artifact in Unify (so the environment shows which version runs there) and publishes a short evidence page. It combines two native actions, `register-deployed-artifact` and `publish-evidence-item`, so every deploy workflow does it the same way.

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `environment` | required | Target environment name in Unify (it must exist) |
| `artifact-id` | empty | Artifact id to register (from the release manifest or the build) |
| `component` | empty | Component name for the evidence page |
| `version` | empty | Version for the evidence page |
| `strategy` | empty | Deploy strategy for the evidence page |
| `notes` | empty | Extra Markdown |
| `register` | `true` | `false` skips registration and only publishes evidence |

## Outputs

| Output | Meaning |
|---|---|
| `markdown` | The Markdown that was published |

## Example

```yaml
- uses: cloudbees-io/unify-custom-actions/deploy-record@v0.9.1
  with:
    environment: ${{ inputs.environment }}
    artifact-id: ${{ inputs.artifact-id }}
    component: my-component
    version: ${{ inputs.version }}
    strategy: canary
```

## Limits
- Registration needs an artifact id that was registered earlier, for example by a build or `kaniko`. The environment must exist in Unify.
- Run this action only after a successful deploy or promotion. Unify's inventory is updated only by registration steps, and failed deployments are not recorded.
- Do not combine it with another registration of the same artifact version.

## Tested
See the [testing status](../docs/testing-status.md).
