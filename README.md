# Qualys QScanner GitHub Action

[![CI](https://github.com/Qualys/qscanner-action/actions/workflows/ci.yml/badge.svg)](https://github.com/Qualys/qscanner-action/actions/workflows/ci.yml)

Scan source code, container images and build artifacts with [Qualys QScanner](https://docs.qualys.com/en/qscanner/latest/qscanner_usage/use_qscanner.htm) and publish the findings to the GitHub **Security** tab (code scanning, SARIF).

- Scan **code** (SCA, secrets), **container images**, **image archives**, **root filesystems** and **archives**.
- Gate builds on **Qualys policy evaluation** (`ALLOW` / `DENY` / `AUDIT`).
- **OAuth** with automatic fallback to an access token. Credentials only reach QScanner through environment variables and are masked in logs.
- Installs QScanner with TLS-verified downloads and a **SHA256 check**. The binary and QScanner's data (java-db, layer cache) are **cached** between runs.
- Linux (x64, arm64) and macOS runners.

## Table of contents

- [Quick start](#quick-start)
- [Usage](#usage)
  - [Scan a repository](#scan-a-repository)
  - [Scan a container image built in the workflow](#scan-a-container-image-built-in-the-workflow)
  - [Scan an image in a private registry](#scan-an-image-in-a-private-registry)
  - [Fail the build on policy](#fail-the-build-on-policy)
  - [Run without Qualys credentials (inventory-only)](#run-without-qualys-credentials-inventory-only)
  - [Several scans in one job](#several-scans-in-one-job)
  - [Generate an SBOM](#generate-an-sbom)
  - [Without GitHub code scanning](#without-github-code-scanning)
- [Authentication](#authentication)
- [Inputs](#inputs)
- [Outputs](#outputs)
- [Caching](#caching)
- [Versioning and security](#versioning-and-security)
- [QScanner version support](#qscanner-version-support)
- [Troubleshooting](#troubleshooting)
- [Development](#development)

## Quick start

1. Add Qualys credentials as repository or organization **secrets**: `QUALYS_CLIENT_ID` + `QUALYS_CLIENT_SECRET` (OAuth, recommended by Qualys) and/or `QUALYS_ACCESS_TOKEN`.
2. Add your platform POD (`US1`, `US2`, `EU1`, `IN1`, ...; see [platform identification](https://www.qualys.com/platform-identification/)) as the repository **variable** `QUALYS_POD`.
3. Add the workflow:

```yaml
name: QScanner
on:
  push:
    branches: [main]
  pull_request:

permissions:
  contents: read

jobs:
  qscanner:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      security-events: write   # upload SARIF to code scanning
    steps:
      - uses: actions/checkout@v6
      - uses: Qualys/qscanner-action@v1
        with:
          client-id: ${{ secrets.QUALYS_CLIENT_ID }}
          client-secret: ${{ secrets.QUALYS_CLIENT_SECRET }}
          pod: ${{ vars.QUALYS_POD }}
```

Findings show up under **Security → Code scanning**, and the job summary shows the scan result. On private repositories, code scanning needs GitHub Advanced Security (Code Security).

More complete workflows are in [examples/qscanner.yml](examples/qscanner.yml).

## Usage

### Scan a repository

`command: code` is the default. It scans the checked-out repository (`target: .`). The checkout needs at least one commit, which `actions/checkout` gives you.

```yaml
- uses: Qualys/qscanner-action@v1
  with:
    client-id: ${{ secrets.QUALYS_CLIENT_ID }}
    client-secret: ${{ secrets.QUALYS_CLIENT_SECRET }}
    pod: ${{ vars.QUALYS_POD }}
    scan-types: sca,secret
    exclude-dirs: '**/testdata,**/node_modules'
```

### Scan a container image built in the workflow

QScanner finds the image in the runner's local Docker engine, so nothing has to be pushed.

```yaml
- name: Build image
  run: docker build -t my-app:${{ github.sha }} .

- uses: Qualys/qscanner-action@v1
  with:
    command: image
    target: my-app:${{ github.sha }}
    client-id: ${{ secrets.QUALYS_CLIENT_ID }}
    client-secret: ${{ secrets.QUALYS_CLIENT_SECRET }}
    pod: ${{ vars.QUALYS_POD }}
    scan-types: pkg,secret
    sarif-category: qscanner-image
```

Use `command: image-archive` with a `docker save` / OCI tarball as `target` to scan an image without a Docker engine. Pass `--platform linux/arm64` in `extra-args` to pick one platform of a multi-arch image.

### Scan an image in a private registry

```yaml
- uses: Qualys/qscanner-action@v1
  with:
    command: image
    target: registry.example.com/team/app:1.4.2
    registry-username: ${{ secrets.REGISTRY_USERNAME }}
    registry-password: ${{ secrets.REGISTRY_PASSWORD }}   # or registry-token
    client-id: ${{ secrets.QUALYS_CLIENT_ID }}
    client-secret: ${{ secrets.QUALYS_CLIENT_SECRET }}
    pod: ${{ vars.QUALYS_POD }}
```

The same registry inputs authenticate the clone of a private remote repository with `command: code` and a clone URL as `target`. For AWS ECR, Azure ACR and Google registries, QScanner reads the cloud provider's standard environment variables (for example from `aws-actions/configure-aws-credentials`).

### Fail the build on policy

Policies are defined in Qualys. With `mode: evaluate-policy`, QScanner returns `ALLOW`, `DENY` (exit code 42) or `AUDIT` (exit code 43, no policy matched the tags).

```yaml
- uses: Qualys/qscanner-action@v1
  id: qscanner
  with:
    mode: evaluate-policy
    policy-tags: <policy-tag>   # replace with the tag(s) of the policies in your Qualys account
    client-id: ${{ secrets.QUALYS_CLIENT_ID }}
    client-secret: ${{ secrets.QUALYS_CLIENT_SECRET }}
    pod: ${{ vars.QUALYS_POD }}
    # fail-on-policy-deny: 'true'    (default)
    # fail-on-policy-audit: 'false'  (default)

- if: ${{ always() }}
  run: echo "Policy result ${{ steps.qscanner.outputs.policy-result }}"
```

The SARIF report and artifacts are uploaded *before* the step fails, so the findings behind a `DENY` are always visible.

To gate without a Qualys policy, use the `findings-count` output:

```yaml
- if: ${{ steps.qscanner.outputs.findings-count != '' && steps.qscanner.outputs.findings-count != '0' }}
  run: |
    echo "::error::QScanner reported ${{ steps.qscanner.outputs.findings-count }} findings"
    exit 1
```

### Run without Qualys credentials (inventory-only)

`mode: auto` (the default) switches to `inventory-only` when there are no credentials. In that mode QScanner only collects the inventory locally and doesn't contact the Qualys platform, so no vulnerability report or SARIF is produced. This is what happens on pull requests from forks, which receive no secrets. You can also set it explicitly:

```yaml
- uses: Qualys/qscanner-action@v1
  with:
    mode: inventory-only
    upload-sarif: 'false'
    upload-artifact: 'true'
```

### Several scans in one job

The first call installs QScanner and puts it on `PATH`. Later calls can skip the setup. Give each scan its own `sarif-category` and `artifact-name`.

```yaml
- uses: Qualys/qscanner-action@v1
  with:
    sarif-category: qscanner-code
    client-id: ${{ secrets.QUALYS_CLIENT_ID }}
    client-secret: ${{ secrets.QUALYS_CLIENT_SECRET }}
    pod: ${{ vars.QUALYS_POD }}

- uses: Qualys/qscanner-action@v1
  with:
    skip-setup: 'true'
    command: image
    target: my-app:${{ github.sha }}
    sarif-category: qscanner-image
    client-id: ${{ secrets.QUALYS_CLIENT_ID }}
    client-secret: ${{ secrets.QUALYS_CLIENT_SECRET }}
    pod: ${{ vars.QUALYS_POD }}
```

### Generate an SBOM

```yaml
- uses: Qualys/qscanner-action@v1
  with:
    command: image
    target: my-app:${{ github.sha }}
    format: spdx,cyclonedx
    report-format: table,json,cyclonedx
    upload-artifact: 'true'
    artifact-name: sbom
    client-id: ${{ secrets.QUALYS_CLIENT_ID }}
    client-secret: ${{ secrets.QUALYS_CLIENT_SECRET }}
    pod: ${{ vars.QUALYS_POD }}
```

Which formats are written depends on the command and QScanner version. For example, SBOMs for `code` assets need QScanner v5.4.0+.

### Without GitHub code scanning

Set `upload-sarif: 'false'` and use `upload-artifact: 'true'` to keep the reports as a workflow artifact, or read them from the `output-dir` / `sarif-file` outputs.

## Authentication

Each credential comes from the action input or, when the input is empty, from the matching environment variable of the workflow or job:

| Input | Environment variable |
| --- | --- |
| `client-id` / `client-secret` | `QUALYS_CLIENT_ID` / `QUALYS_CLIENT_SECRET` |
| `access-token` | `QUALYS_ACCESS_TOKEN` |
| `pod` | `QUALYS_POD` |

```yaml
env:
  QUALYS_CLIENT_ID: ${{ secrets.QUALYS_CLIENT_ID }}
  QUALYS_CLIENT_SECRET: ${{ secrets.QUALYS_CLIENT_SECRET }}
  QUALYS_POD: US1
steps:
  - uses: Qualys/qscanner-action@v1
```

| Provided | Behaviour |
| --- | --- |
| OAuth only | OAuth |
| Access token only | Access token (QScanner logs that tokens are deprecated) |
| Both | OAuth first. If QScanner exits with `1` or `61` (how authentication errors surface), it retries once with the access token and logs a warning. `auth-method` reports `access-token-fallback`. |
| Only one of client-id / client-secret | Warning, OAuth ignored |

Each QScanner run receives only one credential set, through environment variables and never as command-line flags. Secrets are masked in the log, including multi-line values and values that don't come from `secrets.*`. Credential flags in `extra-args` are rejected. Use `client-type: subscription` for subscription-level OAuth clients (QScanner v5.2.0+).

`rootfs` and `archive` need a Qualys client with the *QScanner Scan Dev* permission.

## Inputs

All inputs are optional.

**What to scan**

| Input | Default | Description |
| --- | --- | --- |
| `command` | `code` | `code`, `image`, `image-archive` (`tar` is an alias), `rootfs`, `archive` |
| `target` | `.` for code | Path or clone URL (`code`), image reference (`image`), file (`image-archive`, `archive`), directory (`rootfs`) |
| `mode` | `auto` | `auto`, `inventory-only`, `scan-only`, `get-report`, `evaluate-policy`. `auto` = `get-report` with credentials, else `inventory-only` |
| `scan-types` | QScanner default | Comma separated, e.g. `pkg,secret` (image) or `sca,secret` (code). `all` needs v5.4.0+ |
| `policy-tags` | | Policy tags for `evaluate-policy` |
| `qualys-tags` | | Tags applied to the asset in Qualys |
| `exclude-dirs` / `exclude-files` | | Comma separated glob patterns to skip |
| `scan-timeout` | QScanner default | e.g. `20m` |
| `extra-args` | | Additional QScanner options, split on whitespace |

**Qualys platform and credentials:** `client-id`, `client-secret`, `client-type`, `access-token`, `pod`, `gateway-url` (for PODs not covered by `pod`). See [Authentication](#authentication).

**Private registries and repositories:** `registry-username`, `registry-password`, `registry-token`.

**Output**

| Input | Default | Description |
| --- | --- | --- |
| `report-format` | `table,json` | `table`, `json`, `sarif`, `gitlab`, `cyclonedx`. `sarif` is added when `upload-sarif` is true |
| `format` | QScanner default | Inventory formats: `json`, `spdx`, `spdx-tlv`, `cyclonedx`, `table`, `db` |
| `output-dir` | `$RUNNER_TEMP/qscanner-output` | Where QScanner writes its output |
| `log-level` | `info` | `trace`, `debug`, `info`, `warn`, `error`, `fatal` |
| `upload-sarif` | `true` | Upload SARIF to code scanning (needs `security-events: write`) |
| `sarif-category` | `qualys-qscanner` | Distinct value per scan in one workflow |
| `upload-artifact` | `false` | Upload `output-dir` as a workflow artifact |
| `artifact-name` | `qscanner-output` | Unique per workflow run |
| `job-summary` | `true` | Write the result to the job summary |

**Gating:** `fail-on-policy-deny` (default `true`), `fail-on-policy-audit` (default `false`).

**Setup**

| Input | Default | Description |
| --- | --- | --- |
| `qscanner-version` | `latest` | e.g. `v5.2.0`. Pin it for reproducible builds |
| `skip-setup` | `false` | Use the `qscanner` already on `PATH` |
| `cache` | `true` | Cache the binary and QScanner data with `actions/cache` |

## Outputs

| Output | Description |
| --- | --- |
| `exit-code` | QScanner exit code ([codes](#troubleshooting)) |
| `policy-result` | `ALLOW`, `DENY` or `AUDIT` (only with `evaluate-policy`) |
| `sarif-file` | Path of the SARIF report (empty if none) |
| `findings-count` | Number of results in the SARIF report |
| `output-dir` | Directory with all QScanner output |
| `auth-method` | `oauth`, `access-token`, `access-token-fallback` or `none` |
| `qscanner-path` | Path of the QScanner binary |
| `qscanner-version` | QScanner version used, e.g. `v5.2.0-3` |

## Caching

With `cache: 'true'` (default) the action uses `actions/cache` for:

- the QScanner binary, keyed by version and platform, so repeated runs don't download it again;
- QScanner's cache directory, including java-db (Java SCA) and the image layer cache, refreshed daily.

The secret-detection configuration that QScanner downloads from the Qualys platform is excluded from the cache. Set `cache: 'false'` to turn caching off, for example on self-hosted runners that keep their tool cache.

## Versioning and security

- Reference a major version (`@v1`), which moves to each `v1.x.y` release, or pin the full commit SHA of a release for maximum supply-chain safety (`uses: Qualys/qscanner-action@<sha> # v1.0.0`) and let Dependabot update it.
- Grant only `contents: read` and `security-events: write`.
- The action's own dependencies (`actions/cache`, `actions/upload-artifact`, `github/codeql-action/upload-sarif`) are pinned to commit SHAs.
- QScanner is downloaded over verified TLS from the URLs published by Qualys, and the binary's SHA256 is checked before use.
- All inputs reach the scripts through environment variables, never through `${{ }}` interpolation in shell code.

## QScanner version support

| Feature | Minimum QScanner |
| --- | --- |
| `code` command | v5.1.0 |
| `client-type`, exit codes 60/61 | v5.2.0 |
| `image-archive` name (older versions use `tar`; the action maps it) | v5.3.0 |
| Policy evaluation for `code` | v5.3.0 |
| `scan-types: all`, SBOM / secret upload for code | v5.4.0 |

## Troubleshooting

| Exit code | Meaning | What to check |
| --- | --- | --- |
| 1 | Generic error, often authentication | credentials, pod |
| 2 | Invalid parameter | inputs / `extra-args` against the QScanner version |
| 10 | Artifact failed | for `code`: the checkout needs a commit (`actions/checkout`) |
| 40 / 41 | Could not fetch the report / policy result | Qualys platform connectivity, permissions |
| 42 / 43 | Policy `DENY` / `AUDIT` | Qualys policies, `policy-tags` |
| 60 / 61 | Network timeout / unauthorized | runner connectivity, credentials and pod |

All exit codes are listed in the QScanner documentation. Set `log-level: debug` for more detail. The action also prints a hint for the common codes. Windows runners are not supported.

## Development

```
action.yml                    composite action
scripts/install.sh            resolves, downloads, verifies and caches QScanner
scripts/scan.sh               validates inputs, runs QScanner, sets outputs and the job summary
tests/run.sh                  unit tests (bash only, QScanner replaced by tests/stub/qscanner)
examples/qscanner.yml         consumer workflow examples
.github/workflows/ci.yml      ShellCheck, actionlint, unit tests, smoke tests on Linux/macOS
.github/workflows/test.yml    manual integration test against the Qualys platform
.github/workflows/release.yml moves the major tag (v1) when a release is published
```

Run the tests with `bash tests/run.sh`.

**Releasing:** update [CHANGELOG.md](CHANGELOG.md), then publish a GitHub release with a `vX.Y.Z` tag (tick *Publish this Action to the GitHub Marketplace*). The release workflow moves `vX` to the new tag.
