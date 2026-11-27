# Qualys QScanner GitHub Action

Scan container images, image archives and source code with [Qualys QScanner](https://docs.qualys.com/en/qscanner/latest/qscanner_usage/use_qscanner.htm) and publish findings to the GitHub **Security** tab (code scanning, SARIF).

## Usage

```yaml
permissions:
  contents: read
  security-events: write
steps:
  - uses: actions/checkout@v4
  - uses: Qualys/qscanner-action@v1
    with:
      access-token: ${{ secrets.QUALYS_ACCESS_TOKEN }}
      pod: ${{ vars.QUALYS_POD }}      # US1, US2, US3, EU1, CA1, IN1 ...
      qscanner-version: v5.2.0
      scan-command: image              # image | tar | code
      target: myorg/myapp:latest
      mode: evaluate-policy
      policy-tags: dev,all
```

Full workflows: [examples/qscanner.yml](examples/qscanner.yml). Manual test workflow: [.github/workflows/test.yml](.github/workflows/test.yml).

## Setup

1. Create a Qualys access token and add it as secret `QUALYS_ACCESS_TOKEN` (repo or organization level). OAuth (`client-id` / `client-secret`) is supported as an alternative.
2. Add your POD as variable `QUALYS_POD`.
3. Grant `security-events: write` to the job (needed for SARIF upload; code scanning requires GitHub Advanced Security on private repos).

## Inputs

| Input | Required | Default | Description |
| --- | --- | --- | --- |
| `qscanner-version` | yes | | QScanner version, e.g. `v5.2.0` (`code` needs >= `v5.1.0`) |
| `target` | yes | | Image name/SHA, `.tar` path, or code path / clone URL |
| `scan-command` | no | `image` | `image`, `tar`, `code` |
| `mode` | no | `get-report` | `inventory-only`, `scan-only`, `get-report`, `evaluate-policy` |
| `access-token` | no* | | Qualys access token (*required unless OAuth or `inventory-only`) |
| `client-id` / `client-secret` | no | | Qualys OAuth credentials |
| `pod` | no* | | Qualys POD (*required unless `gateway-url` or `inventory-only`) |
| `gateway-url` | no | | Custom gateway URL for unlisted PODs |
| `scan-types` | no | | e.g. `pkg,secret,compliance` (image) or `sca` (code) |
| `policy-tags` | no | | Policy tags for `evaluate-policy` |
| `report-format` | no | `table,json` | Report formats; `sarif` added when `upload-sarif` is true |
| `output-dir` | no | `$RUNNER_TEMP/qscanner-output` | Report directory |
| `log-level` | no | `info` | `debug`, `info`, `warn`, `error`, `fatal` |
| `scan-timeout` | no | | e.g. `10m` (QScanner default 5m) |
| `registry-username` / `registry-password` / `registry-token` | no | | Private registry credentials (passed via env) |
| `upload-sarif` | no | `true` | Upload SARIF to code scanning |
| `sarif-category` | no | `qualys-qscanner` | SARIF category (use distinct values per scan) |
| `upload-artifact` | no | `false` | Upload output dir as artifact |
| `artifact-name` | no | `qscanner-output` | Artifact name (unique per run) |
| `job-summary` | no | `true` | Write result and table report to the job summary |
| `fail-on-policy-deny` | no | `true` | Fail on policy DENY (exit code 42) |
| `fail-on-policy-audit` | no | `false` | Fail on policy AUDIT (exit code 43) |
| `extra-args` | no | | Extra QScanner command options |

## Outputs

`exit-code`, `policy-result` (`ALLOW` / `DENY` / `AUDIT`), `sarif-file`, `output-dir`, `qscanner-path`.

## Notes

- Linux and macOS runners (amd64 / arm64 where QScanner publishes a binary). Windows is not supported.
- Credentials are passed to QScanner through environment variables, never as command-line flags.
- The QScanner binary is cached in the runner tool cache per version (useful on self-hosted runners).
- SARIF and artifacts are always uploaded before the step fails on a policy DENY or scan error.
- `inventory-only` and `scan-only` don't fetch a report, so no SARIF is uploaded in those modes.

## Repository layout

```
action.yml                  composite action definition
scripts/install.sh          downloads + caches the QScanner binary
scripts/scan.sh             validates inputs, runs QScanner, sets outputs/summary
examples/qscanner.yml       consumer workflow examples
.github/workflows/test.yml  manual (workflow_dispatch) test of this action
FEEDBACK.md                 suggestions / open questions
```
