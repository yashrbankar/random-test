#!/usr/bin/env bash
# Unit tests for scripts/scan.sh and scripts/install.sh. No dependencies besides bash; QScanner is replaced by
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
  : > "$T/summary"
  env -i PATH="$PATH" HOME="$T" RUNNER_TEMP="$T/runner" GITHUB_OUTPUT="$T/output" GITHUB_STEP_SUMMARY="$T/summary" \
    STUB_DIR="$T/stub" QSCANNER_BIN="$STUB" QSCANNER_VERSION=v5.2.0-3 \
    IN_UPLOAD_SARIF=true IN_REPORT_FORMAT=table,json IN_JOB_SUMMARY=true IN_FAIL_ON_DENY=true IN_FAIL_ON_AUDIT=false \
    "$@" bash "$ROOT/scripts/scan.sh" > "$T/log" 2>&1
  STATUS=$?
}
output() { sed -n "s/^$1=//p" "$T/output"; }
calls() { cat "$T/stub/calls" 2>/dev/null || echo 0; }
args() { tr '\n' ' ' < "$T/stub/args.${1:-1}"; }
envof() { sed -n "s/^$2=//p" "$T/stub/env.$1"; }
has() { [[ " $(args "${2:-1}") " == *" $1 "* ]]; }
hasnt() { ! has "$@"; }
log_has() { grep -qF -- "$1" "$T/log"; }
eq() { [ "$1" = "$2" ] || { echo "    expected '$2', got '$1'"; return 1; }; }

# ------------------------------------------------------------------------------------------------------------
t "auto without credentials -> inventory-only"
run_scan IN_MODE=auto
check "exit 0" eq "$STATUS" 0
check "mode inventory-only" has "--mode inventory-only"
check "default command code" has "code"
check "default target ." has "."
check "no report-format offline" hasnt "--report-format"
check "auth none" eq "$(output auth-method)" none
check "no fail" eq "$(output fail-rc)" ""
check "no pod flag" hasnt "--pod"
check "summary written" grep -q "Qualys QScanner" "$T/summary"

t "auto with OAuth -> get-report, creds only via env"
run_scan IN_MODE=auto IN_CLIENT_ID=cid IN_CLIENT_SECRET=csecret IN_POD=US1
check "get-report" has "--mode get-report"
check "sarif appended" has "--report-format table,json,sarif"
check "pod" has "--pod US1"
check "no secret on cmdline" hasnt "csecret"
check "client id in env" eq "$(envof 1 QUALYS_CLIENT_ID)" cid
check "secret in env" eq "$(envof 1 QUALYS_CLIENT_SECRET)" csecret
check "secret masked" log_has "::add-mask::csecret"
check "auth oauth" eq "$(output auth-method)" oauth

t "QUALYS_* env used when inputs are empty"
run_scan QUALYS_ACCESS_TOKEN=envtok QUALYS_POD=EU1
check "get-report" has "--mode get-report"
check "pod from env" has "--pod EU1"
check "token passed" eq "$(envof 1 QUALYS_ACCESS_TOKEN)" envtok
check "auth token" eq "$(output auth-method)" access-token

t "OAuth fails with 1 -> access token fallback"
run_scan IN_CLIENT_ID=cid IN_CLIENT_SECRET=cs IN_ACCESS_TOKEN=tok IN_POD=US1 STUB_RCS="1 0"
check "two runs" eq "$(calls)" 2
check "second run token only" eq "$(envof 2 QUALYS_ACCESS_TOKEN)/$(envof 2 QUALYS_CLIENT_ID)" "tok/"
check "auth fallback" eq "$(output auth-method)" access-token-fallback
check "no fail after fallback" eq "$(output fail-rc)" ""

t "OAuth fails with 61 (unauthorized) -> fallback"
run_scan IN_CLIENT_ID=cid IN_CLIENT_SECRET=cs IN_ACCESS_TOKEN=tok IN_POD=US1 STUB_RCS="61 0"
check "two runs" eq "$(calls)" 2

