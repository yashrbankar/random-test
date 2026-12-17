# Security Policy

This action is published to the GitHub Marketplace and runs in consumers' CI
pipelines, often with credentials to the Qualys platform and private
registries. Security is therefore treated as a first-class property of the
codebase. This policy describes which versions are supported, how to report a
vulnerability, and the hardening guarantees the action provides.

## Supported versions

The action is distributed as a single, rolling `v1.x` release line. Consumers
reference the `v1` major tag (`uses: Qualys/qscanner-action@v1`) or pin a full
commit SHA of a release.

| Version | Supported |
| --- | --- |
| Latest `v1.x` release | Security updates |
| Older `v1.x` releases | No — upgrade to the latest release |

Security fixes are shipped in the next `v1.x` patch release, and the `v1`
major tag is moved to it. We do not maintain separate security branches; if a
fix cannot land on the current line, the affected version is marked
unsupported and consumers are advised to upgrade.

## Reporting a vulnerability

Please report security issues **privately**:

1. **Recommended:** use GitHub's private vulnerability reporting for this
   repository (**Security → Report a vulnerability**). Reports are encrypted
   and only visible to the maintainers.
2. If private vulnerability reporting is not available for your account, open
   a GitHub issue with **no details** in the title or body and ask for a
   private channel; we will contact you.

Please do **not** open public issues or pull requests for security
vulnerabilities.

Include as much of the following as possible:

- the affected component — `action.yml`, `scripts/install.sh`,
  `scripts/scan.sh`, `.github/workflows/`, `examples/` — and the version /
  tag / commit SHA you tested;
- a description of the vulnerability and the security impact;
- reproduction steps or a minimal example (including the workflow that
  triggers it);
- a suggested fix, if you have one.

## Response and disclosure

- We aim to acknowledge reports within **5 business days** and to provide a
  fix or mitigation within **90 days** of confirmation.
- We will keep you informed of progress and coordinate the public disclosure
  with you before a fix is published.
- You will be credited in the release notes unless you prefer not to be
  named.
- There is currently no bug bounty program; reports are handled on a
  best-effort basis.

We ask researchers to allow **90 days** after confirmation before public
disclosure, so that a fix can be released and consumers can upgrade.

## Scope

**In scope:** the action itself — `action.yml`, `scripts/`, `.github/workflows/`
and `examples/` in this repository — including how it handles inputs,
credentials, downloads, caches and job artifacts.

**Out of scope** (report to the respective owners):

- The QScanner binary and the Qualys platform, including Qualys'
  `download_qscanner.sh` installer (see also
  [Downloads](#downloads)).
- The GitHub Actions platform.
- Vulnerabilities in the repositories that merely *use* this action (the
  action runs the scanner, it does not fix what the scanner finds).

## Security posture

The guarantees below are enforced by the code and covered by CI. Consumers
can rely on them when granting the action permissions.

**Least privilege.** The action's own workflows start from
`permissions: {}` and grant only what a job needs (`contents: read`,
`security-events: write`). The action never requests repository secrets other
than the credentials its consumer explicitly passes.

**Pinned dependencies.** Every third-party action used by the action
(`actions/cache`, `actions/upload-artifact`, `github/codeql-action`) is
pinned to a full commit SHA with a `# vX.Y.Z` comment so a tag cannot be
moved under consumers. Dependabot keeps the pins current.

**Secrets.** Credentials reach QScanner only through environment variables —
never as command-line flags and never through `${{ }}` interpolation into
shell code. Every line of each secret value is masked in the logs (including
values that do not come from `secrets.*`), and credential flags passed in
`extra-args` are rejected outright.

**Downloads.** The installer script is fetched from Qualys over TLSv1.2+.
Installation then runs Qualys' official `download_qscanner.sh`, which validates
the binary's SHA256 checksum before use. Note that Qualys' script downloads the
binary with TLS certificate verification disabled (`curl -k`); the binary's
authenticity therefore rests on Qualys' SHA256 check and the Qualys URLs.

**Caching.** QScanner's secret-detection configuration is excluded from the
cache because `actions/cache` caches are readable by every workflow of the
consuming repository. Consumers can disable caching entirely with
`cache: 'false'`.

**CI.** Every push and pull request runs ShellCheck, actionlint, unit tests
(without network access) and smoke tests on Linux (x64, arm64) and macOS.

## Supply-chain recommendations for consumers

- Reference the `@v1` major tag, or pin a full commit SHA of a release for
  maximum supply-chain safety and let Dependabot update it.
- Grant the action only the permissions it needs: `contents: read` and
  `security-events: write` (the latter only when `upload-sarif` is used).
- Store Qualys and registry credentials as GitHub secrets — never in workflow
  files, variables, or the action's `with:` block in a public repository.