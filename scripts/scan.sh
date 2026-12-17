#!/usr/bin/env bash
# Validates inputs, runs QScanner and publishes step outputs and the job summary.
# QScanner failures are reported through the `fail-rc` output so SARIF/artifact uploads still run before the step fails.
set -uo pipefail

err() { echo "::error::$*"; exit 2; }
lc() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
nospace() { printf '%s' "$1" | tr -d ' \n\r\t'; }
version_ge() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n 1)" = "$2" ]; }
is_true() { [ "$(lc "${1:-}")" = "true" ]; }

# ---------------------------------------------------------------------------------------------------------------
# Command and target
# ---------------------------------------------------------------------------------------------------------------
COMMAND="$(lc "$(nospace "${IN_COMMAND:-code}")")"
[ "$COMMAND" = "tar" ] && COMMAND=image-archive
case "$COMMAND" in
  code | image | image-archive | rootfs | archive) ;;
  *) err "Unsupported command '$IN_COMMAND'. Expected one of: code, image, image-archive, rootfs, archive." ;;
esac
CLI_COMMAND="$COMMAND"

TARGET="${IN_TARGET:-}"
if [ -z "$TARGET" ]; then
  [ "$COMMAND" = "code" ] || err "target is required for command '$COMMAND'."
  TARGET=.
fi

if [ -z "${QSCANNER_BIN:-}" ] || [ ! -x "$QSCANNER_BIN" ]; then err "QScanner binary not found."; fi

VERSION="${QSCANNER_VERSION:-}"
VERSION="${VERSION#v}"
if [ -z "$VERSION" ] || ! printf '%s' "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+'; then
  echo "::warning::Could not determine the QScanner version; version checks are skipped."
  VERSION=""
fi
at_least() { [ -z "$VERSION" ] || version_ge "$VERSION" "$1"; }

# ---------------------------------------------------------------------------------------------------------------
# Credentials: action inputs win, otherwise QUALYS_* variables from the workflow/job `env` are used.
# Values are kept in local variables and exported only to the QScanner process of each attempt.
# ---------------------------------------------------------------------------------------------------------------
TOKEN="${IN_ACCESS_TOKEN:-${QUALYS_ACCESS_TOKEN:-}}"
CLIENT_ID="${IN_CLIENT_ID:-${QUALYS_CLIENT_ID:-}}"
CLIENT_SECRET="${IN_CLIENT_SECRET:-${QUALYS_CLIENT_SECRET:-}}"
POD="${IN_POD:-${QUALYS_POD:-}}"
unset IN_ACCESS_TOKEN IN_CLIENT_ID IN_CLIENT_SECRET QUALYS_ACCESS_TOKEN QUALYS_CLIENT_ID QUALYS_CLIENT_SECRET

# Registry credentials are only exported when given as inputs; QSCANNER_REGISTRY_* set in `env` reach QScanner as is.
REG_USERNAME="${IN_REGISTRY_USERNAME:-}"
REG_PASSWORD="${IN_REGISTRY_PASSWORD:-}"
REG_TOKEN="${IN_REGISTRY_TOKEN:-}"
unset IN_REGISTRY_USERNAME IN_REGISTRY_PASSWORD IN_REGISTRY_TOKEN

# Mask every line of each secret before anything else can print it (values not coming from `secrets.*` are not masked by GitHub).
mask() { local line; while IFS= read -r line; do [ -n "$line" ] && echo "::add-mask::$line"; done <<< "$1"; }
mask "$TOKEN"
mask "$CLIENT_SECRET"
mask "$REG_PASSWORD"
mask "$REG_TOKEN"

HAS_OAUTH=false
[ -n "$CLIENT_ID" ] && [ -n "$CLIENT_SECRET" ] && HAS_OAUTH=true
HAS_TOKEN=false
[ -n "$TOKEN" ] && HAS_TOKEN=true
if [ "$HAS_OAUTH" = false ] && [ -n "$CLIENT_ID$CLIENT_SECRET" ]; then
  echo "::warning::OAuth needs both client-id and client-secret; ignoring the one that was set."
fi
HAS_CREDS=false
{ [ "$HAS_OAUTH" = true ] || [ "$HAS_TOKEN" = true ]; } && HAS_CREDS=true

