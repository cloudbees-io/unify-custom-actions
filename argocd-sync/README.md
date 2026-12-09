# argocd-sync-action

A Cloudbees Unify action that **deploys through Argo CD and proves the result**. It talks to the Argo CD REST API with `curl` and `jq` (no CLI download) and can, in one step:

- sync one or more applications, or only wait for apps that auto-sync after a git push
- wait until each app is **Synced and Healthy**, failing with Argo CD's real reason when it is not
- **verify the live image** against the approved one, and keep waiting until the new image is the one running
- **roll back** a failed manual-sync app
- **register the deployed artifact** in Unify and **publish evidence** with the real values

## Operations
| `operation` | What it does |
|---|---|
| `sync` (default) | Triggers a sync (optionally at a `revision`), then waits for the operation and for health |
| `wait` | Does not sync. Waits until the app is Synced and Healthy, optionally on a specific commit. Use after a GitOps commit to an auto-sync app |
| `status` | Reads the status once and fails if the app is not Synced and Healthy (a drift check) |

## One-step deploy (recommended)
```yaml
- id: argocd
  uses: <org>/argocd-sync-action@<version>
  with:
    server-url: https://<your-argocd-url>
    token: ${{ secrets.ARGOCD_TOKEN }}
    app-name: <your-app>               # or app-names: app-a,app-b,app-c
    operation: sync                    # wait for auto-sync apps, status for a drift check
    revision: <git-commit-sha>         # optional
    expected-image: <repo/image:tag>   # optional live-image check
    rollback-on-failure: "true"        # manual-sync apps only
    register-deployed-artifact: "true"
    artifact-id: ${{ <artifact id from the release manifest> }}
    target-environment: <unify environment>
    publish-evidence: "true"
    evidence-details: |
      - Environment: <env>
      - Image: <repo/image:tag>
```

## Inputs (main ones)
`server-url`, `token` (secret), `app-name` / `app-names`, `operation`, `revision`, `expected-image`, `rollback-on-failure`, `register-deployed-artifact`, `artifact-id`, `target-environment`, `labels`, `publish-evidence`, `evidence-title`, `evidence-details`, `prune`, `force`, `dry-run`, `refresh`, `helm-parameters`, `wait`, `wait-for-health`, `fail-on-error`, `timeout-seconds`, `poll-seconds`, `ca-cert`, `insecure-skip-tls-verify`. All descriptions and defaults are in `action.yaml`.

## Outputs
`succeeded`, `result` (succeeded, failed, timeout, requested), `sync-status`, `health-status`, `operation-phase`, `revision`, `message`, `results` (JSON array, one entry per app), `image-verified`, `rolled-back`, `rollback-note`, `evidence`.

## Behaviors worth knowing
- **Real failure reasons.** A Degraded app or a timeout reports the unhealthy resource and Argo CD's message, for example `Deployment/app Degraded: ... exceeded its progress deadline`. Set `progressDeadlineSeconds` on the Deployment so a stuck rollout is reported quickly.
- **No false failures.** It trusts only an operation that started after the sync was requested, and treats Degraded as a failure only once the app is Synced.
- **Helm parameters before the sync.** `helm-parameters` is a JSON array such as `[{"name":"version","value":"1.5.0","forceString":true},{"name":"strategy","value":"rolling"}]`. With `operation: sync` the action first reads the application, replaces the parameters with the same name (keeps the others), writes the merged list with a merge patch, and only then requests the sync. Use it when the release, not a Git commit, decides the version. The token needs the `update` permission on the application, and the Argo CD project must allow the application to be changed. It is refused with a clear message when the operation is not `sync`, when the value is not a JSON array of objects with a text `name` and a text `value`, or when Argo CD refuses the patch; it is skipped in a dry run. This is an imperative change to the application: a Git commit of the version is the GitOps way.
- **Rollback when every deploy has the same git revision.** A release that sets Helm parameters (`helm-parameters`) changes the version without a git commit, so all history entries share one git revision. When the sync that just ran added the newest history entry, the rollback goes back to the entry before it (by history id) even if the revisions are equal. Otherwise it keeps the older rule: the last entry with a different git revision. The rollback still needs manual sync and the `sync` permission on the application.
- **Live image check (version-aware wait).** When `expected-image` is set, Synced and Healthy is not enough: the action keeps polling until a live container runs exactly that image, and ends as `timeout` with "the new image never appeared" if it does not. If the live workload cannot be read it fails at once with the reason. Do not pass a value that came from a secret: Unify masks secrets as `***` inside text, which is rejected (the error shows the value). Reads the live Deployments, StatefulSets and DaemonSets through Argo CD and requires a container running exactly `expected-image`. It checks the image reference (tag), not the pod's digest.
- **Rollback.** Rolls back to the last earlier entry in the app history. Argo CD refuses a rollback while auto-sync is on, so it is skipped for such apps. The result stays `failed` (the job still fails), the app is healthy again, and the failed change **remains in git until you revert it**.
- **Several apps.** Processed in order; stops at the first one that fails. Each app's outcome is in `results`.
- **Register and evidence.** Registration happens only when the result is `succeeded`. Evidence is published in every case, including failures: a table, a link to the Argo CD app, the reason, the image check and, after a rollback, the state when it failed plus the state afterwards.
- **Labels.** Registered deployments always get `mechanism=argocd`. Add your own with `labels` (comma-separated, at most 20 labels of 20 characters, accepted by register-deployed-artifact@v2). Unify keeps labels per artifact version, so they add up across environments: use labels that are true for the whole version.
- **Private CA and proxy (Edge Runner).** For a private CA, either pass its PEM text in `ca-cert`, or let the Edge Runner mount a trust bundle (`trust_bundle` in the runner's `config.yaml`). A certificate that is not trusted is reported as such (`curl error 60`) with the fix. Proxy settings are read from `http_proxy`, `https_proxy`, `no_proxy` and `all_proxy`; the uppercase forms are copied to lowercase when the lowercase ones are not set (curl ignores an uppercase `HTTP_PROXY` for plain http). Only the variable names are logged, never the values, because a proxy URL may carry credentials. Tested against a private CA and a logging proxy, and in Alpine with a read-only CA bundle mounted like `trust_bundle` does. The runner's own handling of these settings follows the Edge Runner documentation and has not yet been tested on a real Edge Runner.
- **Security.** Use a scoped token (an Argo CD project role with `get` and `sync` on the project's apps), not the admin login. The token is never printed. TLS verification is on by default; pass a private CA with `ca-cert`. `HTTPS_PROXY` / `NO_PROXY` are honored. For a private Argo CD run the job on an Edge Runner.

## Tests
`tests/run_tests.sh` runs 82 checks against a mock Argo CD API (success, failures, Degraded, timeout, stale Degraded, auth errors, bad inputs, wait and status modes, version-aware wait, labels, rollback, multi-app, evidence, registration). It has also been run against a real Argo CD and in real Unify releases (dev and prod, a real rollout, and a prod failure that rolled back)..

`tests/net_tests.sh` runs 19 more checks for the private CA and the proxy (needs `openssl` and `python3`; it starts a mock Argo CD, an HTTPS front with a throwaway CA and a logging proxy on local ports, and stops them afterwards).

## Not covered yet
Pod-level digest verification (needs the project to allow ReplicaSet and Pod visibility), a prebuilt image so runners install nothing at run time, and a test on a real Edge Runner with a corporate proxy and a trust bundle configured.

## Credits
Ideas for the version-matched wait, the Argo CD link and the evidence layout were inspired by a proof-of-concept action by Stu Brown.
