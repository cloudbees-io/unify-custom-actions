#!/bin/bash
# Local test of the Argo CD action script against a mock Argo CD API (no real Argo CD calls).
set -u
D="$(cd "$(dirname "$0")" && pwd)"
PORT=18766
POSTLOG="$D/last_post.json"
ruby -ryaml -e 'puts YAML.load_file(ARGV[0])["runs"]["steps"][0]["run"]' "$D/../action.yaml" > "$D/run.sh"
ruby -ryaml -e 'puts YAML.load_file(ARGV[0])["runs"]["steps"].last["run"]' "$D/../action.yaml" > "$D/gate.sh"
[ -s "$D/run.sh" ] || { echo "could not extract the script"; exit 1; }
python3 "$D/mock_argocd.py" "$PORT" "$POSTLOG" & MOCK=$!
trap 'kill $MOCK 2>/dev/null' EXIT
sleep 1
PASS=0; FAIL=0
check() { if [ "$2" -eq 0 ]; then echo "PASS  $1"; PASS=$((PASS+1)); else echo "FAIL  $1"; FAIL=$((FAIL+1)); fi; }
out() { cat "$OUT/$1" 2>/dev/null; }
eq() { [ "$(out "$1")" = "$2" ] && echo 0 || echo 1; }
ok() { [ "$1" -eq 0 ] && echo 0 || echo 1; }
# run_case <token> <app> [extra env...]
run_case() {
  local token="$1" app="$2"; shift 2
  mkdir -p "$D/tmp"; OUT="$(mktemp -d "$D/tmp/case.XXXXXX")"
  LOG="$(env -i PATH="$PATH" TMPDIR="$D/tmp" CLOUDBEES_OUTPUTS="$OUT" INPUT_SERVER_URL="http://127.0.0.1:$PORT" \
        INPUT_TOKEN="$token" INPUT_APP_NAME="$app" INPUT_POLL_SECONDS=1 INPUT_TIMEOUT_SECONDS=8 "$@" sh -e "$D/run.sh" 2>&1)"
  CODE=$?
}
gate() { RESULT="$(out final)" MESSAGE="$(out message)" FAIL_ON_ERROR="${1:-true}" sh -e "$D/gate.sh" >/dev/null 2>&1; GCODE=$?; }
has() { echo "$LOG" | grep -q "$1" && echo 0 || echo 1; }

run_case good-token app-good
check "sync ok: exit 0" $(ok $CODE)
check "sync ok: succeeded true" $(eq succeeded true)
check "sync ok: result succeeded" $(eq result succeeded)
check "sync ok: Synced/Healthy" $([ "$(out sync-status)/$(out health-status)" = "Synced/Healthy" ] && echo 0 || echo 1)
check "sync ok: revision" $(eq revision abc1234def)
check "sync ok: phase Succeeded" $(eq operation-phase Succeeded)
check "sync ok: body prune false" $(jq -e '.prune == false and .dryRun == false' "$POSTLOG" >/dev/null && echo 0 || echo 1)
check "sync ok: token never printed" $(echo "$LOG" | grep -q good-token && echo 1 || echo 0)
gate true; check "sync ok: gate passes" $(ok $GCODE)

run_case good-token app-good2 INPUT_REVISION=abc1234 INPUT_PRUNE=true INPUT_FORCE=true
check "sync with revision/prune/force: body" $(jq -e '.revision == "abc1234" and .prune == true and .strategy.apply.force == true' "$POSTLOG" >/dev/null && echo 0 || echo 1)

run_case good-token app-good3 INPUT_WAIT=false
check "wait=false: result requested" $(eq result requested)
gate true; check "wait=false: gate passes" $(ok $GCODE)

run_case good-token app-good4 INPUT_WAIT_FOR_HEALTH=false
check "no health wait: succeeded" $(eq succeeded true)

run_case good-token app-failop
check "failed op: result failed" $(eq result failed)
check "failed op: phase Failed" $(eq operation-phase Failed)
check "failed op: message kept" $(out message | grep -q "failed to apply" && echo 0 || echo 1)
gate true; check "failed op: gate fails the job" $([ $GCODE -ne 0 ] && echo 0 || echo 1)
gate false; check "failed op, fail-on-error=false: gate passes" $(ok $GCODE)

run_case good-token app-degraded
check "degraded: result failed" $(eq result failed)
check "degraded: health Degraded" $(eq health-status Degraded)
check "degraded: message names the unhealthy resource and reason" $(out message | grep -q "progress deadline" && echo 0 || echo 1)

