# vault-aws-login

Signs in to HashiCorp Vault with an AppRole, asks Vault's **AWS secrets engine** for short-lived credentials (an assumed role), and writes them to the runner's AWS files (`$HOME/.aws/credentials` and `config`). The AWS CLI, Terraform and the AWS SDKs read them from there. Run the action again with `operation: logout` to remove the files.

The credentials last minutes, are never printed and are never returned as an output. The built-in `hashicorp-vault-fetch-secrets` action reads stored values only, so it cannot do this.

## Prerequisites

1. **The AWS secrets engine is enabled in Vault** (for example at `aws/`) and configured with the key of a small IAM user whose only rights are to assume the target role and to rotate its own key. After setup, run `vault write -f <mount>/config/rotate-root` so only Vault knows the key.
2. **A Vault role of type `assumed_role`:**
   ```
   vault write <mount>/roles/<name> credential_type=assumed_role role_arns=<role ARN> default_sts_ttl=30m max_sts_ttl=1h
   ```
3. **The target AWS role trusts that IAM user** (`sts:AssumeRole`).
4. **An AppRole for the pipeline** whose policy allows only:
   ```
   path "<mount>/sts/<name>" { capabilities = ["update"] }
   ```
5. **Unify values:** the AppRole role ID as a property, the secret ID as a secret, the Vault address as a property.

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `operation` | `login` | `login` gets credentials. `logout` removes the files |
| `vault-addr` | empty | Vault address. Required for login |
| `role-id` | empty | AppRole role ID. Required for login |
| `secret-id` | empty | AppRole secret ID, pass it from `secrets`. Required for login |
| `aws-role` | empty | Vault AWS role, for example `my-terraform-role`. Required for login |
| `aws-mount` | `aws` | Where the AWS engine is mounted |
| `ttl` | empty | Lifetime to ask for, for example `15m`. Empty uses the role default |
| `region` | `us-east-1` | Region written to the config file |
| `vault-ca-cert` | empty | PEM certificate to trust when Vault uses a private CA or sits behind a proxy |
| `vault-namespace` | empty | Vault Enterprise namespace |
| `verify` | `true` | `false` skips the `aws sts get-caller-identity` check |

## Output

| Output | Meaning |
|---|---|
| `lease-seconds` | How long Vault says the credentials live |

## Example

```yaml
steps:
  - name: Get AWS credentials from Vault
    uses: cloudbees-io/unify-custom-actions/vault-aws-login@v0.9.1
    with:
      vault-addr: ${{ vars.VAULT_ADDR }}
      role-id: ${{ vars.VAULT_ROLE_ID }}
      secret-id: ${{ secrets.VAULT_SECRET_ID }}
      aws-role: my-terraform-role
  - name: Terraform plan
    uses: cloudbees-io/unify-custom-actions/terraform-plan-gate@v0.9.1
    with:
      working-directory: infra
      backend-config: |
        bucket=my-state-bucket
        key=infra/terraform.tfstate
        region=us-east-1
  - name: Remove the AWS credentials
    if: ${{ always() }}
    uses: cloudbees-io/unify-custom-actions/vault-aws-login@v0.9.1
    with:
      operation: logout
```

A job cannot mix `uses` steps and plain script steps in Unify, so all steps above use actions.

## Security notes
- The credentials are written to files in the runner home with mode 600. Always run `logout` with `if: always()`. The files are also gone when the job's container is removed, but do not rely on that.
- The sign-in token to Vault is revoked as soon as the credentials are issued.
- The policy of the pipeline's AppRole should allow only the one `sts` path.
- Pin the action to a tag or a commit, not a branch.

## Limits
- Only the `assumed_role` credential type through the `sts` path. IAM user credentials (`creds` path) and federation tokens are not supported.
- The lifetime is capped by the Vault role and by the maximum session duration of the AWS role.
- The runner image `alpine/k8s` includes the AWS CLI version 1. The identity check uses it.
- A private CA or proxy in front of Vault: the `vault-ca-cert` input is there but untested.

## Tested
See the [testing status](../docs/testing-status.md).
