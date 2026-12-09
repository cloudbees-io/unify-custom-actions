# read-release-manifest

Reads one artifact from the release manifest and returns its `id`, `version` and `deploy` flag. A deploy workflow can then take the version from the release instead of a manually typed image tag.

## Inputs

| Input | Meaning |
|---|---|
| `manifest` | The manifest JSON, usually `${{ inputs.manifest }}` in the release workflow |
| `component` | Component name (first key) |
| `artifact` | Artifact name (second key) |

## Outputs

| Output | Meaning |
|---|---|
| `id` | Artifact id |
| `version` | Artifact version |
| `deploy` | `true` or `false` |

## Example

```yaml
- id: m
  uses: cloudbees-io/unify-custom-actions/read-release-manifest@v0.9.1
  with:
    manifest: ${{ inputs.manifest }}
    component: my-component
    artifact: my-artifact
- run: echo "deploying ${{ steps.m.outputs.version }}"
```

## Limits
- The manifest layout is `manifest[component][artifact].{id, version, deploy}`. Check a live manifest in your tenant, because the layout can differ between versions.
- A missing component or artifact makes the step fail.

## Tested
See the [testing status](../docs/testing-status.md).
