#!/usr/bin/env bash
# Unit tests for scripts/scan.sh. No dependencies besides bash; QScanner is replaced by
# tests/stub/qscanner. Run: bash tests/run.sh
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STUB="$ROOT/tests/stub/qscanner"
SARIF="$ROOT/tests/fixtures/report.sarif.json"
chmod +x "$STUB"
PASS=0
FAIL=0
CURRENT=""

t() { CURRENT="$1"; }
ok() { PASS=$((PASS + 1)); }
ko() { FAIL=$((FAIL + 1)); echo "FAIL [$CURRENT] $1"; [ -f "${T:-}/log" ] && sed 's/^/    | /' "$T/log"; }
check() { local desc="$1"; shift; if "$@"; then ok; else ko "$desc"; fi; }

# run_scan VAR=value ... : runs scan.sh in a clean environment with sensible defaults.
run_scan() {
  T="$(mktemp -d)"
  mkdir -p "$T/stub" "$T/runner"
  : > "$T/output"
  env -i PATH="$PATH" HOME="$T" RUNNER_TEMP="$T/runner" GITHUB_OUTPUT="$T/output" \
    STUB_DIR="$T/stub" QSCANNER_BIN="$STUB" IN_SCAN_TYPES=sca,secret \
    "$@" bash "$ROOT/scripts/scan.sh" > "$T/log" 2>&1
  STATUS=$?
}
output() { sed -n "s/^$1=//p" "$T/output"; }
calls() { cat "$T/stub/calls" 2>/dev/null || echo 0; }
args() { tr '\n' ' ' < "$T/stub/args.${1:-1}"; }
envof() { sed -n "s/^$2=//p" "$T/stub/env.$1"; }
has() { [[ " $(args "${2:-1}") " == *" $1 "* ]]; }
hasnt() { ! has "$@"; }
eq() { [ "$1" = "$2" ] || { echo "    expected '$2', got '$1'"; return 1; }; }

# ------------------------------------------------------------------------------------------------------------
t "auto without credentials -> inventory-only code scan of ."
run_scan IN_MODE=auto
check "exit 0" eq "$STATUS" 0
check "mode inventory-only" has "--mode inventory-only"
check "code command" has "code"
check "target . last" eq "$(tail -n 1 "$T/stub/args.1")" .
check "secret dropped offline" has "--scan-types sca"
check "warns about secret" grep -q "Scan type 'secret' needs credentials" "$T/log"
check "no credentials passed" eq "$(envof 1 QUALYS_CLIENT_ID)/$(envof 1 QUALYS_ACCESS_TOKEN)" "/"
check "no report-format offline" hasnt "--report-format"
check "no pod flag" hasnt "--pod"
check "no fail" eq "$(output fail-rc)" ""

t "auto with OAuth -> get-report, creds only via env"
run_scan IN_MODE=auto IN_CLIENT_ID=cid IN_CLIENT_SECRET=csecret IN_POD=US1
check "get-report" has "--mode get-report"
check "sarif report" has "--report-format table,json,sarif"
check "pod" has "--pod US1"
check "no secret on cmdline" hasnt "csecret"
check "client id in env" eq "$(envof 1 QUALYS_CLIENT_ID)" cid
check "secret in env" eq "$(envof 1 QUALYS_CLIENT_SECRET)" csecret

t "QUALYS_* env used when inputs are empty"
run_scan QUALYS_ACCESS_TOKEN=envtok QUALYS_POD=EU1
check "get-report" has "--mode get-report"
check "pod from env" has "--pod EU1"
check "token passed" eq "$(envof 1 QUALYS_ACCESS_TOKEN)" envtok

t "inventory-only with access token -> token passed, secret kept"
run_scan IN_MODE=inventory-only IN_ACCESS_TOKEN=tok IN_POD=US1
check "exit 0" eq "$STATUS" 0
check "inventory-only" has "--mode inventory-only"
check "secret kept" has "--scan-types sca,secret"
check "pod" has "--pod US1"
check "token passed" eq "$(envof 1 QUALYS_ACCESS_TOKEN)" tok
check "no report-format" hasnt "--report-format"

