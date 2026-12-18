#!/usr/bin/env bash
# Runs the QScanner command provided by the `args` input verbatim.
# QScanner failures are reported through the `fail-rc` step output so the SARIF upload still runs before the step fails.
# The action adds no flags and no parameter checks: the user's args reach QScanner unchanged, and QScanner
# accepts or rejects them.
set -uo pipefail

err() { echo "::error::$*"; exit 2; }

{ [ -n "${QSCANNER_BIN:-}" ] && [ -x "$QSCANNER_BIN" ]; } || err "QScanner binary not found."

# The user's QScanner command line, split on whitespace and passed unchanged.
ARGS=()
if [ -n "${IN_ARGS:-}" ]; then
  read -r -a ARGS <<< "$IN_ARGS"
else
  err "The 'args' input is required, e.g. args: code --mode get-report --scan-types sca,secret --pod US1 ."
fi

# The command is run as given. QScanner's output directory is only read (not modified) so the SARIF file can be
# found for the code-scanning upload; without --output-dir in args the upload is skipped.
OUT_DIR=""
prev=""
for a in "${ARGS[@]}"; do
  case "$a" in
    --output-dir=*) OUT_DIR="${a#--output-dir=}" ;;
    *) [ "$prev" = "--output-dir" ] && OUT_DIR="$a" ;;
  esac
  prev="$a"
done
if [ -n "$OUT_DIR" ]; then
  mkdir -p "$OUT_DIR" || err "Cannot create '$OUT_DIR'."
else
  echo "::warning::No --output-dir in 'args'; the SARIF upload will be skipped."
fi

echo "::group::qscanner ${ARGS[*]}"
"$QSCANNER_BIN" "${ARGS[@]}"
RC=$?
echo "::endgroup::"

SARIF_FILE=""
if [ -n "$OUT_DIR" ] && [ -d "$OUT_DIR" ]; then
  SARIF_FILE="$(find "$OUT_DIR" -type f -iname '*.sarif*' 2>/dev/null | head -n 1)"
fi

FAIL_RC=""
case "$RC" in
  0) ;;
  43) echo "::warning::Policy evaluation returned AUDIT (exit code 43): no policy matched the given tags." ;;
  *) FAIL_RC="$RC" ;;
esac

{
  echo "sarif-file=$SARIF_FILE"
  echo "fail-rc=$FAIL_RC"
} >> "${GITHUB_OUTPUT:-/dev/null}"

exit 0