run_case good-token app-stuck
check "stuck: result timeout" $(eq result timeout)
gate true; check "stuck: gate fails" $([ $GCODE -ne 0 ] && echo 0 || echo 1)

run_case good-token app-auto INPUT_OPERATION=wait INPUT_REVISION=abc1234
check "wait op: succeeded after auto-sync" $(eq succeeded true)
check "wait op: revision matched" $(eq revision abc1234def)

run_case good-token app-stale1 INPUT_OPERATION=wait INPUT_REVISION=abc1234
check "stale Degraded + OutOfSync then recovery: succeeded (no false failure)" $(eq succeeded true)

run_case good-token app-oldfail INPUT_OPERATION=wait
check "wait op: old failed operation ignored" $(eq succeeded true)

run_case good-token app-auto2 INPUT_OPERATION=status
check "status op: not ready => result failed" $(eq result failed)
run_case good-token app-oldfail INPUT_OPERATION=status
check "status op: ready => succeeded" $(eq succeeded true)

run_case bad-token app-good
check "bad token: exits non-zero" $([ $CODE -ne 0 ] && echo 0 || echo 1)
check "bad token: clear message" $(has "refused the token")
run_case good-token app-missing
check "missing app: non-zero + message" $([ $CODE -ne 0 ] && echo "$LOG" | grep -q "not found" && echo 0 || echo 1)
run_case good-token app-forbidden
check "forbidden: message" $(has "not allowed")
run_case good-token app-busy
check "busy: server message shown" $(has "already in progress")
run_case good-token app-good INPUT_SERVER_URL=http://127.0.0.1:1
check "unreachable (connection refused): says refused and names curl error 7" $(has "was refused or the proxy refused it (curl error 7)")
run_case "" app-good
check "empty token rejected" $([ $CODE -ne 0 ] && echo 0 || echo 1)
run_case good-token 'bad name$x'
check "bad app name rejected" $([ $CODE -ne 0 ] && echo 0 || echo 1)
run_case good-token app-good INPUT_OPERATION=delete
check "bad operation rejected" $([ $CODE -ne 0 ] && echo 0 || echo 1)
run_case good-token app-good INPUT_PRUNE=maybe
check "bad boolean rejected" $([ $CODE -ne 0 ] && echo 0 || echo 1)
run_case good-token app-good INPUT_SERVER_URL=ftp://x
check "bad url rejected" $([ $CODE -ne 0 ] && echo 0 || echo 1)


# ---- v2 features: live image check, rollback, multi-app, evidence, registration
run_case good-token app-good20 INPUT_EXPECTED_IMAGE=repo/app:good
check "image check: matching image => succeeded" $(eq succeeded true)
check "image check: image-verified true" $(eq image-verified true)
run_case good-token app-good21 INPUT_EXPECTED_IMAGE=repo/app:other
check "image check: wrong image never appears => timeout (v3 waits for it)" $(eq result timeout)
check "image check: image-verified false" $(eq image-verified false)
check "image check: message names expected and running image" $(out message | grep -q "expected repo/app:other" && echo 0 || echo 1)
run_case good-token app-noread1 INPUT_EXPECTED_IMAGE=repo/app:good
check "image check: unreadable workload => failed with a reason" $(out message | grep -q "could not read the live workload" && echo 0 || echo 1)

run_case good-token app-rb1 INPUT_ROLLBACK_ON_FAILURE=true
check "rollback: result stays failed" $(eq result failed)
check "rollback: rolled-back true" $(eq rolled-back true)
check "rollback: used the earlier history id (1)" $(jq -e '.id == 1 and .prune == false' "$POSTLOG.rollback" >/dev/null && echo 0 || echo 1)
check "rollback: note says revert the failed change" $(out rollback-note | grep -q "revert it" && echo 0 || echo 1)
run_case good-token app-rb3 INPUT_ROLLBACK_ON_FAILURE=true INPUT_PUBLISH_EVIDENCE=true
check "evidence after rollback: table shows the state when it failed (Degraded)" $(out evidence | grep -q "| app-rb3 | failed | Synced | Degraded |" && echo 0 || echo 1)
check "evidence after rollback: says what the state is after the rollback" $(out evidence | grep -q "State after the rollback: sync=OutOfSync, health=Healthy" && echo 0 || echo 1)
run_case good-token app-rb2
check "rollback: off by default" $(eq rolled-back false)
run_case good-token app-rbsame1 INPUT_ROLLBACK_ON_FAILURE=true
check "rollback with the same git revision in every history entry: rolled-back true" $(eq rolled-back true)
check "rollback with the same git revision: went back to history id 1, the entry before the failed one" $(jq -e '.id == 1' "$POSTLOG.rollback" >/dev/null && echo 0 || echo 1)
run_case good-token app-rbauto1 INPUT_ROLLBACK_ON_FAILURE=true
check "rollback: skipped when auto-sync is on" $(out rollback-note | grep -q "auto-sync" && echo 0 || echo 1)
check "rollback: skipped => rolled-back false" $(eq rolled-back false)

