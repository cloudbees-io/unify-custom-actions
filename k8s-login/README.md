# k8s-login

Writes a kubeconfig for a cluster from a server address, a CA certificate and a service account token, then checks that the login works. Later steps read the kubeconfig path this action returns. It replaces the cluster-login script that deploy workflows copy.

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `server` | required | Kubernetes API server URL |
| `ca-cert` | required | CA certificate, base64 (the `certificate-authority-data` value) |
| `token` | required | Service account token, pass it from `secrets` |
| `tls-server-name` | empty | Name to check in the server certificate, for when you reach the API by an address that is not on the certificate |
| `namespace` | `default` | Default namespace in the kubeconfig |
| `kubeconfig-path` | `.kube/config` | Where to write the file, relative to the workspace |
| `verify` | `true` | `false` skips the access check |

## Outputs

| Output | Meaning |
|---|---|
| `kubeconfig` | Absolute path of the kubeconfig |

## Example

```yaml
- id: login
  uses: cloudbees-io/unify-custom-actions/k8s-login@v0.9.1
  with:
    server: ${{ vars.K8S_SERVER }}
    ca-cert: ${{ vars.K8S_CA }}
    token: ${{ secrets.K8S_TOKEN }}
    namespace: my-namespace
- uses: docker://alpine/k8s:1.35.9
  shell: sh
  env:
    KUBECONFIG: ${{ steps.login.outputs.kubeconfig }}
  run: kubectl get pods
```

## Security notes
- The token is written to the kubeconfig file inside the job workspace. The file is created with mode 600 and is not printed. Do not upload or publish the workspace.
- Use a namespace-scoped service account with the minimum rights, not a cluster admin.
- The token comes from a secret, so the platform can mask it. This action does not add its own masking.
- Prefer short-lived credentials (for example OIDC with your cloud provider) over long-lived tokens for production.

## Limits
- It does not support client certificates, cloud-provider login (EKS, GKE, AKS) or exec plugins. Add your own step for those.
- The runner must be able to reach the API server address.
- The `kubectl` version is fixed by the image tag `alpine/k8s:1.35.9`. Keep it within one minor version of the cluster.

## Tested
See the [testing status](../docs/testing-status.md).
