# Qualys QScanner GitHub Action

Scans the source code of your repository with [Qualys QScanner](https://docs.qualys.com/en/qscanner/latest/qscanner_usage/use_qscanner.htm) for vulnerable dependencies (**SCA**) and **secrets**, and publishes the findings to the GitHub **Security** tab (code scanning, SARIF).

## Usage

1. Add Qualys credentials as repository **secrets**: `QUALYS_CLIENT_ID` + `QUALYS_CLIENT_SECRET` (OAuth) and/or `QUALYS_ACCESS_TOKEN`.
2. Add your platform POD (see [platform identification](https://www.qualys.com/platform-identification/)) as a repository **variable** named `QUALYS_POD` (Settings > Secrets and variables > Actions > Variables) — or pass it directly via the `pod` input.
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
          mode: get-report
          scan-types: sca,secret
          pod: ${{ vars.QUALYS_POD }}
          report-format: table,json,sarif
          output-dir: qscanner-output
          path: .
          # Optional: extra QScanner options, appended to the command verbatim, e.g.
          # args: --policy-tags dev,prod
```

### Ready-to-use workflow templates

Copy one of the files below into your repository's `.github/workflows/` directory, then follow the steps above (secrets, POD, action reference):

| File | Use case |
| --- | --- |
| [`examples/qscanner.yml`](examples/qscanner.yml) | Scan on every push, pull request and manual run |
| [`examples/qscanner-daily.yml`](examples/qscanner-daily.yml) | Scheduled daily scan (cron) plus manual runs |

## Pass-through of QScanner parameters

The action is a thin wrapper around the QScanner CLI. It builds the command line from its default inputs and then appends the `args` input **verbatim** (space separated): the action adds no flags on top of `args`, no parameter checks and no validation. **QScanner itself accepts or rejects the values.** Any QScanner global or command option (current or future) works by adding it to `args` — no action update needed.

For the code-scanning upload to work, the command must produce a SARIF report in a known directory:
- `--report-format table,json,sarif` generates the SARIF report (the `report-format` input default), and
- `--output-dir <dir>` names the directory (the `output-dir` input default); the action reads it (it modifies nothing) to find the SARIF file and upload it.

Without `--output-dir` in the command, the SARIF upload and the `sarif-file`/`output-dir` outputs are skipped.

## Authentication

Credentials are read by QScanner itself from the `QUALYS_CLIENT_ID`, `QUALYS_CLIENT_SECRET` and `QUALYS_ACCESS_TOKEN` environment variables, set on the job. The action does not handle credentials and never puts them on the command line — do not put credentials in `args`.

## Inputs

All inputs have defaults, so a bare `uses:` with no `with:` block scans the repository with the defaults. Change an input to override its default; `args` is only for extra QScanner options.

| Input | Default | Description |
| --- | --- | --- |
| `mode` | `get-report` | QScanner scan mode |
| `scan-types` | `sca,secret` | Comma-separated scan types |
| `pod` | *(empty)* | Your Qualys platform POD; `--pod` is only added when set |
| `report-format` | `table,json,sarif` | Comma-separated report formats; `sarif` is needed for the code-scanning upload |
| `output-dir` | `qscanner-output` | Directory QScanner writes its reports to; read by the action to find the SARIF file |
| `path` | `.` | Path to scan, relative to the repository root |
| `args` | *(empty)* | Extra QScanner options, appended to the command verbatim |
| `qscanner-version` | `latest` | QScanner version (v5.1.0+) |

The command the action runs is built as `code --mode <mode> --scan-types <scan-types> [--pod <pod>] --report-format <report-format> --output-dir <output-dir> <path>` with `args` appended, skipping each empty input.

To keep the raw QScanner output (reports, SARIF JSON) as a downloadable artifact, add your own upload step pointing at the `output-dir`:

```yaml
- uses: actions/upload-artifact@v4
  with:
    name: qscanner-output
    path: qscanner-output   # the output-dir input
```

## Behavior

The action has no outputs: it runs the QScanner command and uploads the SARIF report to code scanning when one is found in `--output-dir`. The step fails on any non-zero QScanner exit code except `43` (policy `AUDIT`, logged as a warning).

## Development

```
action.yml          composite action
scripts/install.sh  installs QScanner via Qualys' download_qscanner.sh
scripts/scan.sh     builds the command from the inputs and appends args, sets outputs
tests/run.sh        unit tests (QScanner replaced by tests/stub/qscanner)
```

Run the tests with `bash tests/run.sh`.