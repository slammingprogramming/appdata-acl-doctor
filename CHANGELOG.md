# Changelog

All notable changes are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.0] - 2026-12-31

### Added
- Initial release: read-only check for Chromium/Electron apps under `%LOCALAPPDATA%` and `%LOCALAPPDATA%\Programs` whose install folder has an AppContainer package-SID entry but no ALL APPLICATION PACKAGES entry.
- `-Fix` adds read-and-execute for ALL APPLICATION PACKAGES on affected app folders, with `-WhatIf` / `-Confirm` support, post-fix verification, and a change log containing undo commands.
- `-Path`, `-PassThru`, `-Quiet` and `-LogPath` options; exit codes 0 / 1 / 2.
- Pester tests, PSScriptAnalyzer settings and CI.

[Unreleased]: https://github.com/slammingprogramming/appdata-acl-doctor/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/slammingprogramming/appdata-acl-doctor/releases/tag/v0.1.0
