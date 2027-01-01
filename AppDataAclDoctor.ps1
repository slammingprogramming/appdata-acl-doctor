#Requires -Version 5.1
<#
.SYNOPSIS
    Finds and repairs Electron/Chromium apps that cannot start because a stray
    AppContainer permission entry sits on their install folder.

.DESCRIPTION
    Some software (for example a Windows sandbox) adds an access entry for an
    AppContainer package SID (S-1-15-2-...) to a shared folder such as
    %USERPROFILE%\AppData. Every folder below it inherits that entry. Electron
    checks at startup whether its sandboxed child processes can read the app's
    install folder. Windows treats a folder whose permissions contain an
    AppContainer package SID as an AppContainer folder: only the well-known
    "ALL APPLICATION PACKAGES" (S-1-15-2-1) or "ALL RESTRICTED APPLICATION
    PACKAGES" (S-1-15-2-2) entries can grant access. If neither is present the
    app stops with a fatal error and no visible message.

    This script:
      1. Scans per-user app folders (default: %LOCALAPPDATA% and
         %LOCALAPPDATA%\Programs) for Chromium/Electron apps (folders that
         contain icudtl.dat).
      2. Reports which ones have a package-SID entry but no
         ALL APPLICATION PACKAGES entry, and where that entry comes from.
      3. With -Fix, adds a read-and-execute entry for ALL APPLICATION PACKAGES
         on each affected app folder. Nothing else is changed. It does not
         remove any existing entry, and it never touches your profile root,
         AppData or other shared folders.

    By default the script only reports (read-only). It makes no network
    requests and needs no administrator rights for folders you own.

.PARAMETER Path
    One or more app folders to check (for example
    "$env:LOCALAPPDATA\Discord"). If omitted, the per-user app folders under
    %LOCALAPPDATA% and %LOCALAPPDATA%\Programs are scanned.

.PARAMETER Fix
    Apply the repair. Without this switch the script is read-only.
    Supports -WhatIf and -Confirm.

.PARAMETER Quiet
    Suppress the human-readable report. Use with -PassThru.

.PARAMETER PassThru
    Return result objects (Path, AssetDir, Status, Detail, ...) on the pipeline.

.PARAMETER LogPath
    Where to append a record of changes made with -Fix, including the command
    that undoes each change.
    Default: %USERPROFILE%\.appdata-acl-doctor\changes.log

.EXAMPLE
    .\AppDataAclDoctor.ps1
    Read-only check of all per-user apps.

.EXAMPLE
    .\AppDataAclDoctor.ps1 -Fix -WhatIf
    Show what -Fix would change, without changing anything.

.EXAMPLE
    .\AppDataAclDoctor.ps1 -Fix
    Repair every affected app.

.EXAMPLE
    .\AppDataAclDoctor.ps1 -Path "$env:LOCALAPPDATA\Discord" -Fix
    Repair one app.

.NOTES
    Exit codes: 0 = nothing to do or everything fixed, 1 = problems found
    (check mode) or would be fixed (-WhatIf), 2 = a fix failed or bad input.
    License: MIT. Project: see README.md.
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    [Parameter(Position = 0)]
    [string[]] $Path,

    [switch] $Fix,

    [switch] $Quiet,

    [switch] $PassThru,

    [string] $LogPath = (Join-Path $env:USERPROFILE '.appdata-acl-doctor\changes.log')
)

$script:ToolVersion = '0.1.0'
$script:AllApplicationPackagesSid = 'S-1-15-2-1'
$script:AllRestrictedPackagesSid = 'S-1-15-2-2'

function Test-PackageSid {
    <# True for an AppContainer package SID other than the two well-known package groups. #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][string] $SidValue)

    return ($SidValue -like 'S-1-15-2-*') -and
           ($SidValue -ne $script:AllApplicationPackagesSid) -and
           ($SidValue -ne $script:AllRestrictedPackagesSid)
}