# ---------------------------------------------------------------------------------------------------------------
# Mode
# ---------------------------------------------------------------------------------------------------------------
MODE="$(lc "$(nospace "${IN_MODE:-auto}")")"
# auto: QScanner's default (get-report) when it can reach the platform, otherwise inventory-only (the only offline
# mode). evaluate-policy is never picked automatically.
if [ "$MODE" = "auto" ]; then
  if [ "$HAS_CREDS" = "true" ]; then MODE=get-report; else MODE=inventory-only; fi
  echo "::notice::mode 'auto' resolved to '$MODE'."
fi
case "$MODE" in
  inventory-only | scan-only | get-report | evaluate-policy) ;;
  *) err "Unsupported mode '$IN_MODE'. Expected one of: auto, inventory-only, scan-only, get-report, evaluate-policy." ;;
esac

if [ "$MODE" != "inventory-only" ]; then
  [ "$HAS_CREDS" = "true" ] \
    || err "Mode '$MODE' needs credentials: set client-id + client-secret and/or access-token (inputs or QUALYS_* env)."
  [ -n "$POD" ] || [ -n "${IN_GATEWAY_URL:-}" ] || err "Mode '$MODE' needs a pod (input or QUALYS_POD env) or gateway-url."
fi
if [ -n "${IN_POLICY_TAGS:-}" ] && [ "$MODE" != "evaluate-policy" ]; then
  echo "::warning::policy-tags is ignored unless mode is evaluate-policy."
fi

# ---------------------------------------------------------------------------------------------------------------
# Version-dependent features (public releases lag behind the QScanner README)
# ---------------------------------------------------------------------------------------------------------------
SCAN_TYPES="$(lc "$(nospace "${IN_SCAN_TYPES:-}")")"
if [ "$COMMAND" = "code" ] && ! at_least 5.1.0; then
  err "The code command requires QScanner v5.1.0 or later (got v$VERSION)."
fi
if [ "$COMMAND" = "image-archive" ] && ! at_least 5.3.0; then
  CLI_COMMAND=tar   # renamed to image-archive in v5.3.0
fi
if [[ ",$SCAN_TYPES," == *",all,"* ]] && ! at_least 5.4.0; then
  err "scan-types 'all' requires QScanner v5.4.0 or later (got v$VERSION). List the scan types instead, or leave it empty for the QScanner default."
fi
if [ "$MODE" = "evaluate-policy" ] && [ "$COMMAND" = "code" ] && ! at_least 5.3.0; then
  echo "::warning::Policy evaluation for code assets was added in QScanner v5.3.0 (got v$VERSION)."
fi
case "$COMMAND" in
  rootfs | archive) [ "$MODE" = "inventory-only" ] \
    || echo "::notice::The $COMMAND command needs a dev-scoped Qualys client ('QScanner Scan Dev' permission)." ;;
esac

EXTRA_ARGS="${IN_EXTRA_ARGS:-}"
case " $EXTRA_ARGS " in
  *" --access-token"* | *" --client-id"* | *" --client-secret"* | *" --registry-password"* | *" --registry-token"*)
    err "Do not pass credentials in extra-args; use the credential inputs or QUALYS_* / QSCANNER_REGISTRY_* env." ;;
esac

# ---------------------------------------------------------------------------------------------------------------
# Output directory and report formats
# ---------------------------------------------------------------------------------------------------------------
OUT_DIR="${IN_OUTPUT_DIR:-${RUNNER_TEMP:-/tmp}/qscanner-output}"
mkdir -p "$OUT_DIR" || err "Cannot create output-dir '$OUT_DIR'."
OUT_DIR="$(cd "$OUT_DIR" && pwd)"

REPORTS_AVAILABLE=false
case "$MODE" in get-report | evaluate-policy) REPORTS_AVAILABLE=true ;; esac

FORMATS="$(lc "$(nospace "${IN_REPORT_FORMAT:-}")")"
if is_true "${IN_UPLOAD_SARIF:-false}"; then
  if [ "$REPORTS_AVAILABLE" = "true" ]; then
    [[ ",$FORMATS," == *",sarif,"* ]] || FORMATS="${FORMATS:+$FORMATS,}sarif"
  else
    echo "::notice::Mode '$MODE' does not fetch a vulnerability report; SARIF upload will be skipped."
  fi
fi

