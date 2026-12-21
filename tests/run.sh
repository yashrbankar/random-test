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

# run_scan VAR=value ... : runs scan.sh in a clean directory and environment. The variables mirror the
# action inputs: IN_MODE, IN_SCAN_TYPES, IN_POD, IN_REPORT_FORMAT, IN_OUTPUT_DIR, IN_PATH, IN_ARGS.
run_scan() {
  T="$(mktemp -d)"
  mkdir -p "$T/stub" "$T/runner"
  : > "$T/output"
  (cd "$T" && env -i PATH="$PATH" HOME="$T" RUNNER_TEMP="$T/runner" GITHUB_OUTPUT="$T/output" \
    STUB_DIR="$T/stub" QSCANNER_BIN="$STUB" \
    "$@" bash "$ROOT/scripts/scan.sh" > "$T/log" 2>&1)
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
t "default inputs build the QScanner command"
OUT="$(mktemp -d)"
run_scan IN_MODE=get-report IN_SCAN_TYPES=sca,secret IN_POD=US1 IN_REPORT_FORMAT=table,json,sarif \
  IN_OUTPUT_DIR="$OUT" IN_PATH=.
check "exit 0" eq "$STATUS" 0
check "code command" has "code"
check "mode" has "--mode get-report"
check "scan types" has "--scan-types sca,secret"
check "pod" has "--pod US1"
check "report format" has "--report-format table,json,sarif"
check "output dir" has "--output-dir $OUT"
check "target . last" eq "$(tail -n 1 "$T/stub/args.1")" .
check "no output-dir warning" eval '! grep -q "No --output-dir" "$T/log"'
check "no fail" eq "$(output fail-rc)" ""

t "empty inputs are omitted (no error, bare code command)"
run_scan
check "exit 0" eq "$STATUS" 0
check "qscanner ran" eq "$(calls)" 1
check "command is just code" eq "$(args 1)" "code "
check "warns about missing output-dir" grep -q "No --output-dir" "$T/log"
check "no sarif-file" eq "$(output sarif-file)" ""

t "args is appended verbatim after the default command"
OUT="$(mktemp -d)"
run_scan IN_MODE=offline IN_SCAN_TYPES=sca,secret IN_OUTPUT_DIR="$OUT" IN_PATH=. \
  IN_ARGS="--policy-tags dev,prod"
check "exit 0" eq "$STATUS" 0
check "default mode" has "--mode offline"
check "extra args appended last" eq "$(tail -n 2 "$T/stub/args.1" | tr '\n' ' ')" "--policy-tags dev,prod "

t "unknown parameters in args reach QScanner as-is (no validation)"
run_scan IN_ARGS="--mode scan-only --scan-types sca,secret"
check "exit 0" eq "$STATUS" 0
check "scan-only passed" has "--mode scan-only"
check "scan types passed" has "--scan-types sca,secret"

t "credentials come from the QUALYS_* env (not touched by the action)"
run_scan IN_MODE=get-report IN_POD=US1 QUALYS_ACCESS_TOKEN=envtok
check "token inherited" eq "$(envof 1 QUALYS_ACCESS_TOKEN)" envtok
check "exit 0" eq "$STATUS" 0

t "--output-dir from the input is read for SARIF detection"
OUT="$(mktemp -d)"
run_scan IN_MODE=get-report IN_OUTPUT_DIR="$OUT" STUB_WRITE_SARIF="$SARIF"
check "sarif-file output" eq "$(basename "$(output sarif-file)")" abc123-Report.sarif.json
check "no output-dir warning" eval '! grep -q "No --output-dir" "$T/log"'

t "--output-dir=path form in args is also read"
OUT="$(mktemp -d)"
run_scan IN_MODE=get-report IN_ARGS="--output-dir=$OUT" STUB_WRITE_SARIF="$SARIF"
check "sarif-file output" eq "$(basename "$(output sarif-file)")" abc123-Report.sarif.json

t "AUDIT (43) warns and does not fail"
OUT="$(mktemp -d)"
run_scan IN_MODE=evaluate-policy IN_OUTPUT_DIR="$OUT" STUB_RCS=43
check "no fail" eq "$(output fail-rc)" ""
check "audit warning" grep -q "AUDIT" "$T/log"

t "DENY (42) fails the step"
OUT="$(mktemp -d)"
run_scan IN_MODE=evaluate-policy IN_OUTPUT_DIR="$OUT" STUB_RCS=42
check "fail-rc 42" eq "$(output fail-rc)" 42

t "QScanner exit code propagates"
run_scan IN_MODE=scan-only STUB_RCS=7
check "fail-rc 7" eq "$(output fail-rc)" 7

# ------------------------------------------------------------------------------------------------------------
echo ""
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]