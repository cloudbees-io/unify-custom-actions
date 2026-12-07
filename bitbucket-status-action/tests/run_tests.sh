#!/bin/bash
# Local test of the Bitbucket status action script against a mock Bitbucket API (no real Bitbucket calls).
set -u
D="$(cd "$(dirname "$0")" && pwd)"
PORT=18780
REC="$D/last_request.json"
ruby -ryaml -e 'puts YAML.load_file(ARGV[0])["runs"]["steps"][0]["run"]' "$D/../action.yaml" > "$D/run.sh"
[ -s "$D/run.sh" ] || { echo "could not extract the script"; exit 1; }
if (exec 3<>/dev/tcp/127.0.0.1/$PORT) 2>/dev/null; then echo "port $PORT is already in use, stop that process first"; exit 1; fi
python3 "$D/mock_bitbucket.py" "$PORT" "$REC" & MOCK=$!
trap 'kill $MOCK 2>/dev/null; rm -rf "$D/tmp" "$D/run.sh" "$D/last_request.json"' EXIT
sleep 1
PASS=0; FAIL=0
check() { if [ "$2" -eq 0 ]; then echo "PASS  $1"; PASS=$((PASS+1)); else echo "FAIL  $1"; FAIL=$((FAIL+1)); fi; }
out() { cat "$OUT/$1" 2>/dev/null; }
eq() { [ "$(out "$1")" = "$2" ] && echo 0 || echo 1; }
ok() { [ "$1" -eq 0 ] && echo 0 || echo 1; }
bad() { [ "$1" -ne 0 ] && echo 0 || echo 1; }
has() { echo "$LOG" | grep -q -- "$1" && echo 0 || echo 1; }
hasnot() { echo "$LOG" | grep -q -- "$1" && echo 1 || echo 0; }
rec() { jq -r "$1" "$REC"; }
SHA=$(printf 'a%.0s' $(seq 1 40))
# run_case <env assignments...>; defaults describe a good Cloud call
run_case() {
  mkdir -p "$D/tmp"; OUT="$(mktemp -d "$D/tmp/case.XXXXXX")"; rm -f "$REC"
  LOG="$(env -i PATH="$PATH" TMPDIR="$D/tmp" CLOUDBEES_OUTPUTS="$OUT" \
        INPUT_SERVER_TYPE=cloud INPUT_API_URL="http://127.0.0.1:$PORT/2.0" INPUT_WORKSPACE=acme INPUT_REPOSITORY=app \
        INPUT_COMMIT="$SHA" INPUT_STATE=SUCCESSFUL INPUT_KEY=unify-ci INPUT_TOKEN=good-token INPUT_FAIL_ON_ERROR=true "$@" sh -e "$D/run.sh" 2>&1)"
  CODE=$?
}

run_case
check "cloud success: exit 0" $(ok $CODE)
check "cloud success: result posted, http 201" $(eq result posted)
check "cloud success: http-code output is 201" $(eq http-code 201)
check "cloud: path is the build statuses endpoint" $([ "$(rec .path)" = "/2.0/repositories/acme/app/commit/$SHA/statuses/build" ] && echo 0 || echo 1)
check "cloud: token sent as Bearer" $([ "$(rec .auth_scheme)" = "Bearer" ] && echo 0 || echo 1)
check "cloud: body has key and state" $([ "$(rec '.body.key + "/" + .body.state')" = "unify-ci/SUCCESSFUL" ] && echo 0 || echo 1)
check "token value is never printed" $(hasnot "good-token")

for s in INPROGRESS FAILED STOPPED; do
  run_case INPUT_STATE=$s
  check "cloud state $s posted" $([ "$(rec .body.state)" = "$s" ] && [ "$CODE" -eq 0 ] && echo 0 || echo 1)
done

run_case INPUT_DESCRIPTION='he said "hi"
second line'
check "quotes and newlines in the description are escaped (valid JSON, exit 0)" $(ok $CODE)
check "description round-trips" $([ "$(rec .body.description | head -1)" = 'he said "hi"' ] && echo 0 || echo 1)