function Get-AclReport {
    <# Summarises the permissions on one file or folder. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string] $LiteralPath)

    $acl = Get-Acl -LiteralPath $LiteralPath
    $rules = $acl.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier])
    $readData = [int][System.Security.AccessControl.FileSystemRights]::ReadData

    $packageSids = New-Object System.Collections.Generic.List[string]
    $hasAllPackages = $false

    foreach ($rule in $rules) {
        $sid = $rule.IdentityReference.Value
        if (Test-PackageSid -SidValue $sid) {
            if (-not $packageSids.Contains($sid)) { $packageSids.Add($sid) }
        }
        elseif ($sid -eq $script:AllApplicationPackagesSid -or $sid -eq $script:AllRestrictedPackagesSid) {
            $isAllow = $rule.AccessControlType -eq [System.Security.AccessControl.AccessControlType]::Allow
            $canRead = (([int]$rule.FileSystemRights) -band $readData) -ne 0
            if ($isAllow -and $canRead) { $hasAllPackages = $true }
        }
    }

    [pscustomobject]@{
        Path                      = $LiteralPath
        PackageSids               = $packageSids.ToArray()
        HasAllApplicationPackages = $hasAllPackages
        Affected                  = ($packageSids.Count -gt 0) -and (-not $hasAllPackages)
    }
}

function Get-StrayEntrySource {
    <#
      Walks up from a path to the first folder where a package-SID entry is set
      explicitly (not inherited). Returns that folder and a hint if a Codex
      sandbox group is present on it. Best effort: returns $null on failure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string] $LiteralPath)

    $current = $LiteralPath
    while ($current) {
        try { $acl = Get-Acl -LiteralPath $current } catch { return $null }

        $explicit = @($acl.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier]) |
            Where-Object { (-not $_.IsInherited) -and (Test-PackageSid -SidValue $_.IdentityReference.Value) })

        if ($explicit.Count -gt 0) {
            $names = @($acl.Access | ForEach-Object { $_.IdentityReference.Value })
            $codexGroup = @($names | Where-Object { $_ -match 'CodexSandbox' }).Count -gt 0
            return [pscustomobject]@{
                Folder           = $current
                CodexSandboxHint = $codexGroup
            }
        }

        $parent = Split-Path -Parent $current
        if ([string]::IsNullOrEmpty($parent) -or $parent -eq $current) { break }
        $current = $parent
    }
    return $null
}

function Find-ChromiumAssetDir {
    <# Finds folders containing icudtl.dat up to two levels below (and including) AppRoot. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string] $AppRoot)

    $found = New-Object System.Collections.Generic.List[string]
    $level0 = @($AppRoot)
    $level1 = @(Get-ChildItem -LiteralPath $AppRoot -Directory -ErrorAction SilentlyContinue |
        Where-Object { -not ($_.Attributes -band [System.IO.FileAttributes]::ReparsePoint) } |
        ForEach-Object { $_.FullName })
    $level2 = @()
    foreach ($dir in $level1) {
        $level2 += @(Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue |
            Where-Object { -not ($_.Attributes -band [System.IO.FileAttributes]::ReparsePoint) } |
            ForEach-Object { $_.FullName })
    }

    foreach ($dir in ($level0 + $level1 + $level2)) {
        if (Test-Path -LiteralPath (Join-Path $dir 'icudtl.dat') -PathType Leaf) { $found.Add($dir) }
    }
    return $found.ToArray()
}

