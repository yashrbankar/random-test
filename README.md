# Qualys QScanner GitHub Action

Scans the source code of your repository with [Qualys QScanner](https://docs.qualys.com/en/qscanner/latest/qscanner_usage/use_qscanner.htm) for vulnerable dependencies (**SCA**) and **secrets**, and publishes the findings to the GitHub **Security** tab (code scanning, SARIF).

## Usage

1. Add Qualys credentials as repository **secrets**: `QUALYS_CLIENT_ID` + `QUALYS_CLIENT_SECRET` (OAuth) and/or `QUALYS_ACCESS_TOKEN`.
2. Add your platform POD (see [platform identification](https://www.qualys.com/platform-identification/)) — pass it as `--pod <POD>` in `args`.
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
    env:
      QUALYS_CLIENT_ID: ${{ secrets.QUALYS_CLIENT_ID }}
      QUALYS_CLIENT_SECRET: ${{ secrets.QUALYS_CLIENT_SECRET }}
      QUALYS_ACCESS_TOKEN: ${{ secrets.QUALYS_ACCESS_TOKEN }}
    permissions:
      contents: read
      security-events: write   # upload SARIF to code scanning
    steps:
      - uses: actions/checkout@v6
        with:
          persist-credentials: false
      - uses: <owner>/<repo>@<ref>
        with:
          args: code --mode get-report --scan-types sca,secret --pod US1 --report-format table,json,sarif --output-dir qscanner-output .
```

<<<<<<< HEAD
### Ready-to-use workflow templates

Copy one of the files below into your repository's `.github/workflows/` directory, then follow the steps above (secrets, POD, action reference):

| File | Use case |
| --- | --- |
| [`examples/qscanner.yml`](examples/qscanner.yml) | Scan on every push, pull request and manual run |
| [`examples/qscanner-daily.yml`](examples/qscanner-daily.yml) | Scheduled daily scan (cron) plus manual runs |

=======
>>>>>>> 2739314799ee004a549441e043b808be118a7884
## Pass-through of QScanner parameters

The action is a thin wrapper around the QScanner CLI. The `args` input is the **exact QScanner command line**, passed verbatim (space separated): the action adds no flags, no defaults and no parameter checks. **QScanner itself accepts or rejects the values.** Any QScanner global or command option (current or future) works without an action update.

For the code-scanning upload to work, the command must produce a SARIF report in a known directory:
- `--report-format table,json,sarif` generates the SARIF report, and
- `--output-dir <dir>` names the directory; the action reads it (it modifies nothing) to find the SARIF file and upload it.

Without `--output-dir` in `args`, the SARIF upload and the `sarif-file`/`output-dir` outputs are skipped.

## Authentication

Credentials are read by QScanner itself from the `QUALYS_CLIENT_ID`, `QUALYS_CLIENT_SECRET` and `QUALYS_ACCESS_TOKEN` environment variables, set on the job. The action does not handle credentials and never puts them on the command line — do not put credentials in `args`.

## Inputs

| Input | Default | Description |
| --- | --- | --- |
| `args` | (required) | The exact QScanner command line, passed verbatim, e.g. `code --mode get-report --scan-types sca,secret --pod US1 --report-format table,json,sarif --output-dir qscanner-output .` |
| `qscanner-version` | `latest` | QScanner version (v5.1.0+) |

To keep the raw QScanner output (reports, SARIF JSON) as a downloadable artifact, add your own upload step pointing at the `--output-dir` you set in `args`:

```yaml
- uses: actions/upload-artifact@v4
  with:
    name: qscanner-output
    path: qscanner-output   # the --output-dir from args
```

## Behavior

The action has no outputs: it runs your `args` and uploads the SARIF report to code scanning when one is found in `--output-dir`. The step fails on any non-zero QScanner exit code except `43` (policy `AUDIT`, logged as a warning).

## Development

```
action.yml          composite action
scripts/install.sh  installs QScanner via Qualys' download_qscanner.sh
scripts/scan.sh     runs the user's args verbatim, sets outputs
tests/run.sh        unit tests (QScanner replaced by tests/stub/qscanner)
```

Run the tests with `bash tests/run.sh`.