t "inventory-only with OAuth fails with 61 -> access token fallback"
run_scan IN_MODE=inventory-only IN_CLIENT_ID=cid IN_CLIENT_SECRET=cs IN_ACCESS_TOKEN=tok IN_POD=US1 STUB_RCS="61 0"
check "two runs" eq "$(calls)" 2
check "first run OAuth only" eq "$(envof 1 QUALYS_CLIENT_ID)/$(envof 1 QUALYS_ACCESS_TOKEN)" "cid/"
check "second run token only" eq "$(envof 2 QUALYS_ACCESS_TOKEN)/$(envof 2 QUALYS_CLIENT_ID)" "tok/"
check "no fail" eq "$(output fail-rc)" ""

t "inventory-only with credentials but no pod drops secret"
run_scan IN_MODE=inventory-only IN_ACCESS_TOKEN=tok
check "exit 0" eq "$STATUS" 0
check "secret dropped" has "--scan-types sca"

t "secret only without credentials is rejected"
run_scan IN_MODE=inventory-only IN_SCAN_TYPES=secret
check "exit 2" eq "$STATUS" 2
check "qscanner not run" eq "$(calls)" 0

t "OAuth fails with 1 -> access token fallback"
run_scan IN_CLIENT_ID=cid IN_CLIENT_SECRET=cs IN_ACCESS_TOKEN=tok IN_POD=US1 STUB_RCS="1 0"
check "two runs" eq "$(calls)" 2
check "second run token only" eq "$(envof 2 QUALYS_ACCESS_TOKEN)/$(envof 2 QUALYS_CLIENT_ID)" "tok/"
check "no fail after fallback" eq "$(output fail-rc)" ""

t "OAuth fails with 61 (unauthorized) -> fallback"
run_scan IN_CLIENT_ID=cid IN_CLIENT_SECRET=cs IN_ACCESS_TOKEN=tok IN_POD=US1 STUB_RCS="61 0"
check "two runs" eq "$(calls)" 2

t "OAuth fails with 13 -> no fallback, step fails"
run_scan IN_CLIENT_ID=cid IN_CLIENT_SECRET=cs IN_ACCESS_TOKEN=tok IN_POD=US1 STUB_RCS="13"
check "one run" eq "$(calls)" 1
check "fail-rc 13" eq "$(output fail-rc)" 13

t "custom scan types are normalised"
run_scan IN_SCAN_TYPES="sca, secret" IN_ACCESS_TOKEN=tok IN_POD=US1
check "scan types" has "--scan-types sca,secret"

t "evaluate-policy DENY fails"
run_scan IN_MODE=evaluate-policy IN_ACCESS_TOKEN=tok IN_POD=US1 IN_POLICY_TAGS="dev, prod" STUB_RCS=42
check "policy tags" has "--policy-tags dev,prod"
check "DENY" eq "$(output policy-result)" DENY
check "fail-rc 42" eq "$(output fail-rc)" 42

t "evaluate-policy AUDIT warns"
run_scan IN_MODE=evaluate-policy IN_ACCESS_TOKEN=tok IN_POD=US1 STUB_RCS=43
check "AUDIT" eq "$(output policy-result)" AUDIT
check "no fail" eq "$(output fail-rc)" ""

t "policy-tags ignored outside evaluate-policy"
run_scan IN_ACCESS_TOKEN=tok IN_POD=US1 IN_POLICY_TAGS=dev
check "no policy tags" hasnt "--policy-tags"

t "online mode without pod is rejected"
run_scan IN_MODE=get-report IN_ACCESS_TOKEN=tok
check "exit 2" eq "$STATUS" 2
check "qscanner not run" eq "$(calls)" 0

t "online mode without credentials is rejected"
run_scan IN_MODE=scan-only IN_POD=US1
check "exit 2" eq "$STATUS" 2

t "unknown mode is rejected"
run_scan IN_MODE=offline
check "bad mode" eq "$STATUS" 2

t "SARIF detection"
run_scan IN_ACCESS_TOKEN=tok IN_POD=US1 STUB_WRITE_SARIF="$SARIF"
check "sarif-file output" eq "$(basename "$(output sarif-file)")" abc123-Report.sarif.json

# ------------------------------------------------------------------------------------------------------------
echo ""
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
