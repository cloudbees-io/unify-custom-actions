# k8s-lock

A simple deploy lock kept in a Kubernetes ConfigMap, so two runs do not deploy to the same place at once. Unify has no built-in concurrency lock, so a deploy workflow takes this lock first and releases it at the end.

## How it works
- The lock is a ConfigMap called `lock-<name>` in the namespace you choose, with the holder and the start time.
- `acquire` creates the ConfigMap. The create is atomic, so only one run can succeed while it does not exist.
- `release` removes it, but only if the holder matches (unless `force` is set).
- A lock older than `stale-after-seconds` (default 2 hours) is treated as left behind by a crashed run and is taken over.

## Operations and inputs

| Input | Default | Meaning |
|---|---|---|
| `operation` | required | `acquire`, `release` or `status` |
| `name` | required | Lock name, for example the environment |
| `namespace` | `default` | Namespace of the ConfigMap |
| `holder` | the run id | Who holds the lock |
| `wait-seconds` | `0` | How long acquire waits for a held lock. 0 fails at once |
| `poll-seconds` | `5` | Seconds between attempts |
| `stale-after-seconds` | `7200` | Age after which a lock is taken over. 0 means never |
| `force` | `false` | Release a lock that someone else holds |
| `kubeconfig` | empty | Kubeconfig path, for example from `k8s-login` |

Outputs: `acquired` (`true` or `false`) and `holder`.

## Example

```yaml
steps:
  - id: login
    uses: cloudbees-io/unify-custom-actions/k8s-login@v0.9.1
    with: { server: "${{ vars.K8S_SERVER }}", ca-cert: "${{ vars.K8S_CA }}", token: "${{ secrets.K8S_TOKEN }}", namespace: my-namespace }
  - name: Take the deploy lock (wait up to 10 minutes)
    uses: cloudbees-io/unify-custom-actions/k8s-lock@v0.9.1
    with: { operation: acquire, name: prod, namespace: my-namespace, wait-seconds: "600", kubeconfig: "${{ steps.login.outputs.kubeconfig }}" }
  # ... deploy steps ...
  - name: Release the lock
    if: ${{ always() }}
    uses: cloudbees-io/unify-custom-actions/k8s-lock@v0.9.1
    with: { operation: release, name: prod, namespace: my-namespace, kubeconfig: "${{ steps.login.outputs.kubeconfig }}" }
```

## Limits and safety
- It is a cooperative lock: it only works if every deploy workflow takes it. It is not a security control, and anyone with ConfigMap rights can delete it.
- The deploy service account needs create, get, delete on ConfigMaps in the lock namespace. Nothing else reads or changes the ConfigMap.
- If a run is cancelled without reaching the release step, the lock stays until it becomes stale. Put the release step in `if: ${{ always() }}`, and choose `stale-after-seconds` longer than your longest deploy.
- Two runs that both find a stale lock may race; at most one of them gets the lock.
- Run time is measured on the runner and the cluster clock is not used, so runner clocks should be roughly in step.

## Tested
See the [testing status](../docs/testing-status.md).
