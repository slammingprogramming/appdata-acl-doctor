# AppData ACL Doctor

[![CI](https://github.com/slammingprogramming/appdata-acl-doctor/actions/workflows/ci.yml/badge.svg)](https://github.com/slammingprogramming/appdata-acl-doctor/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Contributor Covenant](https://img.shields.io/badge/Contributor%20Covenant-2.1-4baaaa.svg)](CODE_OF_CONDUCT.md)

A small PowerShell tool that finds and fixes **Electron and Chromium apps that silently refuse to start on Windows** because a stray AppContainer permission entry sits on their install folder.

It is read-only by default, needs no administrator rights for your own folders, makes no network requests, and only ever *adds* one standard permission entry.

## Do I have this problem?

You probably do if **all** of these are true:

- An app installed for your user (Discord, Element, Slack, Postman, and similar Electron apps; sometimes Chromium browsers) stopped opening. There is no window and no error message, or the launcher keeps restarting it.
- You recently installed software that uses an AppContainer sandbox. One documented case is the Codex Windows sandbox; see [issues](#related-upstream-issues).
- A crash dump (`%APPDATA%\<app>\Crashpad\reports\*.dmp`) contains text like:

  > Sandboxed processes cannot read C:\Users\...\AppData\Local\...\app-x.y.z: its ACL has an entry for an AppContainer package SID but none for ALL APPLICATION PACKAGES

If you are not sure, run the check below. It changes nothing.

## Quick start

1. Download `AppDataAclDoctor.ps1` from the [latest release](https://github.com/slammingprogramming/appdata-acl-doctor/releases), or clone this repository.
2. Read the script. It is one short file and does what this README says.
3. Open PowerShell (a normal window, not "as administrator") in the folder that contains it.

```powershell
# 1. Look only. Nothing is changed.
powershell -NoProfile -ExecutionPolicy Bypass -File .\AppDataAclDoctor.ps1

# 2. Preview the repair.
powershell -NoProfile -ExecutionPolicy Bypass -File .\AppDataAclDoctor.ps1 -Fix -WhatIf

# 3. Repair.
powershell -NoProfile -ExecutionPolicy Bypass -File .\AppDataAclDoctor.ps1 -Fix
```

Then restart the app. To repair a single app only:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\AppDataAclDoctor.ps1 -Path "$env:LOCALAPPDATA\Discord" -Fix
```

If Windows blocks the downloaded file, run `Unblock-File .\AppDataAclDoctor.ps1` first.

### Example output

```
AppData ACL Doctor 0.1.0 - check mode (read-only). Use -Fix to repair.
  [ ok ] C:\Users\you\AppData\Local\element-desktop
  [AFFECTED] C:\Users\you\AppData\Local\Discord
      app folder checked : C:\Users\you\AppData\Local\Discord\app-1.0.9271
      stray package entry: S-1-15-2-1111111111-...
      entry is set on    : C:\Users\you\AppData
      hint               : a CodexSandbox* group is on that folder (likely the Codex Windows sandbox)

Summary: 1 ok, 1 affected, 0 fixed, 0 failed.
To repair: re-run with -Fix (add -WhatIf first to preview).
```

Exit codes: `0` nothing to do (or everything fixed), `1` problems found (or would be fixed with `-WhatIf`), `2` a fix failed or bad input. `-PassThru` returns result objects for scripting.

## What it changes

For each affected app folder only, it runs the equivalent of:

```powershell
icacls "<app folder>" /grant *S-1-15-2-1:(OI)(CI)(RX)
```

That adds **read and execute** for **ALL APPLICATION PACKAGES** (`S-1-15-2-1`) to the app's install folder. This is the entry that folders under `C:\Program Files` carry by default.

It does **not**:

- remove, replace or reorder any existing permission entry (including the stray one),
- touch your profile root, `AppData`, `AppData\Roaming`, or any app's *data* folder (such as `%APPDATA%\discord`),
- change ownership, disable inheritance, or need administrator rights,
- send anything over the network.

Every change is recorded in `%USERPROFILE%\.appdata-acl-doctor\changes.log` together with the command that undoes it:

```powershell
icacls "<app folder>" /remove:g *S-1-15-2-1
```

### Is it safe to give ALL APPLICATION PACKAGES read access?

It lets sandboxed (AppContainer) processes read files in *that app's install folder*: program files, not your documents or profile data. That is the same access every app in `Program Files` already has, and it is the access the Electron runtime itself asks for in its error message. The tool deliberately avoids applying it to `AppData` as a whole, because that folder also contains your data.

## How it finds apps

It scans the folders directly under `%LOCALAPPDATA%` and `%LOCALAPPDATA%\Programs` for Chromium-based apps (a folder containing `icudtl.dat` within two levels). For each, it reads the permissions on `icudtl.dat` (the file Electron checks) and reports the app as affected only if:

1. the file has an entry for an AppContainer package SID (`S-1-15-2-...`), **and**
2. it has no readable entry for `S-1-15-2-1` (ALL APPLICATION PACKAGES) or `S-1-15-2-2` (ALL RESTRICTED APPLICATION PACKAGES).

It also walks up the folder tree to show where the stray entry was set explicitly, and notes when a `CodexSandbox*` group is on that folder. That is a hint, not proof, of who added it. See [docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md).

## Limitations

- It fixes the *symptom* on apps you point it at. The cause is software that puts an AppContainer entry on a shared folder without a matching ALL APPLICATION PACKAGES entry. Until that is fixed upstream, the problem can return; run the tool again.
- It only looks at per-user installs (`%LOCALAPPDATA%`). Apps in `Program Files` normally inherit the right entry.
- It targets the Electron startup check. Other programs can fail for other reasons.
- Tested on Windows 10 22H2 with Windows PowerShell 5.1. CI runs the tests on Windows with both Windows PowerShell and PowerShell 7. Reports from Windows 11 are welcome.

## Related upstream issues

- [openai/codex#53272](https://github.com/openai/codex/issues/53272): sandbox setup adds an AppContainer entry without ALL APPLICATION PACKAGES, crashing other Electron apps
- [openai/codex#15777](https://github.com/openai/codex/issues/15777): original report (Opera, Chrome Canary)
- [electron/electron#51761](https://github.com/electron/electron/issues/51761) and [PR #54382](https://github.com/electron/electron/pull/54382): why Electron now checks this at startup

## Development

```powershell
# Tests (Pester 3.4+ or 5)
Invoke-Pester -Path .\tests

# Lint
Invoke-ScriptAnalyzer -Path . -Recurse -Settings .\PSScriptAnalyzerSettings.psd1
```

The tests use a temporary folder and a made-up package SID. They never touch your real profile. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Transparency

This project was drafted with AI assistance (Claude Sonnet 5.5, in Claude Code) and reviewed by the maintainer.

## License

[MIT](LICENSE). Community standards: [Code of Conduct](CODE_OF_CONDUCT.md) (Contributor Covenant 2.1), [Contributing](CONTRIBUTING.md), [Security policy](SECURITY.md).

## Disclaimer

This tool edits file permissions. It is provided as is, with no warranty (see the license). Run the read-only check first, review what it reports, and use `-WhatIf` before `-Fix`.
