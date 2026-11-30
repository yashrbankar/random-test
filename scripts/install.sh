#!/usr/bin/env bash
# Installs QScanner. Two phases so the binary can be cached with actions/cache between them:
#   install.sh resolve   -> resolves the version and artifact URL (step outputs: version, artifact-url, bin-dir, ...)
#   install.sh install   -> installs into bin-dir unless already there (step outputs: qscanner-path, qscanner-version)
#   install.sh parse <installer-script> <os-arch>   -> prints the artifact URL (used by tests)
#
# The binary is downloaded directly (TLS verified) and its SHA256 checked against the checksum shipped in the
# archive. Qualys' download_qscanner.sh is only executed as a fallback, because it disables TLS verification
# (`curl -k`) and extracts to a fixed /tmp path that collides between parallel jobs on one runner.
set -euo pipefail

INSTALLER_BASE="https://www.qualys.com/qscanner/download"
CURL=(curl -sSfL --proto '=https' --tlsv1.2 --retry 3 --retry-delay 2 --connect-timeout 30)

die() { echo "::error::$*"; exit 1; }
out() { [ -n "${GITHUB_OUTPUT:-}" ] && echo "$1=$2" >> "$GITHUB_OUTPUT"; return 0; }

detect_platform() {
  case "$(uname -s)" in
    Linux) OS=linux ;;
    Darwin) OS=darwin ;;
    *) die "Unsupported runner OS '$(uname -s)'. The QScanner action supports Linux and macOS runners." ;;
  esac
  case "$(uname -m)" in
    x86_64 | amd64) ARCH=amd64 ;;
    aarch64 | arm64) ARCH=arm64 ;;
    *) die "Unsupported runner architecture '$(uname -m)'." ;;
  esac
}

# Prints the archive URL for <os-arch> from a download_qscanner.sh script (empty if not found).
parse_artifact_url() {
  sed -n "s#^[[:space:]]*$2)[[:space:]]*echo[[:space:]]*\(https://[^;[:space:]]*\).*#\1#p" "$1" | head -n 1
}

# qscanner-5.2.0-3.linux-amd64.tar.gz -> 5.2.0-3
version_from_url() {
  local name="${1%%\?*}"
  name="${name##*/}"
  printf '%s' "$name" | sed -nE 's#^qscanner-(.*)\.(linux|darwin|windows)-[a-z0-9]+\..*#\1#p'
}

sha256_of() {
  if command -v sha256sum > /dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'; else shasum -a 256 "$1" | awk '{print $1}'; fi
}

resolve() {
  detect_platform
  out date "$(date -u +%Y-%m-%d)"
  out os-arch "$OS-$ARCH"
  if [ "${SKIP_SETUP:-false}" = "true" ]; then
    echo "skip-setup is true: using the qscanner binary from PATH."
    return 0
  fi

  local requested work script url version
  requested="$(printf '%s' "${QSCANNER_VERSION:-latest}" | tr '[:upper:]' '[:lower:]' | tr -d ' ')"
  [ -n "$requested" ] || requested=latest
  if [ "$requested" != "latest" ]; then
    requested="v${requested#v}"
    printf '%s' "$requested" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+$' \
      || die "Invalid qscanner-version '$QSCANNER_VERSION'. Use a release such as v5.2.0, or latest."
  fi

  work="$(mktemp -d "${RUNNER_TEMP:-/tmp}/qscanner-setup.XXXXXX")"
  script="$work/download_qscanner.sh"
  echo "Fetching QScanner $requested installer from $INSTALLER_BASE/$requested/download_qscanner.sh"
  "${CURL[@]}" -o "$script" "$INSTALLER_BASE/$requested/download_qscanner.sh" \
    || die "Could not download QScanner $requested. Check that qscanner-version is a published release (e.g. v5.2.0)."

  url="$(parse_artifact_url "$script" "$OS-$ARCH")"
  version="$(version_from_url "$url")"
  if [ -n "$url" ] && [ -n "$version" ]; then
    echo "Resolved QScanner $version for $OS-$ARCH"
    out version "$version"
    out artifact-url "$url"
    out bin-dir "${RUNNER_TOOL_CACHE:-${RUNNER_TEMP:-/tmp}}/qscanner/$version/$OS-$ARCH"
  elif grep -Eq "^[[:space:]]*$OS-$ARCH\)[[:space:]]*echo[[:space:]]*;;" "$script"; then
    die "QScanner $requested publishes no binary for $OS-$ARCH."
  else
    echo "::warning::Could not read the artifact URL from the QScanner installer; falling back to running download_qscanner.sh."
  fi
  out installer "$script"
}