# ---------------------------------------------------------------------------------------------------------------
# Arguments: qscanner <global options> <command> <command options> <target>
# ---------------------------------------------------------------------------------------------------------------
GLOBAL_ARGS=(--output-dir "$OUT_DIR")
if [ -n "${IN_GATEWAY_URL:-}" ]; then
  GLOBAL_ARGS+=(--gateway-url "$IN_GATEWAY_URL")
elif [ -n "$POD" ]; then
  GLOBAL_ARGS+=(--pod "$POD")
fi
[ -n "${IN_LOG_LEVEL:-}" ] && GLOBAL_ARGS+=(--log-level "$IN_LOG_LEVEL")
[ -n "${CACHE_DIR:-}" ] && GLOBAL_ARGS+=(--cache-dir "$CACHE_DIR")
[ "$HAS_OAUTH" = true ] && [ -n "${IN_CLIENT_TYPE:-}" ] && GLOBAL_ARGS+=(--client-type "$(lc "$IN_CLIENT_TYPE")")

CMD_ARGS=(--mode "$MODE")
[ -n "$SCAN_TYPES" ] && CMD_ARGS+=(--scan-types "$SCAN_TYPES")
[ -n "${IN_FORMAT:-}" ] && CMD_ARGS+=(--format "$(lc "$(nospace "$IN_FORMAT")")")
[ "$REPORTS_AVAILABLE" = "true" ] && [ -n "$FORMATS" ] && CMD_ARGS+=(--report-format "$FORMATS")
[ "$MODE" = "evaluate-policy" ] && [ -n "${IN_POLICY_TAGS:-}" ] && CMD_ARGS+=(--policy-tags "$(nospace "$IN_POLICY_TAGS")")
[ -n "${IN_QUALYS_TAGS:-}" ] && [ "$MODE" != "inventory-only" ] && CMD_ARGS+=(--qualys-tags "$(nospace "$IN_QUALYS_TAGS")")
[ -n "${IN_EXCLUDE_DIRS:-}" ] && CMD_ARGS+=(--exclude-dirs "$(nospace "$IN_EXCLUDE_DIRS")")
[ -n "${IN_EXCLUDE_FILES:-}" ] && CMD_ARGS+=(--exclude-files "$(nospace "$IN_EXCLUDE_FILES")")
[ -n "${IN_SCAN_TIMEOUT:-}" ] && CMD_ARGS+=(--scan-timeout "$IN_SCAN_TIMEOUT")
if [ -n "$EXTRA_ARGS" ]; then
  read -r -a EXTRA <<< "$EXTRA_ARGS"
  CMD_ARGS+=(${EXTRA[@]+"${EXTRA[@]}"})
fi

# Runs QScanner with exactly one Qualys credential set ($1: oauth | access-token | none), exported only to that
# process. Credentials go through environment variables (as recommended by QScanner), never as flags.
run_qscanner() {
  echo "::group::qscanner ${GLOBAL_ARGS[*]} $CLI_COMMAND ${CMD_ARGS[*]} $TARGET  [auth: $1]"
  (
    case "$1" in
      oauth) export QUALYS_CLIENT_ID="$CLIENT_ID" QUALYS_CLIENT_SECRET="$CLIENT_SECRET" ;;
      access-token) export QUALYS_ACCESS_TOKEN="$TOKEN" ;;
    esac
    [ -n "$REG_USERNAME" ] && export QSCANNER_REGISTRY_USERNAME="$REG_USERNAME"
    [ -n "$REG_PASSWORD" ] && export QSCANNER_REGISTRY_PASSWORD="$REG_PASSWORD"
    [ -n "$REG_TOKEN" ] && export QSCANNER_REGISTRY_TOKEN="$REG_TOKEN"
    exec "$QSCANNER_BIN" "${GLOBAL_ARGS[@]}" "$CLI_COMMAND" "${CMD_ARGS[@]}" "$TARGET"
  )
  RC=$?
  echo "::endgroup::"
}

# OAuth first (Qualys deprecates access tokens). If it fails with an authentication-type error (1 = generic error,
# how auth failures surface before v5.2.0; 61 = unauthorized), retry once with the access token when one is set.
MARKER="$(mktemp)"
AUTH_USED=none
if [ "$MODE" = "inventory-only" ]; then
  run_qscanner none
