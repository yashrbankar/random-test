#!/usr/bin/env bash
# Installs QScanner by fetching Qualys' download_qscanner.sh and running it from a shared directory.
# Qualys' script downloads the binary, validates its SHA256 and writes <os>-<arch>/qscanner.
# Repeated runs reuse the installed binary instead of downloading again.
set -euo pipefail

INSTALLER_BASE="https://www.qualys.com/qscanner/download"
CURL=(curl -sSfL --proto '=https' --tlsv1.2)

die() { echo "::error::$*"; exit 1; }
out() { [ -n "${GITHUB_OUTPUT:-}" ] && echo "$1=$2" >> "$GITHUB_OUTPUT"; return 0; }

# Same detection and naming as Qualys' download_qscanner.sh; an unsupported OS/arch fails in that script.
OS="$(uname -s | tr '[:upper:]' '[:lower:]')"
ARCH="$(uname -m | tr '[:upper:]' '[:lower:]')"
case "$ARCH" in
  x86_64 | amd64) ARCH=amd64 ;;
  aarch64 | arm64) ARCH=arm64 ;;
esac

requested="${QSCANNER_VERSION:-latest}"

dir="${RUNNER_TOOL_CACHE:-${RUNNER_TEMP:-/tmp}}/qscanner"
bin="$dir/$OS-$ARCH/qscanner"
if [ ! -x "$bin" ]; then
  mkdir -p "$dir"
  "${CURL[@]}" -o "$dir/download_qscanner.sh" "$INSTALLER_BASE/$requested/download_qscanner.sh" \
    || die "Could not download QScanner $requested. Check that qscanner-version is a published release (e.g. v5.2.0)."
  (cd "$dir" && bash download_qscanner.sh) || die "download_qscanner.sh failed."
  [ -x "$bin" ] || die "QScanner binary not found after running the installer (expected $OS-$ARCH/qscanner)."
fi

version="$("$bin" --version 2>/dev/null | awk '/version/ {print $NF; exit}' || true)"
out date "$(date -u +%Y-%m-%d)"
out os-arch "$OS-$ARCH"
out qscanner-path "$bin"
out qscanner-version "${version:+v$version}"