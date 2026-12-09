# vault-k8s-login

Signs in to HashiCorp Vault with an AppRole, asks Vault's **Kubernetes secrets engine** for a short-lived token that works in **one namespace**, and writes a kubeconfig for the next steps. Nothing long-lived is stored: the token lives for minutes, and it is never printed or returned as an output.

Use it instead of keeping a cluster token in a CI secret. The built-in `hashicorp-vault-fetch-secrets` action reads stored values (KV) only. It cannot request dynamic credentials like these.

## Prerequisites

You need all of this in place before the action can work.

1. **Vault runs inside the same cluster, or can reach the cluster API.** Vault's service account creates the tokens.
2. **The Kubernetes secrets engine is enabled and configured** (for example at `kubernetes/`). When Vault runs in the cluster, `vault write -f <mount>/config` is enough.
3. **One Vault role per environment**, tied to a single namespace and service account:
   ```
   vault write <mount>/roles/<name> allowed_kubernetes_namespaces=<namespace> service_account_name=<sa> token_default_ttl=15m token_max_ttl=30m
   ```
4. **In every target namespace:** a service account (the one the role names) with only the rights a deploy needs, and a Role that lets Vault's service account create tokens for it:
   ```
   rules: serviceaccounts get (resourceNames: <sa>); serviceaccounts/token create (resourceNames: <sa>)
   ```
   Bind that Role to Vault's service account.
5. **An AppRole for the pipeline** whose policy may call the creds path and nothing wider:
   ```
   path "<mount>/creds/*" { capabilities = ["update"] }
   ```
6. **Unify values:** the AppRole role ID as a property, the secret ID as a secret, the cluster address and its CA certificate (base64) as properties.

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `vault-addr` | required | Vault address |
| `role-id` | required | AppRole role ID (not secret on its own) |
| `secret-id` | required | AppRole secret ID, pass it from `secrets` |
| `k8s-role` | required | Vault Kubernetes role, for example `my-k8s-role` |
| `namespace` | required | Namespace the token is for. Vault refuses one the role does not allow |
| `server` | required | Kubernetes API server URL |
| `ca-cert` | required | Cluster CA certificate, base64 |
| `k8s-mount` | `kubernetes` | Where the Kubernetes secrets engine is mounted |
| `ttl` | empty | Lifetime to ask for, for example `10m`. Empty uses the role default |
| `tls-server-name` | empty | Name to check in the API certificate when you reach it by an address that is not on it |
| `vault-ca-cert` | empty | PEM certificate to trust when Vault uses a private CA or sits behind a proxy |
| `vault-namespace` | empty | Vault Enterprise namespace. Leave empty for open source Vault |
| `kubeconfig-path` | `.kube/config` | Where to write the kubeconfig, relative to the workspace |
| `verify` | `true` | `false` skips the access check (`can-i list pods`) |

## Outputs

| Output | Meaning |
|---|---|
| `kubeconfig` | Absolute path of the kubeconfig. Set `KUBECONFIG` to it in later steps |
| `lease-seconds` | How long Vault says the token lives |

## Example

```yaml
jobs:
  deploy:
    environment: DIT          # the environment holds NAMESPACE as a key
    steps:
      - id: login
        uses: cloudbees-io/unify-custom-actions/vault-k8s-login@v0.9.1
        with:
          vault-addr: ${{ vars.VAULT_ADDR }}
          role-id: ${{ vars.VAULT_ROLE_ID }}
          secret-id: ${{ secrets.VAULT_SECRET_ID }}
          k8s-role: my-k8s-role
          namespace: ${{ vars.NAMESPACE }}
          server: ${{ vars.K8S_SERVER }}
          ca-cert: ${{ vars.K8S_CA }}
      - uses: docker://alpine/k8s:1.35.9
        shell: sh
        env:
          KUBECONFIG: ${{ steps.login.outputs.kubeconfig }}
        run: kubectl get pods
```

A job cannot mix `uses` steps and plain script steps in Unify, so the second step above also uses an image.

## How it works
1. Signs in with the AppRole (the secret goes in through standard input, not the command line).
2. Asks `<mount>/creds/<k8s-role>` for a token for `namespace`.
3. Revokes the Vault sign-in token straight away, because it is not needed any more.
4. Writes the kubeconfig with a here-document (the token is never in a command line) with mode 600.
5. Checks that the token can list pods in the namespace.

## Security notes
- The Kubernetes token is written to the kubeconfig in the job workspace. Do not upload or publish the workspace. It expires with its lease.
- The token is not an output and is not printed. Unify masks values that come from `secrets`.
- Keep the Vault role to one namespace and the service account to the rights a deploy needs. A DIT token should not work in PROD, and the lab test shows it does not.
- Pin the action to a tag or a commit, not a branch.

## Limits
- The Kubernetes engine must be able to create tokens: Vault needs network access to the cluster API.
- The token lifetime is fixed by Vault (`token_max_ttl` on the role). A job that runs longer than that needs a second call.
- No AWS, Azure or other dynamic engines yet. KV values are read with the built-in Vault action.
- A private CA or proxy in front of Vault: the `vault-ca-cert` input is there but untested.
- The `alpine/k8s` image tag is fixed in the action. Keep `kubectl` within one minor version of the cluster.

## Tested
See the [testing status](../docs/testing-status.md).
