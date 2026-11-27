#!/usr/bin/env bash
# Validates inputs, runs QScanner and publishes step outputs.
# QScanner failures are reported through the `fail-rc` output so SARIF/artifact uploads still run.
set -uo pipefail

err() { echo "::error::$*"; exit 2; }
lc() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
version_ge() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n 1)" = "$2" ]; }

COMMAND="$(lc "$IN_COMMAND")"
MODE="$(lc "$IN_MODE")"
VERSION="${QSCANNER_VERSION#v}"

case "$COMMAND" in
  image | tar | code) ;;
  image-archive) err "scan-command 'image-archive' is not a QScanner command; use 'tar' to scan an image archive." ;;
  *) err "Unsupported scan-command '$IN_COMMAND'. Expected one of: image, tar, code." ;;
esac
case "$MODE" in
  inventory-only | scan-only | get-report | evaluate-policy) ;;
  *) err "Unsupported mode '$IN_MODE'. Expected one of: inventory-only, scan-only, get-report, evaluate-policy." ;;
esac
[ -n "$QSCANNER_BIN" ] && [ -x "$QSCANNER_BIN" ] || err "QScanner binary not found."
[ -n "$IN_TARGET" ] || err "target input is required."

if [ "$COMMAND" = "code" ] && ! version_ge "$VERSION" "5.1.0"; then
  err "scan-command 'code' requires QScanner v5.1.0 or later (got v$VERSION)."
fi
if [ "$COMMAND" = "tar" ] && [ ! -f "$IN_TARGET" ]; then
  err "Image archive '$IN_TARGET' does not exist."
fi

if [ "$MODE" != "inventory-only" ]; then
  if [ -z "$QUALYS_ACCESS_TOKEN" ] && { [ -z "$QUALYS_CLIENT_ID" ] || [ -z "$QUALYS_CLIENT_SECRET" ]; }; then
    err "Mode '$MODE' needs credentials: set access-token, or both client-id and client-secret."
  fi
  [ -n "$IN_POD" ] || [ -n "$IN_GATEWAY_URL" ] || err "Mode '$MODE' needs a pod (or gateway-url)."
fi
if [ -n "$IN_POLICY_TAGS" ] && [ "$MODE" != "evaluate-policy" ]; then
  echo "::warning::policy-tags is ignored unless mode is evaluate-policy."
fi

# Credentials are passed via environment variables (recommended by QScanner docs), never as flags.
for var in QUALYS_ACCESS_TOKEN QUALYS_CLIENT_ID QUALYS_CLIENT_SECRET \
  QSCANNER_REGISTRY_USERNAME QSCANNER_REGISTRY_PASSWORD QSCANNER_REGISTRY_TOKEN; do
  if [ -z "${!var}" ]; then
    unset "$var"
  elif [ "$var" != "QUALYS_CLIENT_ID" ] && [ "$var" != "QSCANNER_REGISTRY_USERNAME" ]; then
    echo "::add-mask::${!var}"
  fi
done

OUT_DIR="${IN_OUTPUT_DIR:-$RUNNER_TEMP/qscanner-output}"
mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"

REPORTS_AVAILABLE=false
case "$MODE" in get-report | evaluate-policy) REPORTS_AVAILABLE=true ;; esac

FORMATS="$(lc "$IN_REPORT_FORMAT" | tr -d ' ')"
if [ "$IN_UPLOAD_SARIF" = "true" ]; then
  if [ "$REPORTS_AVAILABLE" = "true" ]; then
    [[ ",$FORMATS," == *",sarif,"* ]] || FORMATS="${FORMATS:+$FORMATS,}sarif"
  else
    echo "::notice::Mode '$MODE' does not fetch a vulnerability report; SARIF upload will be skipped."
  fi
fi

GLOBAL_ARGS=(--output-dir "$OUT_DIR")
if [ -n "$IN_GATEWAY_URL" ]; then
  GLOBAL_ARGS+=(--gateway-url "$IN_GATEWAY_URL")
elif [ -n "$IN_POD" ]; then
  GLOBAL_ARGS+=(--pod "$IN_POD")
fi
[ -n "$IN_LOG_LEVEL" ] && GLOBAL_ARGS+=(--log-level "$IN_LOG_LEVEL")

CMD_ARGS=(--mode "$MODE")
[ -n "$IN_SCAN_TYPES" ] && CMD_ARGS+=(--scan-types "$IN_SCAN_TYPES")
[ "$MODE" = "evaluate-policy" ] && [ -n "$IN_POLICY_TAGS" ] && CMD_ARGS+=(--policy-tags "$IN_POLICY_TAGS")
[ "$REPORTS_AVAILABLE" = "true" ] && [ -n "$FORMATS" ] && CMD_ARGS+=(--report-format "$FORMATS")
[ -n "$IN_SCAN_TIMEOUT" ] && CMD_ARGS+=(--scan-timeout "$IN_SCAN_TIMEOUT")
if [ -n "$IN_EXTRA_ARGS" ]; then
  read -r -a EXTRA <<< "$IN_EXTRA_ARGS"
  CMD_ARGS+=("${EXTRA[@]}")
fi

MARKER="$(mktemp)"
echo "::group::qscanner ${GLOBAL_ARGS[*]} $COMMAND ${CMD_ARGS[*]} $IN_TARGET"
"$QSCANNER_BIN" "${GLOBAL_ARGS[@]}" "$COMMAND" "${CMD_ARGS[@]}" "$IN_TARGET"
RC=$?
echo "::endgroup::"

newest() { find "$OUT_DIR" -type f -newer "$MARKER" -iname "$1" -print0 2>/dev/null | xargs -0 -r ls -t 2>/dev/null | head -n 1; }
SARIF_FILE="$(newest '*.sarif*')"
TABLE_FILE="$(newest '*table*')"
rm -f "$MARKER"

POLICY_RESULT=""
if [ "$MODE" = "evaluate-policy" ]; then
  case "$RC" in 0) POLICY_RESULT=ALLOW ;; 42) POLICY_RESULT=DENY ;; 43) POLICY_RESULT=AUDIT ;; esac
fi

FAIL_RC=""
case "$RC" in
  0) ;;
  42) if [ "$IN_FAIL_ON_DENY" = "true" ]; then FAIL_RC=42; else echo "::warning::Policy evaluation returned DENY (exit code 42)."; fi ;;
  43) if [ "$IN_FAIL_ON_AUDIT" = "true" ]; then FAIL_RC=43; else echo "::warning::Policy evaluation returned AUDIT (exit code 43): no policy matched the given tags."; fi ;;
  *) FAIL_RC="$RC" ;;
esac

{
  echo "exit-code=$RC"
  echo "policy-result=$POLICY_RESULT"
  echo "sarif-file=$SARIF_FILE"
  echo "output-dir=$OUT_DIR"
  echo "fail-rc=$FAIL_RC"
} >> "$GITHUB_OUTPUT"

if [ "$IN_JOB_SUMMARY" = "true" ] && [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "### Qualys QScanner: \`$COMMAND\` scan"
    echo ""
    echo "| Target | Mode | Exit code | Policy result |"
    echo "| --- | --- | --- | --- |"
    echo "| \`$IN_TARGET\` | $MODE | $RC | ${POLICY_RESULT:--} |"
    if [ -n "$TABLE_FILE" ]; then
      echo ""
      echo "<details><summary>Report</summary>"
      echo ""
      echo '```'
      head -c 60000 "$TABLE_FILE"
      echo '```'
      echo "</details>"
    fi
  } >> "$GITHUB_STEP_SUMMARY"
fi

exit 0
