# How it works

## The failure

1. Some software adds an access entry for an **AppContainer package SID** (`S-1-15-2-<seven numbers>`) to a shared folder, for example `%USERPROFILE%\AppData`. The entry is inheritable, so every folder below it gets a copy, including per-user app folders such as `%LOCALAPPDATA%\Discord\app-1.0.x`.
2. Windows evaluates a folder whose permissions contain any AppContainer package SID as an AppContainer folder. For a process running with a restricted token, only `ALL APPLICATION PACKAGES` (`S-1-15-2-1`) or `ALL RESTRICTED APPLICATION PACKAGES` (`S-1-15-2-2`) can grant access.
3. Folders under `C:\Program Files` inherit `ALL APPLICATION PACKAGES`, which is why the same apps work there. Per-user installs inherit only what the parent folders carry.
4. Electron (since its fix in [PR #54382](https://github.com/electron/electron/pull/54382)) checks at startup that the sandbox's initial token can read `icudtl.dat`. If not, it stops with a `FATAL` message naming the folder and the `icacls` command. The message is written to the log and crash dump, not shown in a window, so the app just appears to crash.

## What the tool checks

For each candidate app folder it reads the permissions of `icudtl.dat` and classifies them:

| File has a package-SID entry | File has ALL (RESTRICTED) APPLICATION PACKAGES read | Result |
|---|---|---|
| no | any | ok |
| yes | yes | ok |
| yes | no | **affected** |

"Read" means an *allow* entry whose rights include `ReadData`. Deny entries for the package SID count as "has an entry" but never as a grant.

To explain where an entry comes from, it walks up the folder tree to the first folder where a package-SID entry is explicit (not inherited), and reports whether a group named `CodexSandbox*` is on that folder.

## What `-Fix` does

```
icacls "<app folder>" /grant *S-1-15-2-1:(OI)(CI)(RX)
```

After the call it re-reads `icudtl.dat` and only reports **fixed** if the file is no longer affected. The change is appended to `%USERPROFILE%\.appdata-acl-doctor\changes.log` with its undo command.

## Doing it by hand

```powershell
# See the permissions
icacls "$env:LOCALAPPDATA\Discord"

# Repair one app
icacls "$env:LOCALAPPDATA\Discord" /grant "*S-1-15-2-1:(OI)(CI)(RX)"

# Undo
icacls "$env:LOCALAPPDATA\Discord" /remove:g "*S-1-15-2-1"
```

## Why not just fix AppData?

Granting ALL APPLICATION PACKAGES on the whole of `AppData` would fix every app at once, but it would also expose data folders (browser profiles, chat logs) to every packaged app's sandbox. Scoping the grant to each app's install folder gives the apps what they need and nothing more. The real fix belongs upstream, in the software that adds the entry.

## Known unknowns

- The tool cannot prove who added an entry; the `CodexSandbox*` hint only reports what is on the folder.
- Some Chromium apps (not Electron) can fail for the same underlying reason but without the friendly message. The tool treats any app folder with `icudtl.dat` the same way.
