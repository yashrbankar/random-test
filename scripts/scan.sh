#!/usr/bin/env bash
# Builds the QScanner command line from the action's default inputs (each input becomes the matching QScanner
# flag when it is non-empty, so an empty input is simply omitted), then appends the `args` input verbatim
# (space separated) for any extra parameter the user wants to pass. QScanner failures are reported through the
# `fail-rc` step output so the SARIF upload still runs before the step fails. The action adds no validation:
# the resulting command is passed unchanged, and QScanner accepts or rejects it.
set -uo pipefail

err() { echo "::error::$*"; exit 2; }

{ [ -n "${QSCANNER_BIN:-}" ] && [ -x "$QSCANNER_BIN" ]; } || err "QScanner binary not found."

# Default inputs -> the QScanner command line.
ARGS=(code)
[ -n "${IN_MODE:-}" ] && ARGS+=(--mode "$IN_MODE")
[ -n "${IN_SCAN_TYPES:-}" ] && ARGS+=(--scan-types "$IN_SCAN_TYPES")
[ -n "${IN_POD:-}" ] && ARGS+=(--pod "$IN_POD")
[ -n "${IN_REPORT_FORMAT:-}" ] && ARGS+=(--report-format "$IN_REPORT_FORMAT")
[ -n "${IN_OUTPUT_DIR:-}" ] && ARGS+=(--output-dir "$IN_OUTPUT_DIR")
[ -n "${IN_PATH:-}" ] && ARGS+=("$IN_PATH")

# Extra parameters from the `args` input, appended verbatim.
if [ -n "${IN_ARGS:-}" ]; then
  read -r -a EXTRA <<< "$IN_ARGS"
  ARGS+=("${EXTRA[@]}")
fi

# The command is run as given. QScanner's output directory is only read (not modified) so the SARIF file can be
# found for the code-scanning upload; without --output-dir the upload is skipped.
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
  echo "::warning::No --output-dir in the command; the SARIF upload will be skipped."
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