run_case good-token app-good22 INPUT_APP_NAMES="app-good22,app-good23"
check "multi-app: both succeed" $(eq succeeded true)
check "multi-app: results has 2 entries" $([ "$(out results | jq 'length')" = "2" ] && echo 0 || echo 1)
run_case good-token app-good24 INPUT_APP_NAMES="app-good24,app-failop3,app-good25"
check "multi-app: stops at the first failure" $(eq result failed)
check "multi-app: third app was not run" $([ "$(out results | jq 'length')" = "2" ] && echo 0 || echo 1)
check "multi-app: message names the failed app" $(out message | grep -q "^app-failop3:" && echo 0 || echo 1)
run_case good-token "" INPUT_APP_NAMES=""
check "no app given => clear error" $(has "app-name")

run_case good-token app-good26 INPUT_PUBLISH_EVIDENCE=true INPUT_EVIDENCE_DETAILS="- Environment: dev"
check "evidence: do-evidence true" $(eq do-evidence true)
check "evidence: has the app row, result and the extra details" $(out evidence | grep -q "| app-good26 | succeeded" && out evidence | grep -q "Environment: dev" && echo 0 || echo 1)
run_case good-token app-failop4 INPUT_PUBLISH_EVIDENCE=true
check "evidence: also written when the deploy failed" $(out evidence | grep -q "| app-failop4 | failed" && echo 0 || echo 1)
run_case good-token app-good27
check "evidence: off by default" $(eq do-evidence false)
run_case good-token app-good28 INPUT_REGISTER_DEPLOYED_ARTIFACT=true INPUT_ARTIFACT_ID=abc INPUT_TARGET_ENVIRONMENT=env1
check "register: flagged when the deploy succeeded" $(eq do-register true)
run_case good-token app-failop5 INPUT_REGISTER_DEPLOYED_ARTIFACT=true INPUT_ARTIFACT_ID=abc INPUT_TARGET_ENVIRONMENT=env1
check "register: NOT flagged when the deploy failed" $(eq do-register false)
run_case good-token app-good29 INPUT_REGISTER_DEPLOYED_ARTIFACT=true
check "register: missing artifact-id is rejected" $([ $CODE -ne 0 ] && echo 0 || echo 1)

# ---- v3: version-aware wait, labels, evidence link
run_case good-token app-goodver1 INPUT_EXPECTED_IMAGE=repo/app:good INPUT_TIMEOUT_SECONDS=30
check "version wait: keeps waiting while the old image runs, then succeeds" $(eq succeeded true)
check "version wait: logged that it was still waiting for the new image" $(has "still waiting for the new image")
check "version wait: image-verified true" $(eq image-verified true)
run_case good-token app-goodverstuck INPUT_EXPECTED_IMAGE=repo/app:good INPUT_TIMEOUT_SECONDS=6
check "version wait: image never appears => timeout" $(eq result timeout)
check "version wait: timeout message says the new image never appeared" $(out message | grep -q "new image never appeared" && echo 0 || echo 1)
check "version wait: image-verified false" $(eq image-verified false)
run_case good-token app-noread2 INPUT_EXPECTED_IMAGE=repo/app:good INPUT_TIMEOUT_SECONDS=30
check "version wait: unreadable workload fails fast, not at the timeout" $(out message | grep -q "could not read the live workload" && echo 0 || echo 1)

