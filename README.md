# Qualys QScanner GitHub Action

Scans the source code of your repository with [Qualys QScanner](https://docs.qualys.com/en/qscanner/latest/qscanner_usage/use_qscanner.htm) for vulnerable dependencies (**SCA**) and **secrets**, and publishes the findings to the GitHub **Security** tab (code scanning, SARIF).

## Usage

1. Add Qualys credentials as repository **secrets**: `QUALYS_CLIENT_ID` + `QUALYS_CLIENT_SECRET` (OAuth) and/or `QUALYS_ACCESS_TOKEN`.
2. Add your platform POD (see [platform identification](https://www.qualys.com/platform-identification/)) as the repository **variable** `QUALYS_POD`.
3. Add the workflow (replace `<owner>/<repo>@<ref>` with this action's repository and version):

```yaml
name: QScanner
on:
  push:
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
        with:
          persist-credentials: false
      - uses: <owner>/<repo>@<ref>
        with:
          client-id: ${{ secrets.QUALYS_CLIENT_ID }}
          client-secret: ${{ secrets.QUALYS_CLIENT_SECRET }}
          access-token: ${{ secrets.QUALYS_ACCESS_TOKEN }}
          pod: ${{ vars.QUALYS_POD }}
```

The action scans the checked-out workspace (`qscanner code .`).

## Authentication

Each credential comes from the input or, when the input is empty, from the matching `QUALYS_CLIENT_ID`, `QUALYS_CLIENT_SECRET`, `QUALYS_ACCESS_TOKEN` or `QUALYS_POD` environment variable. When both OAuth and an access token are set, OAuth is tried first; if QScanner exits with `1` or `61`, the scan is retried once with the access token. Credentials reach QScanner only through environment variables, never as command-line flags.

## Inputs

| Input | Default | Description |
| --- | --- | --- |
| `client-id` / `client-secret` | | Qualys OAuth client |
| `access-token` | | Qualys access token (alone, or as OAuth fallback) |
| `pod` | | Qualys platform POD |
| `mode` | `auto` | `auto`, `inventory-only`, `scan-only`, `get-report` or `evaluate-policy`. `auto` = `get-report` with credentials, else `inventory-only` |
| `scan-types` | `sca,secret` | QScanner scan types |
| `policy-tags` | | Policy tags for `evaluate-policy` |
| `qscanner-version` | `latest` | QScanner version (v5.1.0+) |
| `sarif-category` | `qualys-qscanner` | Code scanning category |
| `upload-artifact` / `artifact-name` | `false` / `qscanner-output` | Upload the QScanner output directory as an artifact |

## Outputs

`exit-code`, `policy-result` (`ALLOW` / `DENY` / `AUDIT`), `sarif-file`, `output-dir`.

The step fails on any non-zero QScanner exit code except `43` (policy `AUDIT`, logged as a warning).

## Development

```
action.yml          composite action
scripts/install.sh  installs QScanner via Qualys' download_qscanner.sh
scripts/scan.sh     validates inputs, runs QScanner, sets outputs
tests/run.sh        unit tests (QScanner replaced by tests/stub/qscanner)
```

Run the tests with `bash tests/run.sh`.
