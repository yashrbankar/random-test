#!/usr/bin/env bash
# Runs a QScanner code scan (SCA + secrets by default) of the workspace and publishes step outputs.
# QScanner failures are reported through the `fail-rc` output so SARIF/artifact uploads still run before the step fails.
set -uo pipefail

err() { echo "::error::$*"; exit 2; }
nospace() { printf '%s' "$1" | tr -d ' \n\r\t'; }

{ [ -n "${QSCANNER_BIN:-}" ] && [ -x "$QSCANNER_BIN" ]; } || err "QScanner binary not found."

# Credentials: action inputs win, otherwise QUALYS_* variables from the workflow/job `env` are used.
# Values are kept in local variables and exported only to the QScanner process of each attempt.
TOKEN="${IN_ACCESS_TOKEN:-${QUALYS_ACCESS_TOKEN:-}}"
CLIENT_ID="${IN_CLIENT_ID:-${QUALYS_CLIENT_ID:-}}"
CLIENT_SECRET="${IN_CLIENT_SECRET:-${QUALYS_CLIENT_SECRET:-}}"
POD="${IN_POD:-${QUALYS_POD:-}}"
unset IN_ACCESS_TOKEN IN_CLIENT_ID IN_CLIENT_SECRET QUALYS_ACCESS_TOKEN QUALYS_CLIENT_ID QUALYS_CLIENT_SECRET

HAS_OAUTH=false
[ -n "$CLIENT_ID" ] && [ -n "$CLIENT_SECRET" ] && HAS_OAUTH=true
HAS_TOKEN=false
[ -n "$TOKEN" ] && HAS_TOKEN=true
HAS_CREDS=false
{ [ "$HAS_OAUTH" = true ] || [ "$HAS_TOKEN" = true ]; } && HAS_CREDS=true

# auto: get-report when credentials are set, otherwise inventory-only (the only offline mode).
MODE="$(nospace "${IN_MODE:-auto}" | tr '[:upper:]' '[:lower:]')"
if [ "$MODE" = "auto" ]; then
  if [ "$HAS_CREDS" = true ]; then MODE=get-report; else MODE=inventory-only; fi
  echo "::notice::mode 'auto' resolved to '$MODE'."
fi
case "$MODE" in
  inventory-only | scan-only | get-report | evaluate-policy) ;;
  *) err "Unsupported mode '$IN_MODE'. Expected one of: auto, inventory-only, scan-only, get-report, evaluate-policy." ;;
esac
if [ "$MODE" != "inventory-only" ]; then
  [ "$HAS_CREDS" = true ] \
    || err "Mode '$MODE' needs credentials: set client-id + client-secret and/or access-token (inputs or QUALYS_* env)."
  [ -n "$POD" ] || err "Mode '$MODE' needs a pod (input or QUALYS_POD env)."
fi

# The `secret` scan type downloads its rules from the Qualys backend in every mode, inventory-only included.
# Without credentials and a pod it is dropped, so an offline inventory-only scan still works.
SCAN_TYPES="$(nospace "${IN_SCAN_TYPES:-}")"
if [[ ",$SCAN_TYPES," == *",secret,"* ]] && { [ "$HAS_CREDS" != true ] || [ -z "$POD" ]; }; then
  SCAN_TYPES="$(printf '%s' ",$SCAN_TYPES," | sed 's/,secret,/,/g; s/^,//; s/,$//')"
  [ -n "$SCAN_TYPES" ] || err "Scan type 'secret' needs credentials and a pod (inputs or QUALYS_* env)."
  echo "::warning::Scan type 'secret' needs credentials and a pod; scanning '$SCAN_TYPES' only."
fi

OUT_DIR="${RUNNER_TEMP:-/tmp}/qscanner-output"
mkdir -p "$OUT_DIR" || err "Cannot create '$OUT_DIR'."

# qscanner <global options> code <command options> .
GLOBAL_ARGS=(--output-dir "$OUT_DIR")
[ -n "$POD" ] && GLOBAL_ARGS+=(--pod "$POD")
CMD_ARGS=(--mode "$MODE")
[ -n "$SCAN_TYPES" ] && CMD_ARGS+=(--scan-types "$SCAN_TYPES")
case "$MODE" in get-report | evaluate-policy) CMD_ARGS+=(--report-format "table,json,sarif") ;; esac
[ "$MODE" = "evaluate-policy" ] && [ -n "${IN_POLICY_TAGS:-}" ] && CMD_ARGS+=(--policy-tags "$(nospace "$IN_POLICY_TAGS")")

# Runs QScanner with exactly one Qualys credential set ($1: oauth | access-token | none), exported only to that
# process. Credentials go through environment variables (as recommended by QScanner), never as flags.
run_qscanner() {
  echo "::group::qscanner ${GLOBAL_ARGS[*]} code ${CMD_ARGS[*]} .  [auth: $1]"
  (
    case "$1" in
      oauth) export QUALYS_CLIENT_ID="$CLIENT_ID" QUALYS_CLIENT_SECRET="$CLIENT_SECRET" ;;
      access-token) export QUALYS_ACCESS_TOKEN="$TOKEN" ;;
    esac
    exec "$QSCANNER_BIN" "${GLOBAL_ARGS[@]}" code "${CMD_ARGS[@]}" .
  )
  RC=$?
  echo "::endgroup::"
}

# Credentials are used in every mode when set. OAuth first; if it fails with an authentication-type error
# (1 = generic error, 61 = unauthorized), retry once with the access token when one is set.
MARKER="$(mktemp)"
if [ "$HAS_OAUTH" = true ]; then
  run_qscanner oauth
  if { [ "$RC" -eq 1 ] || [ "$RC" -eq 61 ]; } && [ "$HAS_TOKEN" = true ]; then
    echo "::warning::QScanner failed with OAuth credentials (exit code $RC); retrying with the access token."
    run_qscanner access-token
  fi
elif [ "$HAS_TOKEN" = true ]; then
  run_qscanner access-token
else
  run_qscanner none
fi

SARIF_FILE="$(find "$OUT_DIR" -type f -newer "$MARKER" -iname '*.sarif*' 2>/dev/null | head -n 1)"
rm -f "$MARKER"

POLICY_RESULT=""
if [ "$MODE" = "evaluate-policy" ]; then
  case "$RC" in 0) POLICY_RESULT=ALLOW ;; 42) POLICY_RESULT=DENY ;; 43) POLICY_RESULT=AUDIT ;; esac
fi

FAIL_RC=""
case "$RC" in
  0) ;;
  43) echo "::warning::Policy evaluation returned AUDIT (exit code 43): no policy matched the given tags." ;;
  *) FAIL_RC="$RC" ;;
esac

{
  echo "exit-code=$RC"
  echo "policy-result=$POLICY_RESULT"
  echo "sarif-file=$SARIF_FILE"
  echo "output-dir=$OUT_DIR"
  echo "fail-rc=$FAIL_RC"
} >> "${GITHUB_OUTPUT:-/dev/null}"

exit 0
