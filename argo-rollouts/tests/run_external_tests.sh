#!/bin/bash
# Local test of deploy-tool external (another tool such as Argo CD installs the chart). No cluster: a fake kubectl serves
# a Rollout from a file and records its calls, and a fake helm records any call and fails, so the test can prove that
# the external mode never runs helm.
set -u
D="$(cd "$(dirname "$0")" && pwd)"
PY="$D/../progressive.py"
W="$(mktemp -d "${TMPDIR:-/tmp}/aro-ext.XXXXXX")"
[ -n "$W" ] && [ -d "$W" ] || { echo "could not create a temp directory"; exit 1; }
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin" "$W/out"

cat > "$W/bin/kubectl" <<'EOF'
#!/bin/sh
echo "kubectl $*" >> "$FAKE_LOG"
case "$1 $2" in
  "get rollout") if [ -f "$FAKE_ROLLOUT" ]; then cat "$FAKE_ROLLOUT"; else exit 1; fi ;;
  *) exit 0 ;;
esac
EOF
cat > "$W/bin/helm" <<'EOF'
#!/bin/sh
echo "helm $*" >> "$FAKE_LOG"
exit 99
EOF
chmod +x "$W/bin/kubectl" "$W/bin/helm"

PASS=0; FAIL=0
check() { if [ "$2" -eq 0 ]; then echo "PASS  $1"; PASS=$((PASS+1)); else echo "FAIL  $1"; FAIL=$((FAIL+1)); fi; }
ok() { [ "$1" -eq 0 ] && echo 0 || echo 1; }
out() { cat "$W/out/$1" 2>/dev/null; }
state() { python3 -I -c "import json,sys; d=json.load(open('$W/work/.state/state.json')); print(d$1)"; }