t "OAuth fails with 13 -> no fallback, step fails"
run_scan IN_CLIENT_ID=cid IN_CLIENT_SECRET=cs IN_ACCESS_TOKEN=tok IN_POD=US1 STUB_RCS="13"
check "one run" eq "$(calls)" 1
check "fail-rc 13" eq "$(output fail-rc)" 13

t "evaluate-policy DENY fails by default"
run_scan IN_MODE=evaluate-policy IN_ACCESS_TOKEN=tok IN_POD=US1 IN_POLICY_TAGS="dev, prod" STUB_RCS=42
check "policy tags" has "--policy-tags dev,prod"
check "DENY" eq "$(output policy-result)" DENY
check "fail-rc 42" eq "$(output fail-rc)" 42

t "evaluate-policy DENY with fail-on-policy-deny false"
run_scan IN_MODE=evaluate-policy IN_ACCESS_TOKEN=tok IN_POD=US1 STUB_RCS=42 IN_FAIL_ON_DENY=false
check "no fail" eq "$(output fail-rc)" ""
check "warning" log_has "::warning::Policy evaluation returned DENY"

t "evaluate-policy AUDIT warns by default"
run_scan IN_MODE=evaluate-policy IN_ACCESS_TOKEN=tok IN_POD=US1 STUB_RCS=43
check "AUDIT" eq "$(output policy-result)" AUDIT
check "no fail" eq "$(output fail-rc)" ""

t "online mode without pod is rejected"
run_scan IN_MODE=get-report IN_ACCESS_TOKEN=tok
check "exit 2" eq "$STATUS" 2
check "qscanner not run" eq "$(calls)" 0

t "online mode without credentials is rejected"
run_scan IN_MODE=scan-only IN_POD=US1
check "exit 2" eq "$STATUS" 2

t "credentials in extra-args are rejected"
run_scan IN_EXTRA_ARGS="--exclude-dirs x --client-secret abc"
check "exit 2" eq "$STATUS" 2
check "qscanner not run" eq "$(calls)" 0

t "extra-args, excludes, scan types, timeout, cache dir"
run_scan IN_EXTRA_ARGS="--detection-priority comprehensive" IN_EXCLUDE_DIRS="**/testdata, **/vendor" \
  IN_EXCLUDE_FILES="**/*_test.go" IN_SCAN_TYPES="SCA, secret" IN_SCAN_TIMEOUT=10m CACHE_DIR=/tmp/qc IN_FORMAT="spdx,json"
check "extra args" has "--detection-priority comprehensive"
check "exclude dirs" has "--exclude-dirs **/testdata,**/vendor"
check "exclude files" has "--exclude-files **/*_test.go"
check "scan types normalised" has "--scan-types sca,secret"
check "timeout" has "--scan-timeout 10m"
check "cache dir" has "--cache-dir /tmp/qc"
check "inventory format" has "--format spdx,json"

t "image command requires a target"
run_scan IN_COMMAND=image
check "exit 2" eq "$STATUS" 2

t "image command with registry credentials"
run_scan IN_COMMAND=image IN_TARGET=myreg.io/app:1 IN_REGISTRY_USERNAME=u IN_REGISTRY_PASSWORD=p4ss
check "image command" has "image"
check "target last" eq "$(tail -n 1 "$T/stub/args.1")" myreg.io/app:1
check "registry user env" eq "$(envof 1 QSCANNER_REGISTRY_USERNAME)" u
check "registry password env" eq "$(envof 1 QSCANNER_REGISTRY_PASSWORD)" p4ss
check "password masked" log_has "::add-mask::p4ss"
check "password not on cmdline" hasnt "p4ss"

t "image-archive maps to tar before v5.3.0"
run_scan IN_COMMAND=image-archive IN_TARGET=img.tar
check "tar" has "tar"
run_scan IN_COMMAND=image-archive IN_TARGET=img.tar QSCANNER_VERSION=v5.3.0
check "image-archive on 5.3.0" has "image-archive"

