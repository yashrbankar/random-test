#!/usr/bin/env bash
# Installs the requested QScanner version and exposes its path as the `qscanner-path` step output.
set -euo pipefail

: "${QSCANNER_VERSION:?qscanner-version input is required}"
VERSION="v${QSCANNER_VERSION#v}"

case "$(uname -s)" in
  Linux) OS=linux ;;
  Darwin) OS=darwin ;;
  *) echo "::error::Unsupported runner OS '$(uname -s)'. QScanner action supports Linux and macOS runners."; exit 1 ;;
esac
case "$(uname -m)" in
  x86_64 | amd64) ARCH=amd64 ;;
  aarch64 | arm64) ARCH=arm64 ;;
  *) echo "::error::Unsupported runner architecture '$(uname -m)'."; exit 1 ;;
esac

CACHE_ROOT="${RUNNER_TOOL_CACHE:-${RUNNER_TEMP:-/tmp}}/qscanner/${VERSION}"
BIN="$CACHE_ROOT/$OS-$ARCH/qscanner"

if [ -x "$BIN" ]; then
  echo "Using cached QScanner $VERSION at $BIN"
else
  WORK_DIR="$(mktemp -d)"
  trap 'rm -rf "$WORK_DIR"' EXIT
  cd "$WORK_DIR"
  URL="https://www.qualys.com/qscanner/download/${VERSION}/download_qscanner.sh"
  echo "Downloading QScanner installer from $URL"
  if ! curl -sSfL --retry 3 -o download_qscanner.sh "$URL"; then
    echo "::error::Could not download QScanner $VERSION. Check that qscanner-version is a valid release (e.g. v5.2.0)."
    exit 1
  fi
  bash download_qscanner.sh
  if [ ! -x "$WORK_DIR/$OS-$ARCH/qscanner" ]; then
    echo "::error::QScanner binary not found after running the installer (expected $OS-$ARCH/qscanner)."
    exit 1
  fi
  mkdir -p "$(dirname "$BIN")"
  mv "$WORK_DIR/$OS-$ARCH/qscanner" "$BIN"
fi

"$BIN" --version || true
echo "qscanner-path=$BIN" >> "$GITHUB_OUTPUT"