rollout_json() { # hash phase [extra status json]
  cat > "$W/rollout.json" <<EOF
{"metadata":{"name":"monorepo-api","labels":{"delivery-strategy":"bluegreen"}},
 "spec":{"replicas":3,"template":{"spec":{"containers":[{"name":"app","env":[{"name":"VERSION","value":"1.5.0"}]}]}}},
 "status":{"currentPodHash":"$1","phase":"$2","updatedReplicas":3,"readyReplicas":3${3:-}}}
EOF
}
run() { # command [extra env...]
  local cmd="$1"; shift
  mkdir -p "$W/work"
  RUNOUT="$(cd "$W/work" && env -i PATH="$W/bin:$PATH" MODE=real DEPLOY_TOOL="${TOOL-external}" RELEASE=monorepo-api NAMESPACE=my-namespace \
    POLL_SECONDS=0.05 WATCH_TIMEOUT=3 CLOUDBEES_OUTPUTS="$W/out" FAKE_LOG="$W/log" FAKE_ROLLOUT="$W/rollout.json" "$@" python3 "$PY" "$cmd" 2>&1)"
  CODE=$?
}
fresh() { rm -rf "$W/work" "$W/log" "$W/rollout.json"; : > "$W/log"; rm -f "$W/out"/*; }
helm_calls() { grep -c "^helm " "$W/log"; }

# 1. plan from a healthy live Rollout
fresh; rollout_json h1 Healthy
run plan STRATEGY=bluegreen VERSION=1.6.0
check "plan: exit 0" $(ok $CODE)
check "plan: live version read from the Rollout (1.5.0)" $([ "$(state '["live"]')" = "1.5.0" ] && echo 0 || echo 1)
check "plan: not a first install (prev_revision external)" $([ "$(state '["prev_revision"]')" = "external" ] && echo 0 || echo 1)
check "plan: remembers the current pod hash" $([ "$(state '["prev_hash"]')" = "h1" ] && echo 0 || echo 1)
check "plan: helm was never called" $([ "$(helm_calls)" = "0" ] && echo 0 || echo 1)

# 2. plan blocked by an unfinished earlier rollout
fresh; rollout_json h1 Paused
run plan STRATEGY=bluegreen VERSION=1.6.0
check "blocked: exit 1" $([ $CODE -eq 1 ] && echo 0 || echo 1)
check "blocked: phase blocked" $([ "$(state '["phase"]')" = "blocked" ] && echo 0 || echo 1)
check "blocked: message points to the deploy tool, not helm" $(echo "$RUNOUT" | grep -q "restore the previous version in the deploy tool" && echo 0 || echo 1)
check "blocked: helm was never called" $([ "$(helm_calls)" = "0" ] && echo 0 || echo 1)

# 3. plan with no Rollout yet (first install)
fresh
run plan STRATEGY=rolling VERSION=1.0.0
check "first install: exit 0" $(ok $CODE)
check "first install: live is none and prev_revision is null" $([ "$(state '["live"]')/$(state '["prev_revision"]')" = "none/None" ] && echo 0 || echo 1)
check "first install: helm was never called" $([ "$(helm_calls)" = "0" ] && echo 0 || echo 1)

# 4. start is refused in external mode
fresh; rollout_json h1 Healthy
run start STRATEGY=bluegreen VERSION=1.6.0
check "start: refused with exit 2" $([ $CODE -eq 2 ] && echo 0 || echo 1)

# 5. watch sees the new version paused (blue/green) and asks for a decision
fresh; rollout_json h1 Healthy
run plan STRATEGY=bluegreen VERSION=1.6.0
rollout_json h2 Paused
run watch
check "watch: exit 0" $(ok $CODE)
check "watch: needs-approval true" $([ "$(out needs-approval)" = "true" ] && echo 0 || echo 1)
check "watch: state output exists" $([ -n "$(out state)" ] && echo 0 || echo 1)

# 6. decide Abort: abort is patched, the run fails on purpose, helm is not used
run decide APPROVAL_INPUTS='{"decision":"Abort"}'
check "abort: exit 1 on purpose" $([ $CODE -eq 1 ] && echo 0 || echo 1)
check "abort: the Rollout was told to abort" $(grep -q '"abort":true' "$W/log" && echo 0 || echo 1)
check "abort: note says the deploy tool must restore the version" $(echo "$RUNOUT" | grep -q "restore the previous version through the deploy tool" && echo 0 || echo 1)
check "abort: helm was never called" $([ "$(helm_calls)" = "0" ] && echo 0 || echo 1)

# 7. revert in external mode does not run helm
run revert
check "revert: exit 0" $(ok $CODE)
check "revert: note says the deploy tool restores the version" $(echo "$RUNOUT" | grep -q "the tool that deployed must restore the previous version" && echo 0 || echo 1)
check "revert: helm was never called" $([ "$(helm_calls)" = "0" ] && echo 0 || echo 1)

# 8. summary has no Helm row in external mode
run summary
check "summary: exit 0" $(ok $CODE)
check "summary: no Helm revision row" $(out markdown | grep -q "Helm revision" && echo 1 || echo 0)
check "summary: outcome says aborted by approver" $([ "$(out outcome)" = "Aborted by approver" ] && echo 0 || echo 1)
check "summary: helm was never called" $([ "$(helm_calls)" = "0" ] && echo 0 || echo 1)

# 9. regression: the normal Helm mode still asks Helm
fresh; rollout_json h1 Healthy
TOOL=helm run plan STRATEGY=bluegreen VERSION=1.6.0
check "helm mode: plan still calls helm history" $(grep -q "^helm history" "$W/log" && echo 0 || echo 1)

# 10. rerun: the version is already live with the same strategy, so watch must not wait for a new pod hash
fresh; rollout_json h1 Healthy
run plan STRATEGY=bluegreen VERSION=1.5.0
check "already live: plan exit 0" $(ok $CODE)
check "already live: state says unchanged" $([ "$(state '.get("unchanged")')" = "True" ] && echo 0 || echo 1)
run watch
check "already live: watch exit 0 without waiting for a new pod hash" $(ok $CODE)
check "already live: needs-approval false" $([ "$(out needs-approval)" = "false" ] && echo 0 || echo 1)
run summary
check "already live: outcome says no change" $([ "$(out outcome)" = "No change (already live)" ] && echo 0 || echo 1)
check "already live: not reported as promoted" $([ "$(out promoted)" = "false" ] && echo 0 || echo 1)
check "already live: helm was never called" $([ "$(helm_calls)" = "0" ] && echo 0 || echo 1)

# 11. a different strategy for the same version is not treated as already live
fresh; rollout_json h1 Healthy
run plan STRATEGY=canary VERSION=1.5.0 CANARY_STEPS=33,66
check "other strategy: not marked unchanged" $([ "$(state '.get("unchanged")')" = "None" ] && echo 0 || echo 1)

echo; echo "Passed $PASS, failed $FAIL"; [ "$FAIL" -eq 0 ]