install() {
  detect_platform
  local bin version
  if [ "${SKIP_SETUP:-false}" = "true" ]; then
    bin="$(command -v qscanner || true)"
    [ -n "$bin" ] || die "skip-setup is true but no qscanner binary is on PATH. Run the action once without skip-setup first."
  else
    local bin_dir="${BIN_DIR:-}" work
    if [ -n "$bin_dir" ] && [ -x "$bin_dir/qscanner" ]; then
      echo "Using cached QScanner $RESOLVED_VERSION at $bin_dir"
    else
      work="$(mktemp -d "${RUNNER_TEMP:-/tmp}/qscanner-install.XXXXXX")"
      if [ -n "${ARTIFACT_URL:-}" ]; then
        echo "Downloading ${ARTIFACT_URL%%\?*}"
        "${CURL[@]}" -o "$work/qscanner.tar.gz" "$ARTIFACT_URL" || die "Could not download the QScanner archive."
        mkdir -p "$work/x"
        tar -xzf "$work/qscanner.tar.gz" -C "$work/x" || die "Could not extract the QScanner archive."
        [ -f "$work/x/qscanner.sha256" ] || die "The QScanner archive has no qscanner.sha256 checksum file."
        local expected actual
        expected="$(awk '{print $1; exit}' "$work/x/qscanner.sha256")"
        actual="$(sha256_of "$work/x/qscanner")"
        [ "$expected" = "$actual" ] || die "QScanner checksum mismatch (expected $expected, got $actual)."
        echo "Checksum verified: $actual"
        mkdir -p "$bin_dir"
        cp -R "$work/x/." "$bin_dir/"
      else
        # Fallback: Qualys' installer writes the binary to ./<os>-<arch>/ in the working directory.
        if [ -z "${INSTALLER:-}" ] || [ ! -f "$INSTALLER" ]; then die "QScanner installer not found."; fi
        (cd "$work" && bash "$INSTALLER") || die "download_qscanner.sh failed."
        [ -x "$work/$OS-$ARCH/qscanner" ] || die "QScanner binary not found after running the installer (expected $OS-$ARCH/qscanner)."
        bin_dir="$work/$OS-$ARCH"
      fi
      rm -f "$work/qscanner.tar.gz"
    fi
    bin="$bin_dir/qscanner"
    chmod +x "$bin"
    echo "$bin_dir" >> "${GITHUB_PATH:-/dev/null}"
  fi

  version="${RESOLVED_VERSION:-}"
  if [ -z "$version" ] || [ "${SKIP_SETUP:-false}" = "true" ]; then
    # `qscanner --version` prints e.g. "qscanner version 5.2.0-3"
    version="$("$bin" --version 2>/dev/null | awk '/version/ {print $NF; exit}' || true)"
  fi
  version="${version#v}"
  echo "QScanner ${version:-(unknown version)} at $bin"
  out qscanner-path "$bin"
  out qscanner-version "${version:+v$version}"
}

case "${1:-}" in
  resolve) resolve ;;
  install) install ;;
  parse) parse_artifact_url "$2" "$3" ;;
  version-from-url) version_from_url "$2" ;;
  *) echo "usage: $0 resolve|install|parse <script> <os-arch>|version-from-url <url>" >&2; exit 2 ;;
esac
