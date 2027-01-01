# Security Policy

## Supported versions

Only the latest release receives fixes.

## What is in scope

This tool edits file permissions, so the most important classes of bug are:

- granting access to a broader set of folders or principals than documented (it should only ever add read-and-execute for ALL APPLICATION PACKAGES on a chosen app's install folder),
- acting on the wrong folder (for example through symbolic links or junctions),
- removing or weakening existing permissions,
- writing outside the documented change log location,
- any network access or data collection (there should be none).

## Reporting a vulnerability

Please **do not open a public issue**. Use GitHub's private reporting instead:

1. Go to this repository's **Security** tab.
2. Choose **Report a vulnerability**.

Include what you did, what you expected, what happened, and the output of `.\AppDataAclDoctor.ps1` with personal details removed.

You can expect an acknowledgement within 7 days. This is a volunteer project, so there is no fixed fix timeline, but security reports are handled first.
