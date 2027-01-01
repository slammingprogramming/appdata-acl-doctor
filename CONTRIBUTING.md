# Contributing

Thanks for helping. This is a small project, so the process is light. By taking part you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Reporting a problem

- Search [existing issues](../../issues) first and add to one if it matches.
- Use the bug report template. The most useful information is the output of the read-only check (`.\AppDataAclDoctor.ps1`), your Windows and PowerShell versions, and the app that fails.
- Remove personal details (user names, machine names, full SIDs) before pasting.
- Security-sensitive reports (for example, a way the tool could grant more access than intended) go through [SECURITY.md](SECURITY.md), not a public issue.

## Proposing a change

1. Open an issue first for anything beyond a small fix, so we can agree on the direction.
2. Fork, then create a branch.
3. Make your change. Keep the tool a **single, dependency-free script** that is read-only by default and only ever adds one standard permission entry. Changes that broaden what it modifies need a strong justification in the issue.
4. Add or update tests in `tests/`.
5. Run the checks below.
6. Open a pull request using the template.

### Checks

```powershell
# Tests (Pester 3.4+ or 5). They use a temp folder and a made-up package SID.
Invoke-Pester -Path .\tests

# Lint
Invoke-ScriptAnalyzer -Path . -Recurse -Settings .\PSScriptAnalyzerSettings.psd1
```

### Style

- Works on Windows PowerShell 5.1 and PowerShell 7.
- ASCII only in the script (no smart quotes or special dashes), so it behaves the same with or without a BOM.
- Approved verbs, `Set-StrictMode`-clean, and state-changing actions go through `ShouldProcess`.
- No network access and no telemetry.
- Update `CHANGELOG.md` under "Unreleased".

## Using AI tools

AI assistance is fine. You are responsible for what you submit: read it, understand it, test it, and be ready to explain it. Please disclose meaningful AI help in the pull request description, and add a commit trailer such as `Assisted-By: <model>, <tool>` or `Co-Authored-By:`. Unreviewed AI-generated changes will be declined.

## Releases

Maintainers tag releases as `vMAJOR.MINOR.PATCH` (Semantic Versioning) and update `CHANGELOG.md` and the version in the script header.
