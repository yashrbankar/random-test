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

# run_scan VAR=value ... : runs scan.sh in a clean directory and environment.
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
t "args are passed to QScanner verbatim"
run_scan IN_ARGS="code --mode inventory-only --scan-types sca,secret ."
check "exit 0" eq "$STATUS" 0
check "code command" has "code"
check "mode" has "--mode inventory-only"
check "scan types" has "--scan-types sca,secret"
check "target . last" eq "$(tail -n 1 "$T/stub/args.1")" .
check "no plugin flags added" hasnt "--report-format"
check "warns about missing output-dir" grep -q "No --output-dir" "$T/log"
check "no sarif-file" eq "$(output sarif-file)" ""
check "no fail" eq "$(output fail-rc)" ""

t "empty args is an error"
run_scan
check "exit 2" eq "$STATUS" 2
check "qscanner not run" eq "$(calls)" 0
check "clear error" grep -q "args.*required" "$T/log"

t "unknown parameters reach QScanner as-is (no validation)"
run_scan IN_ARGS="code --mode offline --scan-types sca,secret --policy-tags dev,prod ."
check "exit 0" eq "$STATUS" 0
check "mode offline" has "--mode offline"
check "policy tags" has "--policy-tags dev,prod"

t "credentials come from the QUALYS_* env (not touched by the action)"
run_scan IN_ARGS="code --mode get-report --pod US1 ." QUALYS_ACCESS_TOKEN=envtok
check "token inherited" eq "$(envof 1 QUALYS_ACCESS_TOKEN)" envtok
check "exit 0" eq "$STATUS" 0

t "--output-dir in args is read for SARIF detection"
OUT="$(mktemp -d)"
run_scan IN_ARGS="code --mode get-report --output-dir $OUT ." STUB_WRITE_SARIF="$SARIF"
check "sarif-file output" eq "$(basename "$(output sarif-file)")" abc123-Report.sarif.json
check "no output-dir warning" eval '! grep -q "No --output-dir" "$T/log"'

t "--output-dir=path form is also read"
OUT="$(mktemp -d)"
run_scan IN_ARGS="code --mode get-report --output-dir=$OUT ." STUB_WRITE_SARIF="$SARIF"
check "sarif-file output" eq "$(basename "$(output sarif-file)")" abc123-Report.sarif.json

t "AUDIT (43) warns and does not fail"
run_scan IN_ARGS="code --mode evaluate-policy --output-dir $(mktemp -d) ." STUB_RCS=43
check "no fail" eq "$(output fail-rc)" ""
check "audit warning" grep -q "AUDIT" "$T/log"

t "DENY (42) fails the step"
run_scan IN_ARGS="code --mode evaluate-policy --output-dir $(mktemp -d) ." STUB_RCS=42
check "fail-rc 42" eq "$(output fail-rc)" 42

t "QScanner exit code propagates"
run_scan IN_ARGS="code --mode scan-only ." STUB_RCS=7
check "fail-rc 7" eq "$(output fail-rc)" 7

t "a full user command passes through with all flags"
run_scan IN_ARGS="code --mode get-report --scan-types sca,secret --policy-tags dev,prod --pod US1 --report-format table,json,sarif --output-dir qscanner-output ."
check "all flags present" has "--mode get-report --scan-types sca,secret --policy-tags dev,prod --pod US1 --report-format table,json,sarif --output-dir qscanner-output"
check "target . last" eq "$(tail -n 1 "$T/stub/args.1")" .

# ------------------------------------------------------------------------------------------------------------
echo ""
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]