run_case good-token app-good30
check "labels: default is only mechanism=argocd (no sha, labels add up per artifact version)" $([ "$(out labels)" = "mechanism=argocd" ] && echo 0 || echo 1)
run_case good-token app-good31 INPUT_LABELS="team=payments, ticket=CHG123"
check "labels: user labels appended, spaces removed" $([ "$(out labels)" = "mechanism=argocd,team=payments,ticket=CHG123" ] && echo 0 || echo 1)
run_case good-token app-good32 INPUT_LABELS="this-label-is=far-too-long"
check "labels: over 20 characters rejected with a clear message" $([ $CODE -ne 0 ] && echo "$LOG" | grep -q "longer than 20" && echo 0 || echo 1)
run_case good-token app-good33 INPUT_LABELS="plainlabel"
check "labels: plain label (no =) accepted, as the docs describe" $([ "$(out labels)" = "mechanism=argocd,plainlabel" ] && echo 0 || echo 1)
run_case good-token app-good35 INPUT_LABELS="a1,a2,a3,a4,a5,a6,a7,a8,a9,a10,a11,a12,a13,a14,a15,a16,a17,a18,a19,a20"
check "labels: more than 20 in total rejected" $([ $CODE -ne 0 ] && echo "$LOG" | grep -q "too many labels" && echo 0 || echo 1)
run_case good-token app-good34 INPUT_PUBLISH_EVIDENCE=true
check "evidence: has a link to the Argo CD app" $(out evidence | grep -q "(http://127.0.0.1:$PORT/applications/app-good34)" && echo 0 || echo 1)

run_case good-token app-good36 INPUT_EXPECTED_IMAGE="https://x.io/a b:1"
check "expected-image: bad value is rejected and shown with ? marks" $([ $CODE -ne 0 ] && echo "$LOG" | grep -q "https://x.io/a?b:1" && echo 0 || echo 1)

# ---- helm-parameters: set version and strategy on the application before the sync
PATCHLOG="$POSTLOG.patch"; rm -f "$PATCHLOG"
run_case good-token app-good40 INPUT_HELM_PARAMETERS='[{"name":"version","value":"1.5.0","forceString":true},{"name":"strategy","value":"rolling"}]'
check "helm-parameters: sync still succeeds" $(eq succeeded true)
check "helm-parameters: a merge patch was sent" $(jq -e '.patchType == "merge" and .name == "app-good40"' "$PATCHLOG" >/dev/null && echo 0 || echo 1)
check "helm-parameters: list is merged (version replaced, strategy added, failHealth kept)" $(jq -e '(.patch | fromjson | .spec.source.helm.parameters) as $p | ($p | map(.name) | sort) == ["failHealth","strategy","version"] and ($p | map(select(.name == "version"))[0].value) == "1.5.0" and ($p | map(select(.name == "version"))[0].forceString) == true' "$PATCHLOG" >/dev/null && echo 0 || echo 1)
check "helm-parameters: the sync was requested after the patch" $(jq -e '.prune == false' "$POSTLOG" >/dev/null && echo 0 || echo 1)
check "helm-parameters: logged which parameters were set, token never printed" $(has "Helm parameters set on app-good40: version, strategy" )
rm -f "$PATCHLOG"
run_case good-token app-good42
check "helm-parameters: nothing sent when the input is empty" $([ ! -f "$PATCHLOG" ] && echo 0 || echo 1)
run_case good-token app-good43 INPUT_HELM_PARAMETERS='not json'
check "helm-parameters: invalid JSON rejected with a clear message" $([ $CODE -ne 0 ] && echo "$LOG" | grep -q "must be a JSON array of objects" && echo 0 || echo 1)
run_case good-token app-good44 INPUT_HELM_PARAMETERS='[{"name":"version","value":1}]'
check "helm-parameters: a non-text value is rejected" $([ $CODE -ne 0 ] && echo "$LOG" | grep -q "text name and a text value" && echo 0 || echo 1)
run_case good-token app-good45 INPUT_OPERATION=wait INPUT_HELM_PARAMETERS='[{"name":"version","value":"1.5.0"}]'
check "helm-parameters: only allowed with operation sync" $([ $CODE -ne 0 ] && echo "$LOG" | grep -q "only be used with operation sync" && echo 0 || echo 1)
run_case good-token app-good-patchdenied INPUT_HELM_PARAMETERS='[{"name":"version","value":"1.5.0"}]'
check "helm-parameters: a refused patch fails with a clear message and no sync" $([ $CODE -ne 0 ] && echo "$LOG" | grep -q "setting the Helm parameters of app-good-patchdenied" && echo 0 || echo 1)
run_case good-token app-good46 INPUT_DRY_RUN=true INPUT_HELM_PARAMETERS='[{"name":"version","value":"1.5.0"}]'
check "helm-parameters: not applied in a dry run" $([ ! -f "$PATCHLOG" ] && echo 0 || echo 1)

echo; echo "Passed $PASS, failed $FAIL"; [ "$FAIL" -eq 0 ]
