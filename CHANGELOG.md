# Changelog

All notable changes to this action are documented here. The project follows [Semantic Versioning](https://semver.org/).

## [1.0.0] - Unreleased

First public release.

### Added
- Scan `code`, `image`, `image-archive`, `rootfs` and `archive` targets with Qualys QScanner (`command` / `target` inputs).
- Modes `auto`, `inventory-only`, `scan-only`, `get-report` and `evaluate-policy`, with `fail-on-policy-deny` / `fail-on-policy-audit` gating.
- OAuth (`client-id` / `client-secret` / `client-type`) with fallback to `access-token` on exit codes 1 and 61. Credentials and the pod can also come from `QUALYS_*` environment variables.
- Private registry and repository credentials (`registry-username`, `registry-password`, `registry-token`).
- SARIF upload to GitHub code scanning, workflow artifact upload and job summary with SARIF result counts.
- Inputs `scan-types`, `policy-tags`, `qualys-tags`, `exclude-dirs`, `exclude-files`, `format`, `report-format`, `scan-timeout`, `extra-args`.
- Outputs `exit-code`, `policy-result`, `sarif-file`, `findings-count`, `output-dir`, `auth-method`, `qscanner-path`, `qscanner-version`.
- QScanner installation over verified TLS with a SHA256 check, `latest` or pinned versions, `skip-setup`, and caching of the binary and QScanner data (`cache`).
- Linux (x64, arm64) and macOS runners.