function Get-DefaultAppRoot {
    <# Per-user app folders: children of %LOCALAPPDATA% and %LOCALAPPDATA%\Programs. #>
    [CmdletBinding()]
    param()

    $skip = @('Temp', 'Packages', 'Programs')
    $bases = @($env:LOCALAPPDATA, (Join-Path $env:LOCALAPPDATA 'Programs'))
    foreach ($base in $bases) {
        if (-not (Test-Path -LiteralPath $base -PathType Container)) { continue }
        Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue |
            Where-Object { ($skip -notcontains $_.Name) -and (-not ($_.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) } |
            ForEach-Object { $_.FullName }
    }
}

function Grant-AppPackageReadAccess {
    <# Adds ALL APPLICATION PACKAGES read+execute (inheritable) to a folder via icacls. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string] $LiteralPath)

    $target = $LiteralPath.TrimEnd('\')
    $output = & icacls.exe $target /grant ('*{0}:(OI)(CI)(RX)' -f $script:AllApplicationPackagesSid) 2>&1
    [pscustomobject]@{
        ExitCode = $LASTEXITCODE
        Output   = ($output | Out-String).Trim()
    }
}

function Write-ChangeLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $LogFile,
        [Parameter(Mandatory)][string] $Target
    )

    try {
        $dir = Split-Path -Parent $LogFile
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $undo = 'icacls "{0}" /remove:g *{1}' -f $Target.TrimEnd('\'), $script:AllApplicationPackagesSid
        $line = '{0:yyyy-MM-ddTHH:mm:ssK} granted ALL APPLICATION PACKAGES (RX) on "{1}" | undo: {2}' -f (Get-Date), $Target, $undo
        Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8
        return $true
    }
    catch {
        Write-Warning ('Could not write the change log at {0}: {1}' -f $LogFile, $_.Exception.Message)
        return $false
    }
}

function Write-Report {
    <# Human-readable output for one result. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] $Result)

    $tag = switch ($Result.Status) {
        'Ok'       { '[ ok ]' }
        'Affected' { '[AFFECTED]' }
        'WouldFix' { '[WOULD FIX]' }
        'Fixed'    { '[FIXED]' }
        'Failed'   { '[FAILED]' }
        default    { '[ ?? ]' }
    }
    $color = switch ($Result.Status) {
        'Ok'    { 'Green' }
        'Fixed' { 'Green' }
        'Failed' { 'Red' }
        default { 'Yellow' }
    }
    Write-Host ('  {0} {1}' -f $tag, $Result.Path) -ForegroundColor $color
    if ($Result.Status -ne 'Ok') {
        Write-Host ('      app folder checked : {0}' -f $Result.AssetDir)
        if ($Result.PackageSids.Count -gt 0) {
            Write-Host ('      stray package entry: {0}' -f ($Result.PackageSids -join ', '))
        }
        if ($Result.Source) {
            Write-Host ('      entry is set on    : {0}' -f $Result.Source)
        }
        if ($Result.CodexSandboxHint) {
            Write-Host '      hint               : a CodexSandbox* group is on that folder (likely the Codex Windows sandbox)'
        }
        if ($Result.Detail) {
            Write-Host ('      {0}' -f $Result.Detail)
        }
    }
}

function Invoke-AppDataAclDoctor {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    param(
        [string[]] $Path,
        [switch] $Fix,
        [switch] $Quiet,
        [string] $LogPath
    )

    $roots = @()
    if ($Path -and $Path.Count -gt 0) {
        foreach ($p in $Path) {
            $full = $null
            $resolved = Resolve-Path -LiteralPath $p -ErrorAction SilentlyContinue
            if ($resolved) { $full = $resolved.ProviderPath }
            if (-not $full -or -not (Test-Path -LiteralPath $full -PathType Container)) {
                $missing = [pscustomobject]@{
                    Path = $p; AssetDir = $null; Status = 'Failed'; PackageSids = @(); Source = $null
                    CodexSandboxHint = $false; Detail = 'Folder not found.'
                }
                if (-not $Quiet) { Write-Report -Result $missing }
                $missing
                continue
            }
            $roots += $full
        }
    }
    else {
        $roots = @(Get-DefaultAppRoot)
    }

    $mode = if ($Fix) { if ($WhatIfPreference) { 'dry run (-Fix -WhatIf): nothing will be changed' } else { 'fix mode' } } else { 'check mode (read-only). Use -Fix to repair.' }
    if (-not $Quiet) {
        Write-Host ('AppData ACL Doctor {0} - {1}' -f $script:ToolVersion, $mode)
    }

    foreach ($root in $roots) {
        $assetDirs = @(Find-ChromiumAssetDir -AppRoot $root)
        if ($assetDirs.Count -eq 0) {
            if ($Path) {
                # An explicit path that has no Chromium assets is reported, not silently skipped.
                $r = [pscustomobject]@{
                    Path = $root; AssetDir = $null; Status = 'Ok'; PackageSids = @(); Source = $null
                    CodexSandboxHint = $false; Detail = 'No Chromium/Electron app found here (no icudtl.dat); nothing to check.'
                }
                if (-not $Quiet) { Write-Report -Result $r; Write-Host ('      {0}' -f $r.Detail) }
                $r
            }
            continue
        }

        # Pick the asset folder with the newest write time as the one the app will use.
        $assetDir = $assetDirs | Sort-Object { (Get-Item -LiteralPath $_).LastWriteTime } -Descending | Select-Object -First 1

        $report = $null
        try { $report = Get-AclReport -LiteralPath (Join-Path $assetDir 'icudtl.dat') }
        catch {
            $r = [pscustomobject]@{
                Path = $root; AssetDir = $assetDir; Status = 'Failed'; PackageSids = @(); Source = $null
                CodexSandboxHint = $false; Detail = ('Could not read permissions: {0}' -f $_.Exception.Message)
            }
            if (-not $Quiet) { Write-Report -Result $r }
            $r
            continue
        }

        if (-not $report.Affected) {
            $r = [pscustomobject]@{
                Path = $root; AssetDir = $assetDir; Status = 'Ok'; PackageSids = $report.PackageSids
                Source = $null; CodexSandboxHint = $false; Detail = $null
            }
            if (-not $Quiet) { Write-Report -Result $r }
            $r
            continue
        }

        $src = Get-StrayEntrySource -LiteralPath $assetDir
        $result = [pscustomobject]@{
            Path             = $root
            AssetDir         = $assetDir
            Status           = 'Affected'
            PackageSids      = $report.PackageSids
            Source           = if ($src) { $src.Folder } else { $null }
            CodexSandboxHint = if ($src) { $src.CodexSandboxHint } else { $false }
            Detail           = $null
        }

        if ($Fix) {
            if ($PSCmdlet.ShouldProcess($root, 'Grant ALL APPLICATION PACKAGES read and execute')) {
                $grant = Grant-AppPackageReadAccess -LiteralPath $root
                if ($grant.ExitCode -ne 0) {
                    $result.Status = 'Failed'
                    $result.Detail = ('icacls failed (exit {0}): {1}' -f $grant.ExitCode, $grant.Output)
                    $script:fixFailed = $true
                }
                else {
                    $after = $null
                    try { $after = Get-AclReport -LiteralPath (Join-Path $assetDir 'icudtl.dat') } catch { $after = $null }
                    if ($after -and -not $after.Affected) {
                        $result.Status = 'Fixed'
                        $logged = Write-ChangeLog -LogFile $LogPath -Target $root
                        $result.Detail = if ($logged) { ('Change recorded in {0}' -f $LogPath) } else { $null }
                    }
                    else {
                        $result.Status = 'Failed'
                        $result.Detail = 'icacls reported success but the entry is still not effective on icudtl.dat. Check whether inheritance is disabled on the app folder.'
                        $script:fixFailed = $true
                    }
                }
            }
            else {
                $result.Status = 'WouldFix'
            }
        }

        if (-not $Quiet) { Write-Report -Result $result }
        $result
    }
}

# Run only when executed, not when dot-sourced (the tests dot-source this file).
if ($MyInvocation.InvocationName -ne '.') {
    Set-StrictMode -Version 2.0
    $ErrorActionPreference = 'Stop'

    if ($env:OS -ne 'Windows_NT') {
        Write-Error 'AppDataAclDoctor only runs on Windows.'
        exit 2
    }

    $script:fixFailed = $false

    $bound = @{}
    foreach ($key in $PSBoundParameters.Keys) {
        if ($key -ne 'PassThru') { $bound[$key] = $PSBoundParameters[$key] }
    }
    if (-not $bound.ContainsKey('LogPath')) { $bound['LogPath'] = $LogPath }

    $results = @(Invoke-AppDataAclDoctor @bound)

    $affected = @($results | Where-Object { $_.Status -in @('Affected', 'WouldFix') }).Count
    $fixed = @($results | Where-Object { $_.Status -eq 'Fixed' }).Count
    $failed = @($results | Where-Object { $_.Status -eq 'Failed' }).Count
    $ok = @($results | Where-Object { $_.Status -eq 'Ok' }).Count

    if (-not $Quiet) {
        Write-Host ''
        Write-Host ('Summary: {0} ok, {1} affected, {2} fixed, {3} failed.' -f $ok, $affected, $fixed, $failed)
        if ($affected -gt 0 -and -not $Fix) {
            Write-Host 'To repair: re-run with -Fix (add -WhatIf first to preview).'
        }
        if ($fixed -gt 0) {
            Write-Host 'Restart the affected app(s). To undo a change, use the command recorded in the change log.'
        }
    }

    if ($PassThru) { $results }

    if ($failed -gt 0 -or $script:fixFailed) { exit 2 }
    if ($affected -gt 0) { exit 1 }
    exit 0
}
