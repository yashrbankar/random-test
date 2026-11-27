# Feedback / Inputs

Use this file to collect suggestions, requested inputs and open questions for the QScanner GitHub Action.
Add new items at the top of the relevant section. Suggested format:

```
- [ ] <short title> — <details / why> (owner, date)
```

## My suggestions

<!-- Add your suggestions here -->
- [ ] 

## Requested new inputs / outputs

<!-- e.g. "severity threshold to fail the build", "SBOM output" -->
- [ ] 

## Bugs / issues seen in test runs

<!-- Link to the workflow run and paste the relevant log lines -->
- [ ] 

## Findings from initial setup (review and keep / drop)

These came up while building the action from `random-test` and the QScanner docs:

- [ ] `stock-agent/.github/workflows/qscanner.yml` used `qscanner-version: v4.6.0` with `scan-command: code`, which fails. It now defaults to `v5.2.0` and adds an image scan of the stock-agent Dockerfile.
- [ ] A local `code` scan needs a git checkout with at least one commit. Otherwise QScanner exits with code 10 (`failed to get repo head: reference not found`). `actions/checkout` is fine; should the action detect this earlier and give a clearer error?
- [ ] QScanner v5.2.0 logs `Access token will be deprecated. Use --client-id and --client-secret instead`. Should the docs and examples default to OAuth (`client-id` / `client-secret`, already supported)?
- [ ] QScanner checks for a new version on every run (`Checking for new qscanner version`). Should CI runs turn this off, if a flag exists?
- [ ] An `inventory-only` code scan of stock-agent (v5.2.0, run locally) wrote only `<sha>-ScanResult.json` and `<sha>-ChangeList.db.xz`, and no table report, so the job summary shows just the result row.

- [ ] `random-test` stores its workflow in `.github/workflow/` (singular). GitHub only runs workflows from `.github/workflows/`, so it never triggers. Fixed here.
- [ ] The original `test.yml` runs `scan-command: code` with `qscanner-version: v4.6.0`. The `code` command was added in QScanner **v5.1.0**, so that run fails. The test now defaults to `v5.2.0`, and the action rejects `code` on older versions.
- [ ] `image-archive` was listed as a command, but QScanner's command for image archives is `tar`. The action now gives a clear error if you pass `image-archive`.
- [ ] The README example `scan-types: os,sca,secret` doesn't match the docs, which list `pkg,secret,compliance` for images and `sca` for code. Which values should we document?
- [ ] The 5.1.0 release notes say code scans don't support policy evaluation, SBOM or secret detection. Is `evaluate-policy` + `code` supported in v5.2.0+? If it isn't, the action should reject that combination instead of letting it through.
- [ ] The token was passed as `--access-token` on the command line. The QScanner docs recommend the `QUALYS_ACCESS_TOKEN` env var, so the action now uses only env vars and masks the values.
- [ ] Exit code 43 (AUDIT: no policy matched the tags) wasn't handled and failed the build. It's now a warning by default, with an opt-in `fail-on-policy-audit`.
- [ ] Report file names: the live v5.2.0 run wrote `<sha>-Report.sarif.json` and `<sha>-Report.json`, so the `*.sarif*` match works. The `table` format is only printed to the console, not written to a file, so the job summary has no table. Should we build the summary from `Report.json` instead?
- [ ] First live run (stock-agent, `get-report`, run 45970686746): the code scan found 28 vulnerabilities, and both the code and image SARIF uploads succeeded.
- [ ] GitHub warns that `actions/checkout@v4` and `actions/upload-artifact@v4` run on deprecated Node 20. We should move to the newer major versions.
- [ ] `QUALYS_POD` was stored as a secret, not a variable. The workflows now accept either (`vars.QUALYS_POD || secrets.QUALYS_POD`).
- [ ] `download_qscanner.sh` (from qualys.com) uses `curl -k` (no TLS verification) and a fixed `/tmp/qscanner_extracted` path, which can collide when jobs run in parallel on self-hosted runners. Worth raising with the QScanner team.
- [ ] `download_qscanner.sh` has no `darwin-arm64` / Windows binaries in v4.6.0, so macOS arm64 runners (`macos-latest`) fail. Check newer versions.
- [ ] Possible next features: severity / QDS threshold gate (`--qds-threshold`), `--qualys-tags`, cache (`--cache local`) with `actions/cache`, PR comment with a summary, and SBOM output.
- [ ] Publishing: move the action to `Qualys/qscanner-action`, tag `v1`, and pin the third-party actions (`codeql-action`, `upload-artifact`) to SHAs.
