# Tests for AppDataAclDoctor.ps1
# Works with Pester 3.4+ and Pester 5: assertions are plain `throw` helpers so no
# Should-syntax differences matter. Tests use a throwaway folder in %TEMP% and a
# made-up AppContainer package SID; they never touch your real profile.

Describe 'AppDataAclDoctor' {

    BeforeAll {
        $script:ToolPath = Join-Path $PSScriptRoot '..\AppDataAclDoctor.ps1'
        . $script:ToolPath

        # 7 sub-authorities, each below 2^32, so Windows keeps the value as written.
        $script:FakePackageSid = 'S-1-15-2-1111111111-2222222222-3333333333-1111111111-2222222222-3333333333-1111111111'

        $script:Root = Join-Path ([System.IO.Path]::GetTempPath()) ('aad-tests-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:Root -Force | Out-Null

        function Assert-True {
            param($Condition, [string] $Message)
            if (-not $Condition) { throw ('Assertion failed: ' + $Message) }
        }
        function Assert-Equal {
            param($Actual, $Expected, [string] $Message)
            if ($Actual -ne $Expected) { throw ("Assertion failed: {0} (expected '{1}', got '{2}')" -f $Message, $Expected, $Actual) }
        }
        function Build-FakeApp {
            # Creates <Root>\<Name>\app-1.0.0\icudtl.dat and returns the app root.
            param([string] $Name, [switch] $WithStrayEntry)
            $appRoot = Join-Path $script:Root $Name
            $assets = Join-Path $appRoot 'app-1.0.0'
            New-Item -ItemType Directory -Path $assets -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $assets 'icudtl.dat') -Value 'x'
            if ($WithStrayEntry) {
                & icacls.exe $appRoot /grant ('*{0}:(OI)(CI)(F)' -f $script:FakePackageSid) | Out-Null
            }
            return $appRoot
        }
        function Invoke-Tool {
            # Runs the script in a child Windows PowerShell and returns exit code + output.
            param([string[]] $ToolArgs)
            $output = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script:ToolPath @ToolArgs 2>&1
            [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = ($output | Out-String) }
        }
    }

    AfterAll {
        if ($script:Root -and (Test-Path -LiteralPath $script:Root)) {
            Remove-Item -LiteralPath $script:Root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Context 'Test-PackageSid' {
        It 'accepts an AppContainer package SID' {
            Assert-True (Test-PackageSid -SidValue $script:FakePackageSid) 'package SID should match'
        }
        It 'rejects ALL APPLICATION PACKAGES (S-1-15-2-1)' {
            Assert-True (-not (Test-PackageSid -SidValue 'S-1-15-2-1')) 'S-1-15-2-1 must not count as a stray entry'
        }
        It 'rejects ALL RESTRICTED APPLICATION PACKAGES (S-1-15-2-2)' {
            Assert-True (-not (Test-PackageSid -SidValue 'S-1-15-2-2')) 'S-1-15-2-2 must not count as a stray entry'
        }
        It 'does not confuse S-1-15-2-12... with S-1-15-2-1' {
            Assert-True (Test-PackageSid -SidValue 'S-1-15-2-12345') 'S-1-15-2-12345 is a package SID'
        }
        It 'rejects ordinary SIDs' {
            Assert-True (-not (Test-PackageSid -SidValue 'S-1-5-18')) 'SYSTEM is not a package SID'
            Assert-True (-not (Test-PackageSid -SidValue 'S-1-15-3-1024-1')) 'capability SIDs are out of scope'
        }
    }

    Context 'Get-AclReport' {
        It 'flags a folder with a package entry and no ALL APPLICATION PACKAGES' {
            $app = Build-FakeApp -Name 'report-affected' -WithStrayEntry
            $r = Get-AclReport -LiteralPath (Join-Path $app 'app-1.0.0\icudtl.dat')
            Assert-True $r.Affected 'should be affected'
            Assert-True ($r.PackageSids -contains $script:FakePackageSid) 'should list the fake SID'
            Assert-True (-not $r.HasAllApplicationPackages) 'should not have ALL APPLICATION PACKAGES'
        }
        It 'does not flag a folder without package entries' {
            $app = Build-FakeApp -Name 'report-clean'
            $r = Get-AclReport -LiteralPath (Join-Path $app 'app-1.0.0\icudtl.dat')
            Assert-True (-not $r.Affected) 'clean folder should not be affected'
        }
        It 'does not flag a folder that already has ALL APPLICATION PACKAGES' {
            $app = Build-FakeApp -Name 'report-granted' -WithStrayEntry
            & icacls.exe $app /grant '*S-1-15-2-1:(OI)(CI)(RX)' | Out-Null
            $r = Get-AclReport -LiteralPath (Join-Path $app 'app-1.0.0\icudtl.dat')
            Assert-True $r.HasAllApplicationPackages 'should see ALL APPLICATION PACKAGES'
            Assert-True (-not $r.Affected) 'should no longer be affected'
        }
    }

    Context 'Find-ChromiumAssetDir' {
        It 'finds icudtl.dat up to two levels below the app root' {
            $app = Join-Path $script:Root 'find-depth'
            New-Item -ItemType Directory -Path (Join-Path $app 'a\b') -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $app 'icudtl.dat') -Value 'x'
            Set-Content -LiteralPath (Join-Path $app 'a\icudtl.dat') -Value 'x'
            Set-Content -LiteralPath (Join-Path $app 'a\b\icudtl.dat') -Value 'x'
            $found = @(Find-ChromiumAssetDir -AppRoot $app)
            Assert-Equal $found.Count 3 'should find three asset folders'
        }
        It 'ignores icudtl.dat deeper than two levels' {
            $app = Join-Path $script:Root 'find-too-deep'
            New-Item -ItemType Directory -Path (Join-Path $app 'a\b\c') -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $app 'a\b\c\icudtl.dat') -Value 'x'
            $found = @(Find-ChromiumAssetDir -AppRoot $app)
            Assert-Equal $found.Count 0 'should not find anything'
        }
        It 'returns nothing for a folder that is not a Chromium app' {
            $app = Join-Path $script:Root 'find-none'
            New-Item -ItemType Directory -Path $app -Force | Out-Null
            $found = @(Find-ChromiumAssetDir -AppRoot $app)
            Assert-Equal $found.Count 0 'empty folder has no assets'
        }
    }

    Context 'Get-StrayEntrySource' {
        It 'reports the folder where the package entry is set explicitly' {
            $app = Build-FakeApp -Name 'source-test' -WithStrayEntry
            $src = Get-StrayEntrySource -LiteralPath (Join-Path $app 'app-1.0.0')
            Assert-True ($null -ne $src) 'should find a source'
            Assert-Equal $src.Folder $app 'source folder'
        }
    }

    Context 'end to end (child process)' {
        It 'check mode reports the problem, exits 1 and changes nothing' {
            $app = Build-FakeApp -Name 'e2e-check' -WithStrayEntry
            $res = Invoke-Tool -ToolArgs @('-Path', $app)
            Assert-Equal $res.ExitCode 1 'exit code in check mode'
            Assert-True ($res.Output -match 'AFFECTED') 'output should say AFFECTED'
            $r = Get-AclReport -LiteralPath (Join-Path $app 'app-1.0.0\icudtl.dat')
            Assert-True $r.Affected 'check mode must not change permissions'
        }
        It '-Fix -WhatIf exits 1 and changes nothing' {
            $app = Build-FakeApp -Name 'e2e-whatif' -WithStrayEntry
            $log = Join-Path $script:Root 'e2e-whatif.log'
            $res = Invoke-Tool -ToolArgs @('-Path', $app, '-Fix', '-WhatIf', '-LogPath', $log)
            Assert-Equal $res.ExitCode 1 'exit code for -WhatIf'
            $r = Get-AclReport -LiteralPath (Join-Path $app 'app-1.0.0\icudtl.dat')
            Assert-True $r.Affected '-WhatIf must not change permissions'
            Assert-True (-not (Test-Path -LiteralPath $log)) '-WhatIf must not write a change log'
        }
        It '-Fix repairs the folder, exits 0 and writes an undo record' {
            $app = Build-FakeApp -Name 'e2e-fix' -WithStrayEntry
            $log = Join-Path $script:Root 'e2e-fix.log'
            $res = Invoke-Tool -ToolArgs @('-Path', $app, '-Fix', '-LogPath', $log)
            Assert-Equal $res.ExitCode 0 'exit code after fix'
            $r = Get-AclReport -LiteralPath (Join-Path $app 'app-1.0.0\icudtl.dat')
            Assert-True (-not $r.Affected) 'folder should be repaired'
            Assert-True ($r.PackageSids -contains $script:FakePackageSid) 'the existing entry must be kept'
            $logText = Get-Content -LiteralPath $log -Raw
            Assert-True ($logText -match '/remove:g \*S-1-15-2-1') 'log should contain the undo command'
        }
        It 'a second run after the fix is clean and exits 0' {
            $app = Build-FakeApp -Name 'e2e-twice' -WithStrayEntry
            $log = Join-Path $script:Root 'e2e-twice.log'
            Invoke-Tool -ToolArgs @('-Path', $app, '-Fix', '-LogPath', $log) | Out-Null
            $res = Invoke-Tool -ToolArgs @('-Path', $app)
            Assert-Equal $res.ExitCode 0 'exit code on re-check'
        }
        It 'a folder that does not exist exits 2' {
            $res = Invoke-Tool -ToolArgs @('-Path', (Join-Path $script:Root 'does-not-exist'))
            Assert-Equal $res.ExitCode 2 'exit code for missing folder'
        }
        It 'a healthy app exits 0' {
            $app = Build-FakeApp -Name 'e2e-clean'
            $res = Invoke-Tool -ToolArgs @('-Path', $app)
            Assert-Equal $res.ExitCode 0 'exit code for healthy app'
        }
    }
}