t "scan-types all needs v5.4.0"
run_scan IN_SCAN_TYPES=all
check "rejected on 5.2.0" eq "$STATUS" 2
run_scan IN_SCAN_TYPES=all QSCANNER_VERSION=v5.4.0
check "passed on 5.4.0" has "--scan-types all"

t "code needs v5.1.0"
run_scan QSCANNER_VERSION=v5.0.2
check "rejected" eq "$STATUS" 2

t "unknown command and mode are rejected"
run_scan IN_COMMAND=fs
check "bad command" eq "$STATUS" 2
run_scan IN_MODE=offline
check "bad mode" eq "$STATUS" 2

t "SARIF detection and findings count"
run_scan IN_ACCESS_TOKEN=tok IN_POD=US1 STUB_WRITE_SARIF="$SARIF"
check "sarif-file output" eq "$(basename "$(output sarif-file)")" abc123-Report.sarif.json
if command -v jq > /dev/null 2>&1; then
  check "findings-count" eq "$(output findings-count)" 3
  check "summary by level" grep -q "error: 2, warning: 1" "$T/summary"
else
  echo "  (jq not installed: skipping findings-count checks)"
fi

t "exit code 10 on code scan prints git hint"
run_scan STUB_RCS=10
check "fail-rc 10" eq "$(output fail-rc)" 10
check "hint" log_has "git checkout with at least one commit"

t "unknown version skips version checks"
run_scan QSCANNER_VERSION="" IN_SCAN_TYPES=all
check "runs" eq "$STATUS" 0
check "warning" log_has "Could not determine the QScanner version"

# ------------------------------------------------------------------------------------------------------------
t "install.sh parses the installer script"
FIX="$ROOT/tests/fixtures/download_qscanner.sh"
check "linux-amd64 url" eq "$(bash "$ROOT/scripts/install.sh" parse "$FIX" linux-amd64)" \
  "https://cask.example.com/cs/p/abc/o/cs/qscanner/5.2.0-3/qscanner-5.2.0-3.linux-amd64.tar.gz"
check "darwin-arm64 url" eq "$(bash "$ROOT/scripts/install.sh" parse "$FIX" darwin-arm64 | sed 's#.*/##')" \
  "qscanner-5.2.0-3.darwin-arm64.tar.gz"
check "windows-arm64 empty" eq "$(bash "$ROOT/scripts/install.sh" parse "$FIX" windows-arm64)" ""
check "version from url" eq "$(bash "$ROOT/scripts/install.sh" version-from-url \
  "https://x/qscanner/5.2.0-3/qscanner-5.2.0-3.linux-amd64.tar.gz?sig=1")" "5.2.0-3"

t "install.sh rejects malformed versions"
T="$(mktemp -d)"
env -i PATH="$PATH" RUNNER_TEMP="$T" GITHUB_OUTPUT="$T/out" QSCANNER_VERSION="5.2;rm" \
  bash "$ROOT/scripts/install.sh" resolve > "$T/log" 2>&1
check "non-zero" [ $? -ne 0 ]
check "message" log_has "Invalid qscanner-version"

t "install.sh skip-setup uses qscanner from PATH"
T="$(mktemp -d)"
mkdir -p "$T/stub"
env -i PATH="$(dirname "$STUB"):$PATH" RUNNER_TEMP="$T" GITHUB_OUTPUT="$T/out" STUB_DIR="$T/stub" SKIP_SETUP=true \
  bash "$ROOT/scripts/install.sh" install > "$T/log" 2>&1
check "exit 0" [ $? -eq 0 ]
check "path" grep -q "^qscanner-path=$STUB$" "$T/out"
check "version" grep -q "^qscanner-version=v5.2.0-3$" "$T/out"

# ------------------------------------------------------------------------------------------------------------
echo ""
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