run_case INPUT_TOKEN=expired-token
check "expired token: exit 1" $(bad $CODE); check "expired token: clear message" $(has "rejected the token (HTTP 401)")
run_case INPUT_TOKEN=readonly-token
check "read-only token: exit 1" $(bad $CODE); check "read-only token: says repository write is needed" $(has "repository write access")
run_case INPUT_REPOSITORY=missing-repo
check "missing repo: exit 1" $(bad $CODE); check "missing repo: not found message" $(has "not found (HTTP 404)")
NOSHA=$(printf 'b%.0s' $(seq 1 40))
run_case INPUT_COMMIT=$NOSHA
check "unknown commit (verify-commit on by default): exit 1" $(bad $CODE)
check "unknown commit: says the commit was not found and nothing was posted" $(has "was not found (HTTP 404)")
check "unknown commit: only the commit lookup (GET) was sent, nothing was posted" $([ "$(rec .method)" = "GET" ] && echo 0 || echo 1)
check "unknown commit: message explains the silent-accept risk" $(has "accept a status for a commit that does not exist")
run_case INPUT_COMMIT=$NOSHA INPUT_VERIFY_COMMIT=false
check "unknown commit with verify-commit false: Bitbucket accepts it (201), like the real Cloud" $([ $CODE -eq 0 ] && [ "$(out http-code)" = 201 ] && echo 0 || echo 1)
run_case INPUT_VERIFY_COMMIT=maybe
check "verify-commit must be true or false" $(has "verify-commit must be")
run_case INPUT_TOKEN=noread-token
check "verify-commit with a token that cannot read: clear message, exit 1" $([ $CODE -ne 0 ] && echo 0 || echo 1); check "message names verify-commit false as the way out" $(has "set verify-commit to false")
run_case INPUT_TOKEN=noread-token INPUT_VERIFY_COMMIT=false
check "no-read token with verify-commit false: the write is refused (403) with the write message" $(has "repository write access")
run_case
check "good run: the commit check ran before the post" $(has "exists in acme/app")
run_case INPUT_SERVER_TYPE=datacenter INPUT_API_URL="http://127.0.0.1:$PORT" INPUT_WORKSPACE= INPUT_REPOSITORY=
check "datacenter: verify-commit is skipped with a note" $(has "applies only to Bitbucket Cloud")

# Personal API token: username + token sent with Basic auth
run_case INPUT_USERNAME=me@example.com
check "basic auth success: exit 0, http 201" $([ $CODE -eq 0 ] && [ "$(out http-code)" = 201 ] && echo 0 || echo 1)
check "basic auth: scheme is Basic, not Bearer" $([ "$(rec .auth_scheme)" = "Basic" ] && echo 0 || echo 1)
check "basic auth: token and username never printed" $([ "$(echo "$LOG" | grep -c -e good-token -e me@example.com)" -eq 0 ] && echo 0 || echo 1)
run_case INPUT_USERNAME=someone@else.com
check "basic auth with the wrong username: 401 message mentions the username" $(has "username is not the account email")

# Data Center
run_case INPUT_SERVER_TYPE=datacenter INPUT_API_URL="http://127.0.0.1:$PORT" INPUT_WORKSPACE= INPUT_REPOSITORY=
check "datacenter success: exit 0, http 204" $([ $CODE -eq 0 ] && [ "$(out http-code)" = 204 ] && echo 0 || echo 1)
check "datacenter: path is /rest/build-status/1.0/commits/<sha>" $([ "$(rec .path)" = "/rest/build-status/1.0/commits/$SHA" ] && echo 0 || echo 1)
run_case INPUT_SERVER_TYPE=datacenter INPUT_API_URL="http://127.0.0.1:$PORT" INPUT_STATE=STOPPED
check "datacenter STOPPED: rejected with clear message" $([ $CODE -ne 0 ] && echo 0 || echo 1); check "datacenter STOPPED: message" $(has "does not support the state STOPPED")
run_case INPUT_SERVER_TYPE=datacenter INPUT_API_URL=
check "datacenter without api-url: clear message" $(has "set api-url")

# Input checks
run_case INPUT_STATE=BROKEN
check "bad state: clear message" $(has "state must be");
run_case INPUT_TOKEN=
check "empty token: clear message" $(has "token input is empty")
run_case INPUT_COMMIT=not-a-sha
check "bad commit: clear message" $(has "full commit sha")
run_case INPUT_KEY=$(printf 'k%.0s' $(seq 1 41))
check "key over 40 characters: clear message" $(has "longer than 40")
run_case INPUT_WORKSPACE=
check "cloud without workspace: clear message" $(has "set workspace and repository")
run_case INPUT_WORKSPACE='a/b'
check "workspace with a slash is refused" $(has "may only contain")

# Network errors
run_case INPUT_API_URL="http://127.0.0.1:1/2.0"
check "connection refused: curl error 7 message, exit 1 (works under sh -e)" $([ $CODE -ne 0 ] && echo 0 || echo 1); check "refused message" $(has "refused (curl error 7)")

# fail-on-error=false: warn, exit 0, result still failed
run_case INPUT_TOKEN=expired-token INPUT_FAIL_ON_ERROR=false
check "fail-on-error false: exit 0" $(ok $CODE); check "fail-on-error false: result output is failed" $(eq result failed); check "fail-on-error false: warning printed" $(has "Warning:")

# Proxy variables (names only)
run_case HTTPS_PROXY=http://user:secret@127.0.0.1:9
check "proxy variable names are logged, values never" $([ "$(echo "$LOG" | grep -c 'Proxy settings found')" -ge 1 ] && echo 0 || echo 1); check "proxy password is never printed" $(hasnot "secret")

echo; echo "passed: $PASS  failed: $FAIL"; [ "$FAIL" -eq 0 ]
