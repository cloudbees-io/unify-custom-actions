# evidence-report

Builds a short Markdown evidence page (a title, an optional result mark, a table of checks, optional details) and publishes it with the native evidence action. It replaces copy-pasted shell in workflows.

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `title` | required | Title of the page |
| `status` | empty | `success` or `failure`, adds a check or cross mark to the title |
| `rows` | empty | One check per line as `name\|result` |
| `details` | empty | Extra Markdown added below the table |

## Outputs

| Output | Meaning |
|---|---|
| `markdown` | The Markdown that was published |

## Example

```yaml
- name: Publish the evidence
  if: ${{ always() }}
  uses: cloudbees-io/unify-custom-actions/evidence-report@v0.9.1
  with:
    title: Terraform checks
    status: success
    rows: |
      Format|Passed
      Lint|Passed
      Plan|2 to add
    details: |
      **Branch:** feature/example
```

## Limits
- The page is cut at about 3,900 characters, because evidence content is meant to be short.
- Only Markdown is supported by the evidence action.
- To publish the page even when an earlier step failed, put `if: ${{ always() }}` on the step that uses this action.

## Tested
See the [testing status](../docs/testing-status.md).