elif [ "$HAS_OAUTH" = true ]; then
  AUTH_USED=oauth
  run_qscanner oauth
  if { [ "$RC" -eq 1 ] || [ "$RC" -eq 61 ]; } && [ "$HAS_TOKEN" = true ]; then
    echo "::warning::QScanner failed with OAuth credentials (exit code $RC); retrying with the access token."
    AUTH_USED=access-token-fallback
    run_qscanner access-token
  fi
else
  AUTH_USED=access-token
  run_qscanner access-token
fi

newest() {
  local f files=()
  while IFS= read -r -d '' f; do files+=("$f"); done < <(find "$OUT_DIR" -type f -newer "$MARKER" -iname "$1" -print0 2>/dev/null)
  [ "${#files[@]}" -gt 0 ] && ls -t "${files[@]}" | head -n 1
  return 0
}
SARIF_FILE="$(newest '*.sarif*')"
REPORT_FILES="$(find "$OUT_DIR" -type f -newer "$MARKER" 2>/dev/null | sed "s#^$OUT_DIR/##" | sort)"
rm -f "$MARKER"

FINDINGS=""
FINDINGS_BY_LEVEL=""
if [ -n "$SARIF_FILE" ] && command -v jq > /dev/null 2>&1; then
  FINDINGS="$(jq '[.runs[]?.results[]?] | length' "$SARIF_FILE" 2>/dev/null || true)"
  FINDINGS_BY_LEVEL="$(jq -r '[.runs[]?.results[]? | (.level // "none")] | group_by(.) | map("\(.[0]): \(length)") | join(", ")' "$SARIF_FILE" 2>/dev/null || true)"
fi

POLICY_RESULT=""
if [ "$MODE" = "evaluate-policy" ]; then
  case "$RC" in 0) POLICY_RESULT=ALLOW ;; 42) POLICY_RESULT=DENY ;; 43) POLICY_RESULT=AUDIT ;; esac
fi

FAIL_RC=""
case "$RC" in
  0) ;;
  42) if is_true "${IN_FAIL_ON_DENY:-true}"; then FAIL_RC=42; else echo "::warning::Policy evaluation returned DENY (exit code 42)."; fi ;;
  43) if is_true "${IN_FAIL_ON_AUDIT:-false}"; then FAIL_RC=43; else echo "::warning::Policy evaluation returned AUDIT (exit code 43): no policy matched the given tags."; fi ;;
  *) FAIL_RC="$RC" ;;
esac

HINT=""
case "$RC" in
  2) HINT="Invalid parameter: check the inputs and extra-args against the options of QScanner v$VERSION." ;;
  10) [ "$COMMAND" = "code" ] && HINT="A local code scan needs a git checkout with at least one commit (use actions/checkout)." ;;
  60) HINT="Network timeout talking to the Qualys platform. Check the pod / gateway-url and runner connectivity." ;;
  61) HINT="Unauthorized: check the Qualys credentials and that they belong to the given pod." ;;
esac
[ -n "$HINT" ] && echo "::error::$HINT"

{
  echo "exit-code=$RC"
  echo "policy-result=$POLICY_RESULT"
  echo "sarif-file=$SARIF_FILE"
  echo "findings-count=$FINDINGS"
  echo "output-dir=$OUT_DIR"
  echo "auth-method=$AUTH_USED"
  echo "fail-rc=$FAIL_RC"
} >> "${GITHUB_OUTPUT:-/dev/null}"

if is_true "${IN_JOB_SUMMARY:-true}" && [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "### Qualys QScanner: \`$COMMAND\` scan"
    echo ""
    echo "| Target | Mode | Auth | QScanner | Exit code | Policy result | SARIF results |"
    echo "| --- | --- | --- | --- | --- | --- | --- |"
    echo "| \`$TARGET\` | $MODE | $AUTH_USED | ${VERSION:+v$VERSION} | $RC | ${POLICY_RESULT:--} | ${FINDINGS:--}${FINDINGS_BY_LEVEL:+ ($FINDINGS_BY_LEVEL)} |"
    [ -n "$HINT" ] && { echo ""; echo "> $HINT"; }
    if [ -n "$REPORT_FILES" ]; then
      echo ""
      echo "<details><summary>Files written to the output directory</summary>"
      echo ""
      printf '%s\n' "$REPORT_FILES" | sed 's#^#- `#; s#$#`#'
      echo ""
      echo "</details>"
    fi
  } >> "$GITHUB_STEP_SUMMARY"
fi

exit 0
