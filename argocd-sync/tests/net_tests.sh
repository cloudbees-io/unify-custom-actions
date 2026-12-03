#!/bin/bash
# Network tests for the Argo CD action: private CA (ca-cert) and proxy variables, against the mock Argo CD API.
# Needs: bash, python3, openssl, curl, jq, ruby (no internet and no real Argo CD).
set -u
D="$(cd "$(dirname "$0")" && pwd)"
T="$D/tmp/net"; mkdir -p "$T/certs"
MOCK=18767; TLSP=18443; PRX=18128
ruby -ryaml -e 'puts YAML.load_file(ARGV[0])["runs"]["steps"][0]["run"]' "$D/../action.yaml" > "$T/run.sh"
[ -s "$T/run.sh" ] || { echo "could not extract the script"; exit 1; }

# Throwaway PKI: a fake company CA, a server certificate for localhost, and an unrelated CA.
C="$T/certs"
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$C/ca.key" -out "$C/ca.pem" -days 2 -subj "/CN=Test Company Private CA" 2>/dev/null
openssl req -newkey rsa:2048 -nodes -keyout "$C/server.key" -out "$C/server.csr" -subj "/CN=localhost" 2>/dev/null
printf 'subjectAltName=DNS:localhost,IP:127.0.0.1\nbasicConstraints=CA:FALSE\n' > "$C/ext.cnf"
openssl x509 -req -in "$C/server.csr" -CA "$C/ca.pem" -CAkey "$C/ca.key" -CAcreateserial -out "$C/server.pem" -days 2 -extfile "$C/ext.cnf" 2>/dev/null
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$C/other.key" -out "$C/other-ca.pem" -days 2 -subj "/CN=Some Other CA" 2>/dev/null

# Refuse to run when a port is taken, so a leftover helper cannot answer in place of a fresh one.
for port in $MOCK $TLSP $PRX; do
  if lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then echo "port $port is already in use; stop the process holding it and rerun."; exit 1; fi
done
PLOG="$T/proxy.log"; : > "$PLOG"
python3 "$D/mock_argocd.py" "$MOCK" "$T/last_post.json" & P1=$!
python3 "$D/tls_front.py" "$TLSP" "127.0.0.1:$MOCK" "$C/server.pem" "$C/server.key" & P2=$!
python3 "$D/log_proxy.py" "$PRX" "$PLOG" & P3=$!
trap 'kill $P1 $P2 $P3 2>/dev/null; wait $P1 $P2 $P3 2>/dev/null' EXIT
sleep 1

PASS=0; FAIL=0
check() { if [ "$2" -eq 0 ]; then echo "PASS  $1"; PASS=$((PASS+1)); else echo "FAIL  $1"; FAIL=$((FAIL+1)); fi; }
ok() { [ "$1" -eq 0 ] && echo 0 || echo 1; }
has() { echo "$LOG" | grep -q -- "$1" && echo 0 || echo 1; }
plog() { grep -q -- "$1" "$PLOG" && echo 0 || echo 1; }
# run_case <url> [extra env...]  (status of an app that is ready, so a good connection means "succeeded")
run_case() {
  local url="$1"; shift
  : > "$PLOG"; OUT="$(mktemp -d "$T/case.XXXXXX")"
  LOG="$(env -i PATH="$PATH" TMPDIR="$T" CLOUDBEES_OUTPUTS="$OUT" INPUT_SERVER_URL="$url" INPUT_TOKEN="good-token" \
        INPUT_APP_NAME=app-oldfail INPUT_OPERATION=status INPUT_POLL_SECONDS=1 INPUT_TIMEOUT_SECONDS=8 "$@" sh -e "$T/run.sh" 2>&1)"
  CODE=$?; RESULT="$(cat "$OUT/result" 2>/dev/null)"
}
HTTPU="http://127.0.0.1:$MOCK"; HTTPSU="https://localhost:$TLSP"
CA="$(cat "$C/ca.pem")"; OTHER="$(cat "$C/other-ca.pem")"

# ---- private CA
run_case "$HTTPSU"
check "tls: no ca-cert fails" $([ $CODE -ne 0 ] && echo 0 || echo 1)
check "tls: message says the certificate is not trusted (curl error 60)" $(has "is not trusted (curl error 60)")
check "tls: message tells how to fix it (ca-cert / trust_bundle)" $(has "ca-cert")
run_case "$HTTPSU" INPUT_CA_CERT="$CA"
check "tls: company CA in ca-cert succeeds" $([ "$RESULT" = succeeded ] && echo 0 || echo 1)
run_case "$HTTPSU" INPUT_CA_CERT="$OTHER"
check "tls: an unrelated CA still fails" $([ $CODE -ne 0 ] && echo "$LOG" | grep -q "is not trusted" && echo 0 || echo 1)
run_case "$HTTPSU" INPUT_INSECURE_SKIP_TLS_VERIFY=true
check "tls: insecure-skip-tls-verify succeeds" $([ "$RESULT" = succeeded ] && echo 0 || echo 1)
check "tls: insecure mode prints a warning" $(has "TLS certificate checks are off")
check "tls: token never printed" $(echo "$LOG" | grep -q good-token && echo 1 || echo 0)

# ---- proxy
run_case "$HTTPU" http_proxy="http://127.0.0.1:$PRX"
check "proxy: lowercase http_proxy is used" $(plog "GET http://127.0.0.1:$MOCK")
check "proxy: lowercase http_proxy still succeeds" $([ "$RESULT" = succeeded ] && echo 0 || echo 1)
run_case "$HTTPU" HTTP_PROXY="http://127.0.0.1:$PRX"
check "proxy: UPPERCASE HTTP_PROXY alone is used too (the action copies it to lowercase)" $(plog "GET http://127.0.0.1:$MOCK")
check "proxy: the log says proxy settings were found, without values" $(has "Proxy settings found in the environment (values not printed): http_proxy")
run_case "$HTTPSU" HTTPS_PROXY="http://127.0.0.1:$PRX" INPUT_CA_CERT="$CA"
check "proxy: HTTPS_PROXY goes through CONNECT" $(plog "CONNECT localhost:$TLSP")
check "proxy: https through the proxy with the company CA succeeds" $([ "$RESULT" = succeeded ] && echo 0 || echo 1)
run_case "$HTTPU" HTTP_PROXY="http://127.0.0.1:$PRX" NO_PROXY=127.0.0.1
check "proxy: a host in NO_PROXY bypasses the proxy" $([ ! -s "$PLOG" ] && echo 0 || echo 1)
check "proxy: NO_PROXY case still succeeds" $([ "$RESULT" = succeeded ] && echo 0 || echo 1)
run_case "$HTTPU" http_proxy="http://127.0.0.1:1"
check "proxy: a dead proxy fails with a refused-connection message" $(has "curl error 7")
run_case "$HTTPU" HTTP_PROXY="http://someuser:s3cretpw@127.0.0.1:$PRX"
check "proxy: proxy credentials in the URL are never printed" $(echo "$LOG" | grep -q "s3cretpw" && echo 1 || echo 0)
check "proxy: a proxy URL with credentials still works" $([ "$RESULT" = succeeded ] && echo 0 || echo 1)

echo; echo "Passed $PASS, failed $FAIL"; [ "$FAIL" -eq 0 ]
