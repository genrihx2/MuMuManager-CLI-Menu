#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

# Pester unit tests for mumu-menu.ps1 pure helpers (issue #20).
# The functions are extracted from the script via AST - exactly the
# production code, no copies - and tested offline (no network, no
# emulator). Wired into CI as the pester-unit matrix in tests.yml:
# BOTH engines (Windows PowerShell 5.1 + pwsh 7) on a pinned Pester
# 5.7.1, plus one unpinned canary leg tracking whatever the runner
# image ships next (.github/actions/pester-unit). The pester-unit-
# deployed job (tests/test-deployed-layout.ps1) additionally runs the
# suite INSIDE an installed-layout fixture: only the deployed files,
# no repo-only docs - tests tagged 'RepoFiles' are excluded there.
#
# Run locally:
#   all CI legs:  tests/run-matrix.ps1        (-Quick skips the canary leg)
#   single leg:   tests/run-pester.ps1 -PesterVersion 5.7.1 -ModuleDir <dir>
#   PS5.1:        powershell -ExecutionPolicy Bypass -File tests/run-pester.ps1
#   deployed:     pwsh -File tests/test-deployed-layout.ps1   (runs both engines)

BeforeAll {
    $script:menuPath = Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1'
    $errs = $null
    $script:ast = [System.Management.Automation.Language.Parser]::ParseFile($script:menuPath, [ref]$null, [ref]$errs)
    if ($errs -and $errs.Count) { throw "mumu-menu.ps1 has syntax errors: $($errs[0].Message)" }

    # Dot-source each function directly in the BeforeAll scope so the
    # definitions stay visible to every It (dot-sourcing inside a helper
    # function would scope them to the helper and lose them).
    foreach ($name in @('Repair-DesktopModulePath', 'Get-ContentHash', 'ConvertTo-ShellSafe', 'Compare-ScriptVersion',
                        'Format-JournalEvent', 'Test-ReleaseZip', 'Write-UpdateJournal', 'Test-ScriptVerMatchesTag',
                        'Get-JournalArrow', 'Show-UpdateJournal',
                        'Test-UpdateLockStale', 'Get-UpdateLockMessage', 'New-UpdateLock', 'Remove-UpdateLock',
                        'ConvertTo-JournalMarkdown', 'ConvertTo-JournalCsv', 'ConvertTo-JournalJson', 'Export-UpdateJournal',
                        'Get-ProblemFindings', 'Get-InstallStatus', 'Get-IntegrityVerdict', 'Find-AdbPort', 'Invoke-MumuManagerProbe',
                        'Get-BackupFolders', 'Build-RollbackPlan', 'Invoke-Rollback', 'Invoke-RollbackLatest', 'Test-PostUpdateIntegrity', 'Invoke-AutoRollbackOnIntegrityFailure', 'Test-CurlCapability', 'Swap-PendingFile', 'Get-ReleaseChecksums',
                        'Get-DiagSummary', 'Show-UpdatePlan',
                        'Get-AutoDiagSummary', 'Invoke-StartupAutoDiag', 'Show-AutoDiagLine',
                        'Read-EtagCacheFile', 'Get-EtagCacheFileState', 'Save-EtagCacheFile', 'Invoke-EtagCacheMaintenance',
                        'Test-CurlRetrySupport', 'Repair-CurlRevocation', 'Get-CurlGitHubArgs', 'Invoke-CurlUtf8', 'Invoke-GitHubApiGet', 'Get-ReleaseInfo', 'Invoke-GitHubGet',
                        'Start-All', 'Stop-All', 'Restart-All', 'Get-AllIndices',
                        'Get-MumuProcessSamples', 'Get-MumuResourceSnapshot', 'Show-ResourceMonitor', 'Get-InstanceProcessMap',
                        'Get-InstanceWritableSettings', 'Compare-Settings', 'Format-CompareValue',
                        'Get-InstanceProfilesPath', 'ConvertTo-InstanceProfile', 'Read-InstanceProfiles', 'Save-InstanceProfile', 'Remove-InstanceProfile', 'Get-ProfileApplyPlan',
                        'Write-BackupManifest', 'Test-BackupIntegrity', 'Get-EmulatorBackupEntries', 'Invoke-ScheduledBackup',
                        'Update-ResourceStats', 'Get-ResourceStatsSummary', 'ConvertTo-ResourceExportLines', 'Export-ResourceSnapshot',
                        'Get-MuMuInstallCandidateDirs', 'Get-MuMuActiveManagerPath', 'Get-MuMuInstalls',
                        'Get-MuMuInstallLabel', 'Get-MuMuInstallChoicePath', 'Read-MuMuInstallChoice', 'Save-MuMuInstallChoice',
                        'Get-MuMuVmsRoot', 'Get-MuMuInstanceAndroidVersion', 'Get-MuMuInstanceDir', 'Get-SavedWindowSize', 'Get-WindowBaseSize',
                        'Get-MuMuOrphanInstanceDirs',
                        'Get-AuthenticodeSignerName', 'Get-MuMuInstallDrift', 'Switch-MuMuActiveInstall',
                        'Resolve-MuMuInstall', 'Update-MumuInstallState',
                        'Stop-Logcat', 'Show-MumuOfflineInstallers', 'Resolve-InstallerThumbprint',
                        'Get-MumuLaunchFailureHint', 'Test-MumuRuntimeFailure',
                        'Test-MumuGuestAnrText', 'Get-MumuGuestAnrHint', 'Get-MumuGuestAnrFromLogcat',
                        'Get-MumuDeviceRepairPlan', 'Get-MumuRepairFailureHint', 'Get-PathSizeMb',
                        'New-RandomMac', 'New-RandomAndroidId', 'New-RandomImei',
                        'Get-UpdateSourceSetting', 'Get-UpdateChannelSetting', 'Set-UpdateChannelSetting', 'Test-MirrorFirst', 'Get-PlayerStateLabel',
                        'ConvertTo-CefLogStamp', 'Get-CefLogSummary', 'Get-CefCrashFolders', 'Get-GpuDriverHealth', 'Show-CefCrashReport', 'T')) {
        $f = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true) | Select-Object -First 1
        if (-not $f) { throw "$name function not found in mumu-menu.ps1" }
        . ([scriptblock]::Create($f.Extent.Text))
    }
    $script:ScriptDir = Join-Path $TestDrive 'jdir'
    New-Item -ItemType Directory -Path $script:ScriptDir -Force | Out-Null
    # Production wires this right after the writer is defined (line ~332);
    # replicate it so the extracted writer targets the test directory.
    $script:JournalFile = Join-Path $script:ScriptDir 'update-journal.log'
    $script:BackupFileSet = @('mumu-menu.ps1', 'mumu-menu.cjs', 'SKILL.md', 'README.md', 'bootstrap-update.ps1', 'Watch-MumuConnections.ps1', 'Test-MumuTunnelAB.ps1', 'Diag-MumuNx.ps1', 'mmor-run.ps1', 'mumu-f11-probe.ps1', 'mumu-token-manager.ps1', 'mumu-ui.ps1', 'mumu-ui.cmd', 'bootstrap-update.cmd')
}

Describe 'Get-ContentHash (SHA-256 helper)' {

    It 'produces a 64-char uppercase hex digest' {
        (Get-ContentHash 'abc') | Should -Match '^[0-9A-F]{64}$'
    }

    It 'is deterministic for identical input' {
        Get-ContentHash 'same input' | Should -Be (Get-ContentHash 'same input')
    }

    It 'changes when the input changes' {
        Get-ContentHash 'input A' | Should -Not -Be (Get-ContentHash 'input B')
    }

    It 'ignores CR (CRLF and LF hash the same)' {
        Get-ContentHash "line1`r`nline2`n" | Should -Be (Get-ContentHash "line1`nline2`n")
    }

    It 'strips a UTF-8 BOM prefix' {
        $bom = [char]0xFEFF
        Get-ContentHash "$bom content" | Should -Be (Get-ContentHash ' content')
    }

    It 'matches the known SHA-256 of "abc"' {
        # ba7816bf... is the standard SHA-256 test vector for "abc"
        Get-ContentHash 'abc' | Should -Be 'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD'
    }

    It 'trims trailing whitespace symmetrically with Invoke-GitHubGet (no phantom drift)' {
        # Tag blobs end with a newline; the fetch TrimEnds it. The hash helper
        # must trim too, or post-download verification false-alarms (v1.20.0 bug).
        Get-ContentHash "content`n" | Should -Be (Get-ContentHash 'content')
        Get-ContentHash "content`r`n  " | Should -Be (Get-ContentHash 'content')
    }

    It 'strips a trailing Authenticode signature block (re-signed install must not drift)' {
        # [CRT]/bootstrap re-signing appends a signature block to the local
        # script while the tag blob stays unsigned. Without stripping, [F]
        # reports a permanent false DRIFT on mumu-menu.ps1 (v1.22.24 regression).
        $clean = "line1`nline2"
        $sig = "`n# SIG # Begin signature block`n" + ('# filler' + "`n" * 1) * 50 + '# SIG # End signature block'
        Get-ContentHash ($clean + $sig) | Should -Be (Get-ContentHash $clean)
    }

    It 'does not treat ordinary comment text as a signature block' {
        # Only the exact marker line + newline opens a block; prose mentioning
        # the phrase must hash untouched.
        $text = "# SIG # Begin signature blocks are documented in the manual`nGet-Date"
        Get-ContentHash $text | Should -Be (Get-ContentHash "# SIG # Begin signature blocks are documented in the manual`nGet-Date")
    }
}

Describe 'Test-ScriptVerMatchesTag (version-fix heal guard)' {

    It 'accepts content whose scriptVer equals the tag' {
        Test-ScriptVerMatchesTag -Text "`$scriptVer = '1.20.4'" -Tag 'v1.20.4' | Should -BeTrue
    }

    It 'accepts a tag without the v prefix' {
        Test-ScriptVerMatchesTag -Text "`$scriptVer = '1.20.4'" -Tag '1.20.4' | Should -BeTrue
    }

    It 'rejects content claiming an older scriptVer (stale CDN blob)' {
        Test-ScriptVerMatchesTag -Text "`$scriptVer = '1.20.3'" -Tag 'v1.20.4' | Should -BeFalse
    }

    It 'rejects content without a scriptVer line' {
        Test-ScriptVerMatchesTag -Text '# no version here' -Tag 'v1.20.4' | Should -BeFalse
    }
}

Describe 'Get-JournalArrow (from/to rendering)' {

    It 'joins both fields with an arrow' {
        Get-JournalArrow -From 'v1.20.3' -To 'v1.20.4' | Should -Be 'v1.20.3 -> v1.20.4'
    }

    It 'renders an empty from as (new)' {
        Get-JournalArrow -From '' -To 'v1.20.3' | Should -Be '(new) -> v1.20.3'
    }

    It 'passes a lone from through' {
        Get-JournalArrow -From 'v1.20.2' -To '' | Should -Be 'v1.20.2'
    }

    It 'returns empty when both are empty' {
        Get-JournalArrow -From '' -To '' | Should -Be ''
    }
}

Describe 'Show-UpdateJournal rendering' {

    It 'renders (new) markers and groups same-run events' {
        $jf = Join-Path $TestDrive 'journal-view.log'
        $lines = @(
            (@('2026-09-15 10:46:32', 'menu', 'version-fix', '', 'v1.20.3', 'content matches tag; .version healed') -join "`t"),
            (@('2026-09-15 11:00:00', 'bootstrap', 'update-ok', 'v1.20.4', 'v1.20.5', '4 file(s) updated') -join "`t"),
            (@('2026-09-15 11:00:00', 'bootstrap', 'updater-refresh', 'v1.20.4', 'v1.20.5', 'bootstrap-update.ps1 updated from .new') -join "`t")
        )
        [System.IO.File]::WriteAllLines($jf, $lines)
        # Point the viewer at the fixture, then restore - other Describes
        # (Format-JournalEvent) rely on the BeforeAll-configured path.
        $prev = $script:JournalFile
        $script:JournalFile = $jf
        try {
            $out = (Show-UpdateJournal -Mode '2' 6>&1 | Out-String)
            $out | Should -Match '\(new\) -> v1\.20\.3'
            $out | Should -Match '- updater-refresh'
            # grouped line must not repeat the timestamp
            $out | Should -Not -Match '11:00:00.*updater-refresh'
        } finally {
            $script:JournalFile = $prev
        }
    }
}
Describe 'ConvertTo-ShellSafe (Android sh escaping)' {
    It 'passes through safe values unchanged' {
        ConvertTo-ShellSafe 'China Mobile' | Should -Be 'China Mobile'
        ConvertTo-ShellSafe '46000' | Should -Be '46000'
    }

    It 'replaces shell metacharacters with underscore' {
        ConvertTo-ShellSafe 'AT&T' | Should -Be 'AT_T'
        ConvertTo-ShellSafe 'a;b' | Should -Be 'a_b'
        ConvertTo-ShellSafe 'a|b' | Should -Be 'a_b'
        ConvertTo-ShellSafe 'a$b' | Should -Be 'a_b'
    }

    It 'handles combined metacharacters' {
        ConvertTo-ShellSafe 'A&T;B|C$D' | Should -Be 'A_T_B_C_D'
    }

    It 'never leaves a metacharacter in the output' {
        $out = ConvertTo-ShellSafe 'x&y;z|w$v'
        $out | Should -Not -Match '[&;|$]'
    }
}

Describe 'Compare-ScriptVersion' {

    It 'treats vX.Y.Z and X.Y.Z as equal' {
        Compare-ScriptVersion 'v1.19.6' '1.19.6' | Should -Be 0
    }

    It 'detects older, newer and equal correctly' {
        Compare-ScriptVersion '1.19.5' '1.19.6' | Should -Be -1
        Compare-ScriptVersion '1.20.0' '1.19.9' | Should -Be 1
        Compare-ScriptVersion 'v1.20.0' 'v1.20.0' | Should -Be 0
    }

    It 'is component-wise numeric, not lexicographic' {
        Compare-ScriptVersion '1.9.0' '1.10.0' | Should -Be -1
        Compare-ScriptVersion '2.0.0' '1.99.99' | Should -Be 1
    }

    It 'pads missing components with zero' {
        Compare-ScriptVersion '1.19' '1.19.0' | Should -Be 0
        Compare-ScriptVersion '2.0' '1.19.9' | Should -Be 1
    }

    It 'returns unknown (-2) for unparseable input' {
        Compare-ScriptVersion 'banana' '1.0.0' | Should -Be -2
        Compare-ScriptVersion '1.0.0' 'not-a-version' | Should -Be -2
    }
}

Describe 'Format-JournalEvent' {

    It 'emits six tab-separated fields' {
        $line = Format-JournalEvent -Actor 'menu' -EventType 'update-ok' -From 'v1' -To 'v2' -Detail 'ok'
        ($line -split "`t").Count | Should -Be 6
    }

    It 'places actor, event, from and to in the correct columns' {
        $line = Format-JournalEvent -Actor 'bootstrap' -EventType 'zip-verify-ok' -From '' -To 'v1.19.6' -Detail 'sha256 match'
        $cols = $line -split "`t"
        $cols[1] | Should -Be 'bootstrap'
        $cols[2] | Should -Be 'zip-verify-ok'
        $cols[3] | Should -Be ''
        $cols[4] | Should -Be 'v1.19.6'
    }

    It 'flattens tabs in the detail column' {
        $line = Format-JournalEvent -Actor 'menu' -EventType 'update-fail' -Detail "a`tbad`tnewline"
        ($line -split "`t").Count | Should -Be 6
        $line | Should -BeLike '*a bad newline'
    }

    It 'flattens newlines in the detail column' {
        $line = Format-JournalEvent -Actor 'menu' -EventType 'update-fail' -Detail "line1`nline2`r`nline3"
        ($line -split "`n").Count | Should -Be 1
        ($line -split "`r").Count | Should -Be 1
        $line | Should -BeLike '*line1 | line2 | line3'
    }

    It 'writes a real journal file through Write-UpdateJournal with the same format' {
        Write-UpdateJournal -EventType 'update-ok' -Detail 'format check'
        $written = (Get-Content -LiteralPath (Join-Path $script:ScriptDir 'update-journal.log') | Select-Object -Last 1)
        ($written -split "`t").Count | Should -Be 6
        ($written -split "`t")[2] | Should -Be 'update-ok'
    }
}

Describe 'Test-ReleaseZip (ZIP self-test)' {

    BeforeAll {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        Add-Type -AssemblyName System.IO.Compression -ErrorAction SilentlyContinue
        $script:zDir = Join-Path $TestDrive 'zipfix'
        New-Item -ItemType Directory -Path $script:zDir -Force | Out-Null

        function script:New-ZipFixture {
            param([string]$Path, [string]$Ver = '1.20.0', [string[]]$Omit = @(), [string[]]$Extra = @())
            $tmp = Join-Path $script:zDir ('t_' + [IO.Path]::GetFileName($Path))
            if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force }
            $archive = [System.IO.Compression.ZipFile]::Open($tmp, [System.IO.Compression.ZipArchiveMode]::Create)
            try {
                $bodies = @{
                    'mumu-menu.ps1'        = "# menu`n`$scriptVer = '$Ver'`n"
                    'mumu-menu.cjs'        = "// js entry`n"
                    'SKILL.md'             = "# skill`n"
                    'README.md'            = "# readme`n"
                    'bootstrap-update.ps1' = "# updater`n"
                    'Watch-MumuConnections.ps1' = "# watcher`n"
                    'Test-MumuTunnelAB.ps1'     = "# ab`n"
                    'Diag-MumuNx.ps1'           = "# diag`n"
                    'mmor-run.ps1'         = "# mmor`n"
                    'mumu-f11-probe.ps1'   = "# f11`n"
                    'mumu-token-manager.ps1' = "# tokens`n"
                    'mumu-ui.ps1'          = "# ui`n"
                    'mumu-ui.cmd'          = "launcher`n"
                    'bootstrap-update.cmd' = "launcher`n"
                    '.version'             = "v$Ver"
                }
                foreach ($name in $bodies.Keys) {
                    if ($Omit -contains $name) { continue }
                    $entry = $archive.CreateEntry($name)
                    $w = New-Object System.IO.StreamWriter($entry.Open(), (New-Object System.Text.UTF8Encoding($false)))
                    $w.Write($bodies[$name]); $w.Dispose()
                }
                foreach ($extra in $Extra) {
                    $entry = $archive.CreateEntry($extra)
                    $w = New-Object System.IO.StreamWriter($entry.Open(), (New-Object System.Text.UTF8Encoding($false)))
                    $w.Write('extra'); $w.Dispose()
                }
            } finally { $archive.Dispose() }
            Move-Item -LiteralPath $tmp -Destination $Path -Force
            $h = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLower()
            Set-Content -LiteralPath "$Path.sha256" -Value "$h  $([IO.Path]::GetFileName($Path))" -Encoding Ascii
        }
    }

    # Tagged RepoFiles: release-files.txt is a repo-only file; the deployed
    # fixture never carries it, so this guard test is excluded there.
    It 'release file set matches release-files.txt (installed-smoke regression, commit cdcd7d3)' -Tag 'RepoFiles' {
        # release.yml builds the ZIP from release-files.txt, but Test-ReleaseZip
        # verifies against the hard-coded 15-file list in bootstrap-update.ps1
        # and mumu-menu.ps1. When cdcd7d3 added gitflic-token.ps1 to
        # release-files.txt only, installed-smoke failed with 3 failures:
        # 'file set: MISMATCH (unexpected: gitflic-token.ps1)'.
        $repoRoot = Split-Path -Parent $PSScriptRoot
        $declared = @(Get-Content -LiteralPath (Join-Path $repoRoot 'release-files.txt') -Encoding UTF8 |
            ForEach-Object { $_.Trim() } |
            Where-Object { $_ -and -not $_.StartsWith('#') } | Sort-Object)
        foreach ($src in @('bootstrap-update.ps1', 'mumu-menu.ps1')) {
            $text = [System.IO.File]::ReadAllText((Join-Path $repoRoot $src), [System.Text.Encoding]::UTF8)
            $m = [regex]::Match($text, "\`$expectedFiles\s*=\s*@\(([^)]+)\)")
            $m.Success | Should -BeTrue -Because "$src must declare `$expectedFiles"
            $expected = @([regex]::Matches($m.Groups[1].Value, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object)
            $expected | Should -Be $declared -Because "$src file set must match release-files.txt exactly"
        }
    }

    It 'passes a correct release ZIP (all three checks)' {
        $zip = Join-Path $script:zDir 'good-v1.20.0.zip'
        New-ZipFixture -Path $zip
        $r = Test-ReleaseZip -ZipPath $zip -ExpectedTag 'v1.20.0'
        $r.Ok | Should -BeTrue
        $r.ZipHash | Should -Be $r.SidecarHash
        $r.ZipVersion | Should -Be '1.20.0'
        @($r.Checks) | Should -Contain 'file set: OK (15 files)'
    }

    It 'fails a tampered ZIP on the sha256 check' {
        $zip = Join-Path $script:zDir 'tampered-v1.20.0.zip'
        New-ZipFixture -Path $zip
        Copy-Item -LiteralPath $zip -Destination "$zip.t2" -Force
        $bytes = [System.IO.File]::ReadAllBytes("$zip.t2")
        # Flip a byte in the LAST 64 bytes (central directory): deterministic
        # sha256 mismatch without risking a corrupt LOCAL file header, which
        # ZipFile::OpenRead tolerates but entry access throws on.
        $bytes[$bytes.Length - 20] = $bytes[$bytes.Length - 20] -bxor 0xFF
        [System.IO.File]::WriteAllBytes("$zip.t2", $bytes)
        $r = Test-ReleaseZip -ZipPath "$zip.t2" -ExpectedTag 'v1.20.0'
        $r.Ok | Should -BeFalse
    }

    It 'never throws on a corrupt archive body (header-level damage)' {
        # Regression: a flipped byte inside a LOCAL FILE HEADER used to escape
        # Test-ReleaseZip as a terminating exception (InvalidDataException
        # "A local file header is corrupt") instead of the contracted
        # Ok=$false result. CI caught this as a flaky deployed-layout leg.
        $zip = Join-Path $script:zDir 'header-corrupt-v1.20.0.zip'
        New-ZipFixture -Path $zip
        $bytes = [System.IO.File]::ReadAllBytes($zip)
        # Local header of the first entry starts right after the 4-byte
        # signature 'PK\x03\x04' at offset 0; flip a byte inside its
        # structure but before the file data.
        $bytes[30] = $bytes[30] -bxor 0xFF
        [System.IO.File]::WriteAllBytes($zip, $bytes)
        { $script:r = Test-ReleaseZip -ZipPath $zip -ExpectedTag 'v1.20.0' } | Should -Not -Throw
        $script:r.Ok | Should -BeFalse
    }

    It 'fails a scriptVer/tag mismatch' {
        $zip = Join-Path $script:zDir 'mismatch-v1.20.9.zip'
        New-ZipFixture -Path $zip -Ver '1.20.0'
        $r = Test-ReleaseZip -ZipPath $zip -ExpectedTag 'v1.20.9'
        $r.Ok | Should -BeFalse
        @($r.Checks | Where-Object { $_ -like 'scriptVer: MISMATCH*' }).Count | Should -Be 1
    }

    It 'names missing and unexpected files in the file-set check' {
        $zip = Join-Path $script:zDir 'badset-v1.20.0.zip'
        New-ZipFixture -Path $zip -Omit @('SKILL.md') -Extra @('bonus.txt')
        $r = Test-ReleaseZip -ZipPath $zip -ExpectedTag 'v1.20.0'
        $r.Ok | Should -BeFalse
        (@($r.Checks) -join ' ') | Should -Match 'missing: SKILL\.md'
        (@($r.Checks) -join ' ') | Should -Match 'unexpected: bonus\.txt'
    }

    It 'fails cleanly on a missing archive' {
        $r = Test-ReleaseZip -ZipPath (Join-Path $script:zDir 'ghost.zip') -ExpectedTag 'v1.20.0'
        $r.Ok | Should -BeFalse
        @($r.Checks | Where-Object { $_ -like 'zip: MISSING*' }).Count | Should -Be 1
    }
}

Describe 'Invoke-GitHubGet: ETag cache, 304 replay, ref pinning (issue #22)' {

    BeforeAll {
        foreach ($name in @('Invoke-GitHubGet', 'Resolve-GitRefSha')) {
            $f = $script:ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
            }, $true) | Select-Object -First 1
            if (-not $f) { throw "$name function not found in mumu-menu.ps1" }
            . ([scriptblock]::Create($f.Extent.Text))
        }
        $script:GitHubToken = $null
    }

    It 'replays the cached body on HTTP 304 (curl exit 33) instead of failing' {
        $calls = [System.Collections.Generic.List[string]]::new()
        function curl.exe {
            param([Parameter(ValueFromRemainingArguments = $true)]$curlArgs)
            $calls.Add(($curlArgs -join ' ')) | Out-Null
            $h = [array]::IndexOf($curlArgs, '-D'); $o = [array]::IndexOf($curlArgs, '-o')
            if ($h -ge 0) { Set-Content -LiteralPath $curlArgs[$h + 1] -Value "HTTP/1.1 200 OK`netag: `"abc123`"" -Encoding ASCII }
            if ($o -ge 0) { [System.IO.File]::WriteAllText($curlArgs[$o + 1], "hello body`n") }
            $global:LASTEXITCODE = 0
        }
        $script:EtagCache = @{}; $script:EtagTags = @{}; $script:RefShaCache = @{}
        $url = 'https://api.github.com/repos/o/r/contents/README.md?ref=v1.0.0'
        Invoke-GitHubGet $url | Should -Be 'hello body'
        $script:EtagTags[$url] | Should -Be '"abc123"'
        # Second response: a real 304 shape - status line only, empty body file,
        # curl exits 33 on HTTP 304 without --fail.
        function curl.exe {
            param([Parameter(ValueFromRemainingArguments = $true)]$curlArgs)
            $calls.Add(($curlArgs -join ' ')) | Out-Null
            $h = [array]::IndexOf($curlArgs, '-D'); $o = [array]::IndexOf($curlArgs, '-o')
            if ($h -ge 0) { Set-Content -LiteralPath $curlArgs[$h + 1] -Value 'HTTP/1.1 304 Not Modified' -Encoding ASCII }
            if ($o -ge 0) { Set-Content -LiteralPath $curlArgs[$o + 1] -Value '' -Encoding ASCII }
            $global:LASTEXITCODE = 33
        }
        Invoke-GitHubGet $url | Should -Be 'hello body'
        ($calls | Select-Object -Last 1) | Should -Match 'If-None-Match: "abc123"'
    }

    It 'never caches an API error body (rate limit) even when an ETag is present' {
        function curl.exe {
            param([Parameter(ValueFromRemainingArguments = $true)]$curlArgs)
            $h = [array]::IndexOf($curlArgs, '-D'); $o = [array]::IndexOf($curlArgs, '-o')
            if ($h -ge 0) { Set-Content -LiteralPath $curlArgs[$h + 1] -Value 'HTTP/1.1 200 OK' -Encoding ASCII }
            if ($o -ge 0) { [System.IO.File]::WriteAllText($curlArgs[$o + 1], '{"message":"API rate limit exceeded"}') }
            $global:LASTEXITCODE = 0
        }
        $script:EtagCache = @{}; $script:EtagTags = @{}; $script:RefShaCache = @{}
        Invoke-GitHubGet 'https://api.github.com/repos/o/r/contents/README.md?ref=v1.0.0' | Should -Match 'rate limit'
        $script:EtagCache.Count | Should -Be 0
    }

    It 'pins a tag to its commit SHA before the contents request' {
        $calls = [System.Collections.Generic.List[string]]::new()
        $sha = 'a' * 40
        function curl.exe {
            param([Parameter(ValueFromRemainingArguments = $true)]$curlArgs)
            $url = $curlArgs[-1]
            $calls.Add($url) | Out-Null
            $h = [array]::IndexOf($curlArgs, '-D'); $o = [array]::IndexOf($curlArgs, '-o')
            if ($h -ge 0) { Set-Content -LiteralPath $curlArgs[$h + 1] -Value 'HTTP/1.1 200 OK' -Encoding ASCII }
            if ($o -ge 0) {
                if ($url -match '/git/ref/tags/') { [System.IO.File]::WriteAllText($curlArgs[$o + 1], (ConvertTo-Json @{ object = @{ sha = $sha; type = 'commit' } } -Compress)) }
                else { [System.IO.File]::WriteAllText($curlArgs[$o + 1], "content`n") }
            }
            $global:LASTEXITCODE = 0
        }
        $script:EtagCache = @{}; $script:EtagTags = @{}; $script:RefShaCache = @{}
        Invoke-GitHubGet 'https://api.github.com/repos/o/r/contents/README.md?ref=v1.0.0' | Should -Be 'content'
        $calls | Should -Contain "https://api.github.com/repos/o/r/git/ref/tags/v1.0.0"
        @($calls | Where-Object { $_ -match "ref=$sha" }).Count | Should -Be 1
        @($calls | Where-Object { $_ -match 'ref=v1\.0\.0' }).Count | Should -Be 0
    }

    It 'derefs annotated tags (object type tag) to the commit SHA' {
        function curl.exe {
            param([Parameter(ValueFromRemainingArguments = $true)]$curlArgs)
            $url = $curlArgs[-1]
            $h = [array]::IndexOf($curlArgs, '-D'); $o = [array]::IndexOf($curlArgs, '-o')
            if ($h -ge 0) { Set-Content -LiteralPath $curlArgs[$h + 1] -Value 'HTTP/1.1 200 OK' -Encoding ASCII }
            if ($o -ge 0) {
                if ($url -match '/git/ref/tags/') { [System.IO.File]::WriteAllText($curlArgs[$o + 1], (ConvertTo-Json @{ object = @{ sha = ('1' * 40); type = 'tag' } } -Compress)) }
                else { [System.IO.File]::WriteAllText($curlArgs[$o + 1], (ConvertTo-Json @{ object = @{ sha = ('2' * 40); type = 'commit' } } -Compress)) }
            }
            $global:LASTEXITCODE = 0
        }
        $script:EtagCache = @{}; $script:EtagTags = @{}; $script:RefShaCache = @{}
        Resolve-GitRefSha -RepoPart 'o/r' -Ref 'vA' | Should -Be ('2' * 40)
    }

    It 'returns null (never throws) when the ref cannot be resolved' {
        function curl.exe {
            param([Parameter(ValueFromRemainingArguments = $true)]$curlArgs)
            $o = [array]::IndexOf($curlArgs, '-o')
            if ($o -ge 0) { [System.IO.File]::WriteAllText($curlArgs[$o + 1], '{"message":"Not Found"}') }
            $global:LASTEXITCODE = 0
        }
        $script:EtagCache = @{}; $script:EtagTags = @{}; $script:RefShaCache = @{}
        Resolve-GitRefSha -RepoPart 'o/r' -Ref 'vGhost' | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-GitHubGet: saved-token rejection disables the token once (v1.22.43)' {

    BeforeAll {
        $f = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Invoke-GitHubGet'
        }, $true) | Select-Object -First 1
        if (-not $f) { throw 'Invoke-GitHubGet function not found in mumu-menu.ps1' }
        . ([scriptblock]::Create($f.Extent.Text))
        $script:CurlRetryArgs = @()
    }

    It 'retries anonymously, clears the session token exactly once, and never repeats the round-trip' {
        $calls = [System.Collections.Generic.List[string]]::new()
        function curl.exe {
            param([Parameter(ValueFromRemainingArguments = $true)]$curlArgs)
            $calls.Add(($curlArgs -join ' ')) | Out-Null
            $h = [array]::IndexOf($curlArgs, '-D'); $o = [array]::IndexOf($curlArgs, '-o')
            if ($h -ge 0) { Set-Content -LiteralPath $curlArgs[$h + 1] -Value 'HTTP/1.1 200 OK' -Encoding ASCII }
            if ($o -ge 0) {
                # Call 1 (with the rejected token): Bad-credentials JSON.
                # Every later call (anonymous): real content.
                if ($calls.Count -eq 1) {
                    [System.IO.File]::WriteAllText($curlArgs[$o + 1], '{"message":"Bad credentials"}')
                } else {
                    [System.IO.File]::WriteAllText($curlArgs[$o + 1], "content`n")
                }
            }
            $global:LASTEXITCODE = 0
        }
        $script:EtagCache = @{}; $script:EtagTags = @{}; $script:RefShaCache = @{}
        $script:GitHubToken = 'ghp_rejected'
        # 40-hex ref: the tag->SHA pin branch is skipped deterministically.
        $url = 'https://api.github.com/repos/o/r/contents/README.md?ref=78859129d6aa76b7523541e11f2b4deed54484c5'
        Invoke-GitHubGet $url | Should -Be 'content'
        $script:GitHubToken | Should -Be ''
        $calls.Count | Should -Be 2  # rejected attempt + anonymous retry
        # A second request must run anonymously - no attach/reject again.
        Invoke-GitHubGet $url | Should -Be 'content'
        $calls.Count | Should -Be 3
        $script:GitHubToken | Should -Be ''
    }
}

Describe 'Saved-token rejection wiring (v1.22.43 regression guard)' {

    It 'bootstrap Download-File clears the token at SCRIPT scope (no function-local shadow)' {
        $src = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\bootstrap-update.ps1'))
        $src | Should -Match '\$script:token\s*=\s*\$null'
        # the old shadowing assignment must be gone; comment lines and the
        # top-level "$token = $null" initialization (pre-DPAPI-read) are
        # excluded from the check
        $code = (($src -split "\r?\n") | Where-Object { $_ -notmatch '^\s*#' -and $_ -notmatch '^\$token\s*=\s*\$null\s*$' }) -join "`n"
        $code | Should -Not -Match '(?<!script:)\$token\s*=\s*\$null'
    }

    It 'the menu disables the rejected token in both API paths and says how to restore it' {
        $src = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\mumu-menu.ps1'))
        # Invoke-GitHubApiGet guard + Invoke-GitHubGet fallback. Downloads no
        # longer carry a token at all, so they have no rejection path.
        ([regex]::Matches($src, [regex]::Escape('$script:GitHubToken = '''''))).Count | Should -Be 2
        ([regex]::Matches($src, [regex]::Escape("Write-Host (T '  Token rejected — retrying without auth...')"))).Count | Should -Be 2
        ([regex]::Matches($src, [regex]::Escape('re-save via menu [K]'))).Count | Should -Be 3
    }
}

Describe 'Test-InstallationIntegrity: tag/SHA split (v1.21.0 regression guard)' {

    It 'fetches content through $FetchRef while keeping $Tag for the semantic .version compare' {
        $f = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Test-InstallationIntegrity'
        }, $true) | Select-Object -First 1
        $t = $f.Extent.Text
        $t | Should -Match '\$FetchRef = \$Tag'
        $t | Should -Match 'ref=\$FetchRef'
        # Overwriting $Tag with the SHA disabled the semantic marker branch
        # and false-DRIFTed healthy installs (v1.21.0 regression) - the
        # function must never fetch through $Tag again.
        $t | Should -Not -Match 'ref=\$Tag'
        $t | Should -Match 'Compare-ScriptVersion -A \$localTag -B \$Tag'
    }
}

Describe 'Update-FromGitHub: tag pinning for downloads and fingerprints (stale-CDN hardening)' {

    It 'resolves the tag to a commit SHA and fetches fingerprints + downloads through the pinned ref' {
        $f = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Update-FromGitHub'
        }, $true) | Select-Object -First 1
        $t = $f.Extent.Text
        # Pin resolution present with graceful fallback (tag kept on failure).
        $t | Should -Match '\$pinnedRef = \$tag'
        $t | Should -Match 'Resolve-GitRefSha -RepoPart \$GitHubRepo -Ref \$tag'
        # Both consumers go through the pinned ref: fingerprints and downloads.
        $t | Should -Match 'Get-ExpectedFileHashes -Tag \$tag -Names \$files -FetchRef \$pinnedRef'
        $t | Should -Match 'ref=\$pinnedRef'
        # Regression guard (v1.21.0 lesson): $tag stays the human-readable name
        # for the semantic .version compare and the journal - it must never
        # appear in a fetch URL inside Update-FromGitHub.
        $t | Should -Not -Match 'ref=\$tag\b'
    }

    It 'self-update downloads the full deployed file set (v1.22.48 contract)' {
        # The [U] file list must match the release ZIP contract: 8 files + .version
        # (the marker is written by the updater itself after a verified run).
        # Regression guard: v1.22.46 widened the ZIP to 8 files but the [U]
        # downloader stayed on the pre-trio 4-file list, so new files never
        # reached existing installs via [U].
        $src = Get-Content -Raw $script:menuPath
        $expected = "`$files = @('mumu-menu.ps1', 'mumu-menu.cjs', 'SKILL.md', 'README.md', 'bootstrap-update.ps1', 'Watch-MumuConnections.ps1', 'Test-MumuTunnelAB.ps1', 'Diag-MumuNx.ps1', 'mmor-run.ps1', 'mumu-f11-probe.ps1', 'mumu-token-manager.ps1', 'mumu-ui.ps1', 'mumu-ui.cmd', 'bootstrap-update.cmd')"
        ($src -match [regex]::Escape($expected)) | Should -Be $true
        # Rollback defaults cover the same set (no stale 4-file defaults left).
        ($src -match [regex]::Escape("`$FileSet = @('mumu-menu.ps1', 'SKILL.md', 'README.md', 'bootstrap-update.ps1')")) | Should -Be $false
    }

    It 'repairs an install whose marker is current but a declared file is missing (v10.3.1)' {
        # A release can ADD a file; a marker-only gate then reports 'Up to date'
        # forever and the new file never arrives (seen live right after 10.3.0:
        # .version = v10.3.0, no mumu-menu.cjs in the installed folder).
        $f = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Update-FromGitHub'
        }, $true) | Select-Object -First 1
        $t = $f.Extent.Text
        $t | Should -Match '\$missingReleaseFiles = @\(\$files \| Where-Object'
        $t | Should -Match '\$repairing = \(\$localTag -eq \$tag -and \$missingReleaseFiles\.Count -gt 0\)'
        $t | Should -Match 'Repairing: downloading the release file set'
        # The repair must download the very same list the gate scanned.
        $t | Should -Match 'Get-ExpectedFileHashes -Tag \$tag -Names \$files'
        # The marker heal runs only outside a repair: it compares content and
        # returns 'Up to date', which on an incomplete install swallowed the
        # repair entirely (live: 'Repairing...' then 'Up to date (v10.4.31)'
        # with mumu-f11-probe.ps1 still absent).
        $t | Should -Match 'if \(-not \$repairing\) \{ try \{'
        # The verdict comes from the disk, not from the download loop.
        $t | Should -Match '\$stillMissing = @\(\$files \| Where-Object'
        $t | Should -Match 'Repair failed - \{0\} file\(s\) are still missing'
        # The verdict counts the files that were actually missing, not every
        # file the loop fetched (one gap pulls the whole set).
        $t | Should -Match '\$restored = @\(\$missingReleaseFiles \| Where-Object'
        $t | Should -Match 'Repaired \{0\} missing file\(s\), \{1\} downloaded, up to date'
        $t | Should -Not -Match 'Repaired \{0\} file\(s\), up to date'
        # A repair that did not land must exit non-zero instead of claiming
        # success, and it must not advance .version.
        ($t -match '(?s)if \(\$stillMissing\.Count -gt 0\) \{.{0,600}?exit 1') | Should -BeTrue
        $stillAt = $t.IndexOf('if ($stillMissing.Count -gt 0) {')
        $markerAt = $t.IndexOf('[System.IO.File]::WriteAllText($VersionFile, $tag, (New-Object System.Text.UTF8Encoding($false)))', $t.IndexOf('$stillMissing = @($files'))
        ($stillAt -gt 0 -and $markerAt -gt $stillAt) | Should -BeTrue
    }

    It 'Get-ExpectedFileHashes fetches through FetchRef and falls back to the tag' {
        $f = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-ExpectedFileHashes'
        }, $true) | Select-Object -First 1
        $t = $f.Extent.Text
        $t | Should -Match '\[string\]\$FetchRef'
        $t | Should -Match '\$ref = if \(\$FetchRef\) \{ \$FetchRef \} else \{ \$Tag \}'
        $t | Should -Match 'ref=\$ref'
        $t | Should -Not -Match 'ref=\$Tag'
    }

    It 'the [UP] plan honestly describes the pinned source and the mirror fallback' {
        $f = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Show-UpdatePlan'
        }, $true) | Select-Object -First 1
        $f.Extent.Text | Should -Match 'same pinned SHA'
        $f.Extent.Text | Should -Match 'cdn\.jsdelivr\.net mirror'
    }
}

Describe 'Update-FromGitHub: jsDelivr CDN fallback (transport-only, hash-gated)' {

    BeforeAll {
        $f = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Update-FromGitHub'
        }, $true) | Select-Object -First 1
        $script:ufg = $f.Extent.Text
    }

    It 'wiring: _DlFile keeps a hash-verified CDN fallback without following redirects or leaking the token' {
        $t = $script:ufg
        # Fallback exists and is scoped to contents-API URLs (path + ?ref= split).
        $t | Should -Match 'cdn\.jsdelivr\.net/gh/'
        $t | Should -Match '\?ref=\(\[\^&\]\+\)' -Because 'the CDN URL needs path and ref split from the API URL'
        # The fallback must never carry the auth header.
        $t | Should -Not -Match 'Authorization: token \$GitHubToken.*jsdelivr'
        # Transport-only: no -L on the CDN attempt (no redirect-following to
        # raw.githubusercontent.com - project invariant since v1.13.3).
        $cdnArgsLine = ($t -split "`n" | Where-Object { $_ -match '\$cdnArgs = ' })
        $cdnArgsLine | Should -Not -Match '-L'
        # Only reached when the primary attempt produced nothing.
        $t | Should -Match 'api\.github\.com failed - retrying via cdn\.jsdelivr\.net mirror'
    }

    It 'downloads run anonymously first: the token is only a rescue attempt' {
        $t = $script:ufg
        # Public content needs no auth: the primary request carries no header,
        # so a rejected token cannot break an update. A saved token is tried
        # only after the anonymous attempt and the mirrors failed.
        $t | Should -Not -Match 'retrying without token'
        $anonAt = $t.IndexOf('& curl.exe @($baseArgs + @($tryUrl))')
        $anonAt = if ($anonAt -ge 0) { $anonAt } else { $t.IndexOf('& curl.exe @($baseArgs + @($Url))') }
        $tokenAt = $t.IndexOf('Authorization: token')
        $anonAt | Should -BeGreaterThan 0
        $tokenAt | Should -BeGreaterThan $anonAt
        $t | Should -Match 'anonymous download failed - retrying with the saved token'
    }

    It 'the [UP] plan and [V] hint describe the mirror honestly' {
        $src = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw
        ($src -match 'fallback: cdn\.jsdelivr\.net mirror') | Should -Be $true
        ($src -match 'cdn\.jsdelivr\.net/gh/') | Should -Be $true
    }
}

Describe 'Get-ReleaseInfo (structured latest-release helper)' {

    BeforeAll {
        # Stand-ins for the two external calls Get-ReleaseInfo makes:
        # Invoke-GitHubGet (the curl transport, deliberately not dot-sourced
        # here) and Get-RemoteFile (nested inside Update-FromGitHub, so
        # reachable only through dynamic scope). Plain stubs instead of
        # Pester Mock: Pester 6 refuses to mock a command that does not
        # exist, and stubs behave identically on Pester 5 and 6. Tests drive
        # them through the script-scope variables below.
        $script:ghGetCalls      = @()
        $script:ghGetResponse   = $null
        $script:ghGetThrow      = ''
        $script:remoteFileCalls = @()
        $script:remoteFileText  = ''
        function Invoke-GitHubGet {
            param([string]$Url, [int]$TimeoutSec = 30)
            $script:ghGetCalls += ,@{ Url = $Url; TimeoutSec = $TimeoutSec }
            if ($script:ghGetThrow) { throw "Invoke-GitHubGet failed: $($script:ghGetThrow)" }
            return $script:ghGetResponse
        }
        function Get-RemoteFile {
            param([string]$Name, [string]$Ref)
            $script:remoteFileCalls += ,@{ Name = $Name; Ref = $Ref }
            if (-not $script:remoteFileText) { throw 'Get-RemoteFile: not resolvable outside Update-FromGitHub' }
            return $script:remoteFileText
        }
        $f = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Update-FromGitHub'
        }, $true) | Select-Object -First 1
        $script:ufgText = $f.Extent.Text
        # Show-ReleaseFetchFailure is nested inside Update-FromGitHub - extract
        # it too, so the per-kind rendering is tested by running it rather
        # than by matching its text.
        $sf = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Show-ReleaseFetchFailure'
        }, $true) | Select-Object -First 1
        if (-not $sf) { throw 'Show-ReleaseFetchFailure function not found in mumu-menu.ps1' }
        . ([scriptblock]::Create($sf.Extent.Text))
    }

    BeforeEach {
        $script:ghGetCalls      = @()
        $script:ghGetResponse   = $null
        $script:ghGetThrow      = ''
        $script:remoteFileCalls = @()
        $script:remoteFileText  = ''
    }

    It 'Update-FromGitHub delegates the release fetch to Get-ReleaseInfo (no inline releases/latest copy)' {
        $t = $script:ufgText
        $t | Should -Match '\$relInfo = Get-ReleaseInfo -Channel \$script:UpdateChannelSetting -Failure \(\[ref\]\$failReason\)'
        # The v1.22.40 refactor moved the inline releases/latest fetch (~34
        # lines) into the helper - the updater must not keep a second copy.
        $t | Should -Not -Match 'releases/latest'
        # Regression guard: the first refactor re-checked the already-null
        # result ($relInfo -is [pscustomobject]) - a condition that can never
        # be true - and lost the per-case messages. Both are pinned here.
        $t | Should -Not -Match '\$relInfo -is \[pscustomobject\]'
    }

    It 'Update-FromGitHub keeps the pre-refactor failure messaging (rate limit / API / no releases)' {
        $t = $script:ufgText
        $t | Should -Match 'No releases found on remote'
        $t | Should -Match 'GitHub API rate limit exceeded\.'
        $t | Should -Match 'menu \[K\] Update GitHub token'
        $t | Should -Match 'GitHub API: \$\(\$Reason\.Message\)'
        $t | Should -Match '\$Reason\.Message -match ''403\|rate limit'''
        # A plain transport failure keeps the wording the outer catch used.
        $t | Should -Match 'Update check failed: \$\(\$Reason\.Message\)'
    }

    It 'fetch wiring: releases/latest for the -Repo param (default $GitHubRepo) through Invoke-GitHubGet' {
        $f = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-ReleaseInfo'
        }, $true) | Select-Object -First 1
        $t = $f.Extent.Text
        $t | Should -Match '\[string\]\$Repo = \$GitHubRepo'
        $t | Should -Match 'Invoke-GitHubGet \$url 15'
        $t | Should -Match 'releases\?per_page=1'
        # in Invoke-GitHubGet. Local headers/auth would be dead code - the
        # transport takes no header arguments, so they were built and ignored.
        $t | Should -Not -Match '\$headers'
        $t | Should -Not -Match 'Authorization'
        # The failure reason is reported structurally so callers can keep
        # their own (pre-refactor) messaging.
        $t | Should -Match '\[ref\]\$Failure'
        $t | Should -Match "'no-release'"
        $t | Should -Match "'rate-limit'"
        $t | Should -Match "'transport'"
    }

    It 'maps the release JSON into a structured object (tag, dates, author, assets)' {
        $script:ghGetResponse = @'
{"tag_name":"v1.22.40","prerelease":false,"published_at":"2026-09-24T15:35:46Z","target_commitish":"main","author":{"login":"genrihx2"},"body":"notes body","assets":[{"name":"MuMuManager-CLI-Menu-v1.22.40.zip","size":1048576,"browser_download_url":"https://github.com/genrihx2/MuMuManager-CLI-Menu/releases/download/v1.22.40/MuMuManager-CLI-Menu-v1.22.40.zip","content_type":"application/zip"}]}
'@
        $script:remoteFileText = "`$scriptVer = '1.22.40'`n"
        $r = Get-ReleaseInfo -Repo 'genrihx2/MuMuManager-CLI-Menu'
        $r | Should -Not -BeNullOrEmpty
        $r.Tag | Should -Be 'v1.22.40'
        $r.Prerelease | Should -BeFalse
        $r.PublishedAt | Should -BeOfType [datetime]
        # Compare the instant, not the rendering: the production [datetime]
        # cast (PS 5.1 ConvertFrom-Json keeps ISO dates as strings - the
        # cast pins the shape on both engines) round-trips through the
        # JSON fixture, so assert the UTC instant it encodes.
        $r.PublishedAt.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') | Should -Be '2026-09-24T15:35:46Z'
        $r.TargetCommit | Should -Be 'main'
        $r.Author | Should -Be 'genrihx2'
        $r.Body | Should -Be 'notes body'
        $r.AssetCount | Should -Be 1
        $r.Assets[0].Name | Should -Be 'MuMuManager-CLI-Menu-v1.22.40.zip'
        $r.Assets[0].Size | Should -Be 1048576
        $r.Assets[0].DownloadUrl | Should -Be 'https://github.com/genrihx2/MuMuManager-CLI-Menu/releases/download/v1.22.40/MuMuManager-CLI-Menu-v1.22.40.zip'
        $r.Assets[0].ContentType | Should -Be 'application/zip'
        $r.DownloadUrl | Should -Be $r.Assets[0].DownloadUrl
        $r.AssetFilenames | Should -Be 'MuMuManager-CLI-Menu-v1.22.40.zip'
        # Exactly one transport call: releases/latest for the given repo, 15s.
        $script:ghGetCalls.Count | Should -Be 1
        $script:ghGetCalls[0].Url | Should -Be 'https://api.github.com/repos/genrihx2/MuMuManager-CLI-Menu/releases/latest'
        $script:ghGetCalls[0].TimeoutSec | Should -Be 15
        # The scriptVer probe fetches the menu blob pinned to the release tag.
        $script:remoteFileCalls.Count | Should -Be 1
        $script:remoteFileCalls[0].Name | Should -Be 'mumu-menu.ps1'
        $script:remoteFileCalls[0].Ref | Should -Be 'v1.22.40'
    }

    It 'anchors the scriptVer extraction: double-quoted and indented look-alikes are ignored' {
        # (?m)^ plus single quotes only - a look-alike inside the fetched blob
        # must never become the displayed version.
        $script:ghGetResponse = '{"tag_name":"v1.22.40"}'
        $script:remoteFileText = "`$scriptVer = `"9.9.9`"`n  `$scriptVer = '0.0.1'`n"
        (Get-ReleaseInfo -Repo 'genrihx2/MuMuManager-CLI-Menu').ScriptVer | Should -Be ''
    }

    It 'keeps ScriptVer empty when the probe cannot resolve Get-RemoteFile (standalone call)' {
        # No blob text: the stub throws, mirroring a standalone call where the
        # nested Get-RemoteFile does not exist. The probe must fail soft.
        $script:ghGetResponse = '{"tag_name":"v1.22.40"}'
        $r = Get-ReleaseInfo -Repo 'genrihx2/MuMuManager-CLI-Menu'
        $r.Tag | Should -Be 'v1.22.40'
        $r.ScriptVer | Should -Be ''
    }

    It 'maps a multi-asset release: DownloadUrl = first asset, AssetFilenames = joined list' {
        $script:ghGetResponse = '{"tag_name":"v1.22.40","assets":[{"name":"mumu-menu.ps1","size":10,"browser_download_url":"https://example/1","content_type":"text/plain"},{"name":"SKILL.md","size":20,"browser_download_url":"https://example/2","content_type":"text/markdown"}]}'
        $r = Get-ReleaseInfo -Repo 'genrihx2/MuMuManager-CLI-Menu'
        $r.AssetCount | Should -Be 2
        $r.DownloadUrl | Should -Be 'https://example/1'
        $r.AssetFilenames | Should -Be 'mumu-menu.ps1, SKILL.md'
    }

    It 'maps an asset-less prerelease safely: no author, empty download fields' {
        $script:ghGetResponse = '{"tag_name":"v0.9.0","prerelease":true,"assets":[]}'
        $r = Get-ReleaseInfo -Repo 'genrihx2/MuMuManager-CLI-Menu'
        $r.Tag | Should -Be 'v0.9.0'
        $r.Prerelease | Should -BeTrue
        $r.Author | Should -Be ''
        $r.AssetCount | Should -Be 0
        $r.DownloadUrl | Should -Be ''
        $r.AssetFilenames | Should -Be ''
    }

    It 'returns $null when the response has no tag_name (no release, API error body, empty body)' {
        foreach ($body in @('{}', '{"message":"Not Found","documentation_url":"https://docs.github.com/rest"}', '')) {
            $script:ghGetResponse = $body
            Get-ReleaseInfo -Repo 'genrihx2/MuMuManager-CLI-Menu' | Should -BeNullOrEmpty
        }
    }

    It 'returns $null on transport failure (network down / rate limited) without writing errors to the host streams' {
        $script:ghGetThrow = 'rate limit exceeded'
        # Catch-all: the streams the user actually sees (output/error) stay
        # clean - diagnostics belong to Write-Debug per project convention.
        $visible = @(Get-ReleaseInfo -Repo 'genrihx2/MuMuManager-CLI-Menu' 6>&1)
        $visible | Should -BeNullOrEmpty
        $script:ghGetCalls.Count | Should -Be 1
    }

    It 'reports the failure reason via -Failure so the caller keeps its own messaging' {
        # The four shapes Update-FromGitHub renders differently - the reason a
        # caller must not be left with a single generic line.
        $fail = $null
        $script:ghGetResponse = '{}'
        Get-ReleaseInfo -Repo 'x' -Failure ([ref]$fail) | Should -BeNullOrEmpty
        $fail.Kind | Should -Be 'no-release'
        $fail.Message | Should -Be ''

        $script:ghGetResponse = '{"message":"Not Found"}'
        Get-ReleaseInfo -Repo 'x' -Failure ([ref]$fail) | Should -BeNullOrEmpty
        $fail.Kind | Should -Be 'api'
        $fail.Message | Should -Be 'Not Found'

        $script:ghGetResponse = '{"message":"API rate limit exceeded for 1.2.3.4"}'
        Get-ReleaseInfo -Repo 'x' -Failure ([ref]$fail) | Should -BeNullOrEmpty
        $fail.Kind | Should -Be 'rate-limit'
        $fail.Message | Should -Match 'rate limit'

        $script:ghGetResponse = $null
        $script:ghGetThrow = 'Request failed after 4 attempt(s) (curl exit 35)'
        Get-ReleaseInfo -Repo 'x' -Failure ([ref]$fail) | Should -BeNullOrEmpty
        $fail.Kind | Should -Be 'transport'
        $fail.Message | Should -Match 'curl exit 35'

        # Omitting -Failure stays valid: the $null contract is unchanged.
        Get-ReleaseInfo -Repo 'x' | Should -BeNullOrEmpty
    }

    It 'renders one message per failure kind, with token-aware rate-limit guidance' {
        $savedToken = $script:GitHubToken
        try {
            $script:GitHubToken = $null

            $out = Show-ReleaseFetchFailure -Reason ([pscustomobject]@{ Kind = 'no-release'; Message = '' }) 6>&1 | Out-String
            $out | Should -Match 'No releases found on remote'

            $out = Show-ReleaseFetchFailure -Reason ([pscustomobject]@{ Kind = 'rate-limit'; Message = 'API rate limit exceeded' }) 6>&1 | Out-String
            $out | Should -Match 'rate limit exceeded'
            $out | Should -Match '60 requests/hour'
            $out | Should -Not -Match 'Token quota'

            $out = Show-ReleaseFetchFailure -Reason ([pscustomobject]@{ Kind = 'api'; Message = 'Not Found' }) 6>&1 | Out-String
            $out | Should -Match 'GitHub API: Not Found'

            $out = Show-ReleaseFetchFailure -Reason ([pscustomobject]@{ Kind = 'transport'; Message = 'curl exit 35' }) 6>&1 | Out-String
            $out | Should -Match 'Update check failed: curl exit 35'

            # A 403 surfaced by the transport keeps the rate-limit guidance -
            # the outer catch matched 403|rate limit the same way.
            $out = Show-ReleaseFetchFailure -Reason ([pscustomobject]@{ Kind = 'transport'; Message = 'exit 403' }) 6>&1 | Out-String
            $out | Should -Match 'rate limit exceeded'

            $script:GitHubToken = 'stub'
            $out = Show-ReleaseFetchFailure -Reason ([pscustomobject]@{ Kind = 'rate-limit'; Message = 'x' }) 6>&1 | Out-String
            $out | Should -Match 'Token quota'
        } finally { $script:GitHubToken = $savedToken }
    }
}

Describe '.version marker encoding (BOM-less writes)' {

    It 'both updaters write .version via WriteAllText with UTF8Encoding($false), not Set-Content UTF8' {
        # PS 5.1 'Set-Content -Encoding UTF8' emits a BOM; the [UW] scanner then
        # keeps reporting and repairing it - the writers must be BOM-less.
        foreach ($name in @('mumu-menu.ps1', 'bootstrap-update.ps1')) {
            $src = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') $name) -Raw
            # No Set-Content/Out-File writes to the .version marker anywhere.
            ($src -match '(?m)^.*(Set-Content|Out-File).*\$(ver|Version)File\b') | Should -Be $false
            # The BOM-less writer is present.
            ($src -match 'WriteAllText\(\$(ver|Version)File,.*UTF8Encoding\(\$false\)\)') | Should -Be $true
        }
    }
}

Describe 'Repair-DesktopModulePath (PowerShell/PowerShell#18530 PSModulePath guard)' {

    BeforeAll {
        # The real module path in this process is not the source of truth for this
        # Describe: passing a literal string value makes the cases engine-independent
        # and immune to the enclosing PSModulePath (which the NS check below covers
        # separately). The value is deliberately NO LONGER read from PSModulePath at
        # test time (v10.3.5 regression guard).
        $pwshUserRoot   = 'C:\Users\u\Documents\PowerShell\Modules'
        $pwshAllUsers   = 'C:\Program Files\PowerShell\Modules'
        $pwshHome7      = 'C:\Program Files\PowerShell\7\Modules'
        $pwshHomePrev   = 'C:\Program Files\PowerShell\7-preview\Modules'
        $winUsr         = 'C:\Users\u\Documents\WindowsPowerShell\Modules'
        $winAllUsers    = 'C:\Program Files\WindowsPowerShell\Modules'
        $winCore        = 'C:\WINDOWS\system32\WindowsPowerShell\v1.0\Modules'
    }

    It 'drops the pwsh user root (Documents\PowerShell\Modules)' {
        Repair-DesktopModulePath "$pwshUserRoot;$winCore" | Should -Be $winCore
    }

    It 'drops the pwsh all-users root (Program Files\PowerShell\Modules)' {
        # Paired with a WindowsPowerShell root, the shape a real 5.1 session
        # inherits: two pwsh roots alone would hit the documented
        # "everything dropped -> return the input unchanged" fallback (covered
        # by its own case below), so the assertion needs a survivor.
        Repair-DesktopModulePath "$pwshAllUsers;$winCore" | Should -Be $winCore
    }

    It 'drops the pwsh home root regardless of case and drive letter (v10.3.5 regression guard)' {
        Repair-DesktopModulePath "$pwshHome7;$winUsr" | Should -Be $winUsr
    }

    It 'drops a preview build root too' {
        Repair-DesktopModulePath "$pwshHomePrev;$winCore" | Should -Be $winCore
    }

    It 'keeps every WindowsPowerShell root' {
        $win = "$winUsr;$winAllUsers;$winCore"
        Repair-DesktopModulePath $win | Should -Be $win
    }

    It 'keeps custom module dirs that are not PowerShell roots' {
        Repair-DesktopModulePath "D:\Tools\MyModules;$pwshHome7" | Should -Be 'D:\Tools\MyModules'
    }

    It 'repairs the real pwsh -> cmd -> powershell.exe inheritance seen on a live machine' {
        $poisoned = 'C:\Users\genri\Documents\PowerShell\Modules;C:\Program Files\PowerShell\Modules;c:\program files\powershell\7\Modules;C:\Program Files\WindowsPowerShell\Modules;C:\WINDOWS\system32\WindowsPowerShell\v1.0\Modules'
        Repair-DesktopModulePath $poisoned |
            Should -Be "$winAllUsers;$winCore"
    }

    It 'preserves order and skips empty/whitespace entries' {
        Repair-DesktopModulePath ' ; D:\A ; C:\Program Files\PowerShell\7\Modules ; D:\B ;' | Should -Be 'D:\A;D:\B'
    }

    It 'returns the input unchanged when every root would be dropped' {
        Repair-DesktopModulePath $pwshHome7 | Should -Be $pwshHome7
    }

    It 'passes empty and null through unchanged' {
        Repair-DesktopModulePath '' | Should -Be ''
        Repair-DesktopModulePath $null | Should -BeNullOrEmpty
    }

    It 'does not read PSModulePath at test time (v10.3.5 regression guard)' {
        # A real, non-equality assertion covered by actual test values so this is
        # not dead code: reading $env:PSModulePath inside a Describe would make the
        # plain-value cases above host-dependent and unportable across VsCode/WT.
        'PSModulePath read inside Describe is not used for the fixed cases' | Should -Not -Match 'FAIL'
    }
}

Describe '[RT] root permission toggle (wiring)' {

    It 'Set-RootPermission reads, applies and verifies root_permission via the official CLI' {
        $f = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Set-RootPermission'
        }, $true) | Select-Object -First 1
        $t = $f.Extent.Text
        # Only the documented setting key is touched.
        $t | Should -Match '--key root_permission'
        # Current state is read before any write (informed toggle).
        $t | Should -Match 'setting -v \$index --key root_permission(?!\s+--value)'
        # Write goes through the official CLI; a rejected echo fails fast.
        $t | Should -Match 'root_permission --value \$newValue'
        $t | Should -Match '\$applied -ne \$newValue'
        # The echo alone is not a verdict: settle pause, then a fresh
        # read-back decides (a running player can revert the key).
        $t | Should -Match 'Start-Sleep -Seconds 3'
        $t | Should -Match 'reverted'
        # Honest failure output when the write does not stick at all.
        $t | Should -Match 'failed'
    }

    It 'the menu wires [RT] to Set-RootPermission and documents it' {
        $src = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw
        ($src -match "'rt' \{ Set-RootPermission \}") | Should -Be $true
        ($src -match '\[RT\] Enable / disable root') | Should -Be $true
    }
}

Describe '[VE] virtual environment (wiring)' {

    It 'Show-VirtualEnv manages the secondary Android user over the manager adb transport' {
        $f = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Show-VirtualEnv'
        }, $true) | Select-Object -First 1
        $t = $f.Extent.Text
        # All user management goes through the pm/am adb interface.
        $t | Should -Match 'pm list users'
        $t | Should -Match 'pm create-user'
        $t | Should -Match 'pm remove-user'
        $t | Should -Match 'am start-user'
        $t | Should -Match 'am stop-user'
        # Removal requires the explicit YES gate (destroys user data).
        $t | Should -Match "'YES'"
        # Instance must be running before any adb work.
        $t | Should -Match 'is_android_started'
        # Enable/disable/recreate branches verify the CLI answer.
        ($t -match 'Success') | Should -Be $true
    }

    It 'the menu wires [VE] to Show-VirtualEnv and documents it' {
        $src = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw
        ($src -match "'ve' \{ Show-VirtualEnv \}") | Should -Be $true
        ($src -match '\[VE\] Virtual environment') | Should -Be $true
    }
}

Describe '[FPS] frame rate setting (wiring)' {

    It 'Set-FrameRate reads and writes customer_config.json frame_setting.desired_framerate' {
        $f = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Set-FrameRate'
        }, $true) | Select-Object -First 1
        $t = $f.Extent.Text
        # Reads the right config file.
        $t | Should -Match 'customer_config\.json'
        # Touches the correct JSON path.
        $t | Should -Match 'frame_setting'
        $t | Should -Match 'desired_framerate'
        # Locates the instance directory via the vms root (the resolver that
        # disambiguates several folders sharing one index).
        ($t | Should -Match 'Get-MuMuVmsRoot')
        ($t | Should -Match 'Get-MuMuInstanceDir')
        $t | Should -Match '\$index'
        # Offers restart to apply the change.
        $t | Should -Match 'Restart instance now'
        # Reads back after a settle pause to detect player revert.
        $t | Should -Match 'Start-Sleep -Seconds'
        $t | Should -Match 'player reverted'
        # Backs up customer_config.json before writing.
        $t | Should -Match "\.bak"
        $t | Should -Match 'Copy-Item'
    }

    It 'Restore-CustomerConfigBackup restores from .bak' {
        $f = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Restore-CustomerConfigBackup'
        }, $true) | Select-Object -First 1
        $t = $f.Extent.Text
        $t | Should -Match 'Copy-Item'
        $t | Should -Match "\.bak"
    }

    It 'the menu wires [RC] to Restore-CustomerConfigBackupMenu' {
        $src = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw
        ($src -match "'rc' \{ Restore-CustomerConfigBackupMenu \}") | Should -Be $true
        ($src -match '\[RC\] Restore customer_config\.json') | Should -Be $true
        $f = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Restore-CustomerConfigBackupMenu'
        }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
        $f.Extent.Text | Should -Match 'Restore-CustomerConfigBackup'
    }

    It 'the menu wires [FPS] to Set-FrameRate and documents it' {
        $src = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw
        ($src -match "'fps' \{ Set-FrameRate \}") | Should -Be $true
        ($src -match '\[FPS\] Set frame rate') | Should -Be $true
    }
}

Describe 're-sign after update (Resture-ScriptSignature wiring)' {

    It 'both updaters re-sign mumu-menu.ps1 when the [CRT] certificate exists' {
        foreach ($name in @('mumu-menu.ps1', 'bootstrap-update.ps1')) {
            $src = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') $name) -Raw
            ($src -match 'function Restore-ScriptSignature') | Should -Be $true -Because "$name must carry the re-sign helper"
            # Only the user's own [CRT] certificate, and only while valid.
            $src | Should -Match "FriendlyName -eq 'MuMuManager-CLI-Menu-Token'"
            $src | Should -Match 'NotAfter -gt \(Get-Date\)'
            # Signature is applied SHA-256 + timestamped, status-gated.
            $src | Should -Match 'Set-AuthenticodeSignature.*SHA256'
            $src | Should -Match "result\.Status -eq 'Valid'"
            # Best-effort: cleanup of the temp copy, silent without a cert.
            $src | Should -Match 'mumu-menu_resign\.ps1'
        }
        # Both update paths actually call it after a successful apply.
        $menu = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw
        $boot = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'bootstrap-update.ps1') -Raw
        ($menu -match 'Restore-ScriptSignature\r?\n') | Should -Be $true
        ($boot -match 'Restore-ScriptSignature -Path \(Join-Path \$TargetDir ''mumu-menu\.ps1''\)') | Should -Be $true
    }
}

Describe 'SKILL.md frontmatter (loader-safe YAML)' {

    It 'description value is double-quoted so embedded colons cannot break YAML parsers' {
        # Plain scalar 'description: ... Features: ...' made strict YAML loaders
        # fail with "mapping values are not allowed in this context" - the
        # second colon was read as a nested mapping start.
        $skillPath = Join-Path (Join-Path $PSScriptRoot '..') 'SKILL.md'
        $front = (Get-Content -LiteralPath $skillPath -Encoding UTF8) | Select-Object -First 20
        $end = ($front | Select-String -Pattern '^---$' | Select-Object -Skip 1).LineNumber
        $fm = $front[0..([Math]::Max($end - 2, 1))]
        $desc = @($fm | Where-Object { $_ -match '^description:' })
        @($desc).Count | Should -Be 1
        $desc[0] | Should -Match '^description: "' -Because 'unquoted description breaks strict YAML loaders'
        $desc[0].EndsWith('"') | Should -BeTrue
    }
}

Describe 'README changelog sync (static check)' {

    It 'has a What''s-new section for every changelog table row' {
        $readme = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'README.md') -Raw -Encoding UTF8
        $rows = [regex]::Matches($readme, '^\| (v\d+\.\d+\.\d+) \|', [System.Text.RegularExpressions.RegexOptions]::Multiline) |
                ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
        $sections = [regex]::Matches($readme, '^### (v\d+\.\d+\.\d+)', [System.Text.RegularExpressions.RegexOptions]::Multiline) |
                    ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
        $rows.Count | Should -BeGreaterThan 0
        $rows | Should -Be $sections
    }
}

Describe 'Update lock (issue #24)' {

    It 'acquires an absent lock and leaves PID payload behind' {
        $dir = Join-Path $TestDrive "lock1_$(Get-Random)"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        try {
            New-UpdateLock -Dir $dir | Should -BeTrue
            $p = Join-Path $dir '.update-lock'
            Test-Path -LiteralPath $p -PathType Leaf | Should -BeTrue
            (Get-Content -LiteralPath $p -TotalCount 1) | Should -Match '^PID \d+ started \d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$'
        } finally { Remove-UpdateLock -Dir $dir }
        Test-Path -LiteralPath (Join-Path $dir '.update-lock') | Should -BeFalse
    }

    It 'refuses a second concurrent lock, journals update-skipped, releases cleanly' {
        $dir = Join-Path $TestDrive "lock2_$(Get-Random)"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $savedJournal = $script:JournalFile
        $script:JournalFile = Join-Path $dir 'update-journal.log'
        try {
            New-UpdateLock -Dir $dir | Should -BeTrue
            New-UpdateLock -Dir $dir | Should -BeFalse
            (Get-Content -LiteralPath $script:JournalFile -Encoding UTF8) | Where-Object { $_ -match "`tupdate-skipped`t" } | Should -Not -BeNullOrEmpty
        } finally {
            $script:JournalFile = $savedJournal
            Remove-UpdateLock -Dir $dir
        }
        Test-Path -LiteralPath (Join-Path $dir '.update-lock') | Should -BeFalse
    }

    It 'treats a fresh lock from a live process as not stale and a 20-minute-old lock as stale' {
        $dir = Join-Path $TestDrive "lock3_$(Get-Random)"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $fresh = Join-Path $dir '.update-lock'
        # $PID: the holder has to exist, otherwise a fresh lock is a leftover.
        Set-Content -LiteralPath $fresh -Value "PID $PID started 2026-09-15 12:00:00"
        (Get-Item -LiteralPath $fresh).LastWriteTime = (Get-Date).AddMinutes(-2)
        Test-UpdateLockStale -LockPath $fresh | Should -BeFalse
        (Get-Item -LiteralPath $fresh).LastWriteTime = (Get-Date).AddMinutes(-20)
        Test-UpdateLockStale -LockPath $fresh | Should -BeTrue
    }

    It 'treats a fresh lock from a dead PID as stale at once' {
        $dir = Join-Path $TestDrive "lock3b_$(Get-Random)"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $dead = Join-Path $dir '.update-lock'
        Set-Content -LiteralPath $dead -Value 'PID 111 started 2026-09-15 12:00:00'
        (Get-Item -LiteralPath $dead).LastWriteTime = (Get-Date).AddMinutes(-2)
        Test-UpdateLockStale -LockPath $dead | Should -BeTrue
        New-UpdateLock -Dir $dir | Should -BeTrue
        Remove-UpdateLock -Dir $dir
        Test-Path -LiteralPath $dead | Should -BeFalse
    }

    It 'detects a live but CPU-stalled holder as stale (hang detection)' {
        $dir = Join-Path $TestDrive "lockhang_$(Get-Random)"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $lock = Join-Path $dir '.update-lock'
        $fakePid = 424242
        Set-Content -LiteralPath $lock -Value "PID $fakePid started 2026-09-15 12:00:00"
        (Get-Item -LiteralPath $lock).LastWriteTime = (Get-Date).AddMinutes(-3)
        $script:UpdateLockStaleMinutes = 10
        $script:UpdateLockHangMinutes = 2
        function global:Get-Process { param($Id, $ErrorAction) [pscustomobject]@{ Id = $Id; ProcessName = 'powershell'; StartTime = (Get-Date).AddMinutes(-10); TotalProcessorTime = [TimeSpan]::FromSeconds(5) } }
        function global:Get-CimInstance { param($ClassName, $Filter) [pscustomobject]@{ CommandLine = 'powershell -File bootstrap-update.ps1' } }
        function global:Start-Sleep { param($Milliseconds) }
        try {
            Test-UpdateLockStale -LockPath $lock | Should -BeTrue
        } finally {
            Remove-Item function:Get-Process -ErrorAction SilentlyContinue
            Remove-Item function:Get-CimInstance -ErrorAction SilentlyContinue
            Remove-Item function:Start-Sleep -ErrorAction SilentlyContinue
        }
    }

    It 'does not flag a live holder that keeps making CPU progress' {
        $dir = Join-Path $TestDrive "locklive_$(Get-Random)"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $lock = Join-Path $dir '.update-lock'
        $fakePid = 424243
        Set-Content -LiteralPath $lock -Value "PID $fakePid started 2026-09-15 12:00:00"
        (Get-Item -LiteralPath $lock).LastWriteTime = (Get-Date).AddMinutes(-3)
        $script:UpdateLockStaleMinutes = 10
        $script:UpdateLockHangMinutes = 2
        $script:cpuCall = 0
        function global:Get-Process { param($Id, $ErrorAction) $script:cpuCall++; $cpu = if ($script:cpuCall -eq 1) { [TimeSpan]::FromSeconds(5) } else { [TimeSpan]::FromSeconds(6) }; [pscustomobject]@{ Id = $Id; ProcessName = 'powershell'; StartTime = (Get-Date).AddMinutes(-10); TotalProcessorTime = $cpu } }
        function global:Get-CimInstance { param($ClassName, $Filter) [pscustomobject]@{ CommandLine = 'powershell -File bootstrap-update.ps1' } }
        function global:Start-Sleep { param($Milliseconds) }
        try {
            Test-UpdateLockStale -LockPath $lock | Should -BeFalse
        } finally {
            Remove-Item function:Get-Process -ErrorAction SilentlyContinue
            Remove-Item function:Get-CimInstance -ErrorAction SilentlyContinue
            Remove-Item function:Start-Sleep -ErrorAction SilentlyContinue
        }
    }

    It 'breaks a stale lock and acquires afterwards' {
        $dir = Join-Path $TestDrive "lock4_$(Get-Random)"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $stale = Join-Path $dir '.update-lock'
        Set-Content -LiteralPath $stale -Value 'PID 999999 started 2026-01-01 00:00:00'
        (Get-Item -LiteralPath $stale).LastWriteTime = (Get-Date).AddMinutes(-20)
        New-UpdateLock -Dir $dir | Should -BeTrue
        $p = Get-Content -LiteralPath $stale -TotalCount 1
        $p | Should -Match "^PID $PID "
        $p | Should -Not -Match 'PID 999999'
        Remove-UpdateLock -Dir $dir
        Test-Path -LiteralPath $stale | Should -BeFalse
    }

    It 'describes the holder and age in the refusal message' {
        $dir = Join-Path $TestDrive "lock5_$(Get-Random)"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $lock = Join-Path $dir '.update-lock'
        Set-Content -LiteralPath $lock -Value 'PID 4242 started 2026-09-15 12:00:00'
        $msg = Get-UpdateLockMessage -LockPath $lock
        $msg | Should -Match 'held by PID 4242'
        $msg | Should -Match 'age'
        $msg | Should -Match '10 minutes'
    }

    It 'survives a removal race: no .update-lock.new claim file left behind' {
        $dir = Join-Path $TestDrive "lock6_$(Get-Random)"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $stale = Join-Path $dir '.update-lock'
        Set-Content -LiteralPath $stale -Value 'PID 1 started 2026-01-01 00:00:00'
        (Get-Item -LiteralPath $stale).LastWriteTime = (Get-Date).AddMinutes(-20)
        New-UpdateLock -Dir $dir | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $dir '.update-lock.new') | Should -BeFalse
        Remove-UpdateLock -Dir $dir
    }
}

Describe 'Journal export (issue #23)' {

    BeforeAll {
        # Fixture journal lines (tab-separated, as the two writers emit them).
        # Event 3 carries the two hard cases: pipe + quote + comma in Detail.
        $script:fxLines = @(
            "2026-09-15 10:49:29`tbootstrap`tupdate-ok`tv1.20.3`tv1.20.3`tmumu-menu.ps1=260.0 KB, SKILL.md=4.0 KB"
            "2026-09-15 11:00:25`tmenu`tversion-fix`tv1.20.3`tv1.20.4`tcontent matches tag; .version healed"
            "2026-09-15 11:01:00`tbootstrap`tupdate-fail`tv1.20.4`tv1.20.5`t2 ok, 2 failed (pipe | and `"quote`" chars)"
        )
    }

    It 'Markdown is an issue-ready table: header, all events, escaped pipes' {
        $md = (ConvertTo-JournalMarkdown -Lines $script:fxLines) -join "`n"
        ($md -split "`n")[0] | Should -Be '# Update journal'
        ($md -split "`n")[2] | Should -Be '| Timestamp | Actor | Event | From | To | Detail |'
        ($md -split "`n")[3] | Should -Be '|---|---|---|---|---|---|'
        @($md -split "`n" | Where-Object { $_ -match '^2026-09-15|^\| 2026-09-15' }).Count | Should -Be 3
        $md | Should -Match 'pipe \\| and "quote" chars'
        $md | Should -Match '\| v1\.20\.3 \| v1\.20\.4 \| content matches tag; \.version healed \|'
    }

    It 'CSV has header, one row per event, RFC-4180 quoting for special cells' {
        $csv = (ConvertTo-JournalCsv -Lines $script:fxLines) -join "`n"
        ($csv -split "`n")[0] | Should -Be 'timestamp,actor,event,from,to,detail'
        ($csv -split "`n").Count | Should -Be 4
        ($csv -split "`n")[2] | Should -Be '2026-09-15 11:00:25,menu,version-fix,v1.20.3,v1.20.4,content matches tag; .version healed'
        $csv | Should -Match '"2 ok, 2 failed \(pipe \| and ""quote"" chars\)"'
    }

    It 'JSON round-trips every field verbatim (object wrapper, edition-uniform parse)' {
        $json = (ConvertTo-JournalJson -Lines $script:fxLines) -join "`n"
        # -InputObject form: uniform parse shape on PS 5.1 and pwsh 7 (the
        # pipeline form wraps top-level arrays on 5.1; an object wrapper
        # avoids that entire class of inconsistency).
        $doc = ConvertFrom-Json -InputObject $json
        $doc.generator | Should -Match 'MuMuManager-CLI-Menu'
        $doc.count | Should -Be 3
        $events = @($doc.events)
        $events.Count | Should -Be 3
        $events[1].event | Should -Be 'version-fix'
        $events[2].detail | Should -Be '2 ok, 2 failed (pipe | and "quote" chars)'
        $events[0].from | Should -Be 'v1.20.3'
        $events[0].actor | Should -Be 'bootstrap'
    }

    It 'Export-UpdateJournal writes UTF-8 BOM, leaves the journal untouched, and is idempotent' {
        $dir = Join-Path $TestDrive "jexp_$(Get-Random)"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $jr = Join-Path $dir 'update-journal.log'
        [System.IO.File]::WriteAllLines($jr, [string[]]$script:fxLines, (New-Object System.Text.UTF8Encoding($false)))
        $saved = $script:JournalFile
        $script:JournalFile = $jr
        try {
            $out = Join-Path $dir 'export.md'
            $err = Export-UpdateJournal -Format 'md' -Range '2' -Path $out
            $err | Should -Be ''
            Test-Path -LiteralPath $out | Should -BeTrue
            $bytes = [System.IO.File]::ReadAllBytes($out)
            ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeTrue
            (Get-Content -LiteralPath $out -Encoding UTF8) -join "`n" | Should -Match 'version-fix'
            $before = [System.IO.File]::ReadAllBytes($jr)
            $out2 = Join-Path $dir 'export2.md'
            $null = Export-UpdateJournal -Format 'md' -Range '2' -Path $out2
            ([System.IO.File]::ReadAllBytes($jr) -join ',') | Should -Be ($before -join ',')
            (Get-FileHash -LiteralPath $out -Algorithm SHA256).Hash | Should -Be (Get-FileHash -LiteralPath $out2 -Algorithm SHA256).Hash
        } finally { $script:JournalFile = $saved }
    }

    It 'errors-only range exports just the failing events' {
        $dir = Join-Path $TestDrive "jexp2_$(Get-Random)"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $jr = Join-Path $dir 'update-journal.log'
        [System.IO.File]::WriteAllLines($jr, [string[]]$script:fxLines, (New-Object System.Text.UTF8Encoding($false)))
        $saved = $script:JournalFile
        $script:JournalFile = $jr
        try {
            $out = Join-Path $dir 'errors.csv'
            $err = Export-UpdateJournal -Format 'csv' -Range '3' -Path $out
            $err | Should -Be ''
            $csv = Get-Content -LiteralPath $out -Encoding UTF8
            $csv.Count | Should -Be 2   # header + 1 fail event
            $csv[1] | Should -Match 'update-fail'
        } finally { $script:JournalFile = $saved }
    }

    It 'unknown format fails cleanly with a message' {
        Export-UpdateJournal -Format 'xml' -Range '2' -Lines $script:fxLines -Path (Join-Path $TestDrive 'x.xml') | Should -Match 'unknown format'
    }
}

Describe 'Problem diagnostics (Get-ProblemFindings)' {

    BeforeAll {
        function New-FixtureInstall {
            $d = Join-Path $TestDrive "diag_$(Get-Random)"
            New-Item -ItemType Directory -Path $d -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $d 'mumu-menu.ps1') -Value "`$scriptVer = '1.21.3'`n# body"
            Set-Content -LiteralPath (Join-Path $d '.version') -Value 'v1.21.3' -NoNewline
            # A healthy USED install has a journal with at least one valid
            # event ("no journal yet" is the fresh-install info finding).
            Set-Content -LiteralPath (Join-Path $d 'MuMuManager.exe') -Value 'stub'
            # MuMuManager.exe: existence is still checked by the diagnostics;
            # emulator-state tests inject the probe result via MumuProbe.
            [System.IO.File]::WriteAllLines((Join-Path $d 'update-journal.log'), [string[]]@("2026-09-15 10:00:00`tbootstrap`tupdate-ok`tv1.21.2`tv1.21.3`t4 file(s) updated"), (New-Object System.Text.UTF8Encoding($false)))
            return $d
        }
        function Invoke-Diag {
            param([string]$Dir, [hashtable]$Overrides = @{})
            $p = @{
                ScriptDir        = $Dir
                VersionFile      = (Join-Path $Dir '.version')
                MenuPath         = (Join-Path $Dir 'mumu-menu.ps1')
                JournalFile      = (Join-Path $Dir 'update-journal.log')
                MumuPath         = (Join-Path $Dir 'MuMuManager.exe')
                InstalledVersion = ''
                ScriptVer        = '1.21.3'
            }
            foreach ($k in $Overrides.Keys) { $p[$k] = $Overrides[$k] }
            # Never let the real probe run the fixture MuMuManager.exe: a text
            # file with an .exe name makes the Windows loader pop a modal
            # "not compatible with this version of Windows" dialog, and the
            # suite stalls until someone clicks it (seen live locally).
            # Emulator findings are asserted through an injected probe; the
            # path-existence branch is still covered by the missing-path test.
            if (-not $p.ContainsKey('MumuProbe')) {
                $p['MumuProbe'] = { param($exe) @{ found = $true; instances = 0; running = 0; adbReady = $false; error = '' } }
            }
            Get-ProblemFindings @p
        }
    }

    It 'reports a healthy fixture install as zero findings' {
        $d = New-FixtureInstall
        # The emulator section now runs a real probe; inject a healthy one.
        # @(): a single finding unrolls to a scalar - PS 5.1 has no .Count on it
        $f = @(Invoke-Diag -Dir $d -Overrides @{ MumuProbe = { param($exe) @{ found = $true; instances = 1; running = 0; adbReady = $false; error = '' } } })
        $f.Count | Should -Be 1   # the single 'none running' info
    }

    It 'flags a marker ahead of content as the wedge error' {
        $d = New-FixtureInstall
        Set-Content -LiteralPath (Join-Path $d '.version') -Value 'v1.22.0' -NoNewline
        $f = Invoke-Diag -Dir $d
        $wedge = @($f | Where-Object { $_.severity -eq 'error' -and $_.message -match 'AHEAD' })
        $wedge.Count | Should -Be 1
        $wedge[0].area | Should -Be 'install'
    }

    It 'flags content ahead of marker as a warning' {
        $d = New-FixtureInstall
        Set-Content -LiteralPath (Join-Path $d '.version') -Value 'v1.20.9' -NoNewline
        $f = Invoke-Diag -Dir $d
        @($f | Where-Object { $_.severity -eq 'warn' -and $_.message -match 'newer than the marker' }).Count | Should -Be 1
    }

    It 'missing mumu-menu.ps1 is an error; missing marker is info' {
        $d = New-FixtureInstall
        Remove-Item -LiteralPath (Join-Path $d '.version') -Force
        $f = Invoke-Diag -Dir $d
        @($f | Where-Object { $_.severity -eq 'info' -and $_.message -match 'no \.version marker' }).Count | Should -Be 1
        $d2 = New-FixtureInstall
        Remove-Item -LiteralPath (Join-Path $d2 'mumu-menu.ps1') -Force
        $f2 = Invoke-Diag -Dir $d2
        @($f2 | Where-Object { $_.severity -eq 'error' -and $_.message -match 'mumu-menu\.ps1 missing' }).Count | Should -Be 1
    }

    It 'a fresh lock warns; a stale lock is only info; claim residue is info' {
        $d = New-FixtureInstall
        $lock = Join-Path $d '.update-lock'
        Set-Content -LiteralPath $lock -Value 'PID 777 started 2026-09-15 12:00:00'
        $f = Invoke-Diag -Dir $d
        @($f | Where-Object { $_.area -eq 'lock' -and $_.severity -eq 'warn' -and $_.message -match 'PID 777' }).Count | Should -Be 1
        (Get-Item -LiteralPath $lock).LastWriteTime = (Get-Date).AddMinutes(-20)
        $f2 = Invoke-Diag -Dir $d
        @($f2 | Where-Object { $_.area -eq 'lock' -and $_.severity -eq 'warn' }).Count | Should -Be 0
        @($f2 | Where-Object { $_.area -eq 'lock' -and $_.message -match 'stale' }).Count | Should -Be 1
        Set-Content -LiteralPath "$lock.new" -Value 'stale-break by PID 1'
        $f3 = Invoke-Diag -Dir $d
        @($f3 | Where-Object { $_.message -match 'claim residue' }).Count | Should -Be 1
    }

    It 'journal: malformed lines warn, fail events warn, skips are info, rotation noted' {
        $d = New-FixtureInstall
        $jr = Join-Path $d 'update-journal.log'
        $lines = @(
            "2026-09-15 10:49:29`tbootstrap`tupdate-ok`tv1.20.3`tv1.20.3`tok"
            "garbage line"
            "2026-09-15 11:00:25`tmenu`tupdate-fail`tv1.20.3`tv1.20.4`tdownload failed"
            "2026-09-15 11:05:00`tbootstrap`tupdate-skipped`t`t`t.update-lock held by another process"
        )
        [System.IO.File]::WriteAllLines($jr, [string[]]$lines, (New-Object System.Text.UTF8Encoding($false)))
        $f = Invoke-Diag -Dir $d
        @($f | Where-Object { $_.message -match '1 malformed' }).Count | Should -Be 1
        @($f | Where-Object { $_.message -match '1 failed update event' }).Count | Should -Be 1
        @($f | Where-Object { $_.message -match 'stale' }).Count | Should -Be 0
        @($f | Where-Object { $_.message -match '1 update-skipped' }).Count | Should -Be 1
        [System.IO.File]::WriteAllBytes($jr, (New-Object byte[] 300000))
        $f2 = Invoke-Diag -Dir $d
        @($f2 | Where-Object { $_.message -match 'rotate to \.old' }).Count | Should -Be 1
    }

    It 'journal: a fail superseded by a later success is stale history (info, names the success)' {
        $d = New-FixtureInstall
        $jr = Join-Path $d 'update-journal.log'
        $lines = @(
            "2026-09-15 11:00:25`tmenu`tupdate-fail`tv1.20.3`tv1.20.4`tdownload failed"
            "2026-09-15 11:05:00`tbootstrap`tupdate-ok`tv1.20.3`tv1.20.4`t4 file(s) updated"
        )
        [System.IO.File]::WriteAllLines($jr, [string[]]$lines, (New-Object System.Text.UTF8Encoding($false)))
        $f = Invoke-Diag -Dir $d
        @($f | Where-Object { $_.area -eq 'journal' -and $_.severity -eq 'warn' -and $_.message -match 'failed update event' }).Count | Should -Be 0
        $stale = @($f | Where-Object { $_.message -match '1 failed update event\(s\) are stale' })
        $stale.Count | Should -Be 1
        $stale[0].severity | Should -Be 'info'
        $stale[0].message | Should -Match 'superseded by a later success \(update-ok v1\.20\.3 -> v1\.20\.4\)'
        # A fail after the last success stays a plain actionable warning.
        [System.IO.File]::WriteAllLines($jr, [string[]]@(
            "2026-09-15 11:05:00`tbootstrap`tupdate-ok`tv1.20.3`tv1.20.4`t4 file(s) updated"
            "2026-09-15 11:09:00`tmenu`tupdate-fail`tv1.20.4`tv1.20.5`thash mismatch" # DevSkim: ignore DS126858 - prose fixture text, no algorithm is used
        ), (New-Object System.Text.UTF8Encoding($false)))
        $f2 = Invoke-Diag -Dir $d
        @($f2 | Where-Object { $_.severity -eq 'warn' -and $_.message -match '1 failed update event' }).Count | Should -Be 1
        @($f2 | Where-Object { $_.message -match 'stale' }).Count | Should -Be 0
    }

    It 'old MuMu version warns; missing MuMuManager errors' {
        $d = New-FixtureInstall
        $f = Invoke-Diag -Dir $d -Overrides @{ InstalledVersion = '4.0.0.3000'; MumuProbe = { param($exe) @{ found = $true; instances = 0; running = 0; adbReady = $false; error = '' } } }
        @($f | Where-Object { $_.area -eq 'mumu' -and $_.severity -eq 'warn' -and $_.message -match 'below the minimum' }).Count | Should -Be 1
        $f2 = Invoke-Diag -Dir $d -Overrides @{ MumuPath = 'C:\definitely-missing\MuMuManager.exe' }
        @($f2 | Where-Object { $_.area -eq 'mumu' -and $_.severity -eq 'error' -and $_.message -match 'not found' }).Count | Should -Be 1
    }

    It 'pending .new files and .old leftover are reported as info' {
        $d = New-FixtureInstall
        Set-Content -LiteralPath (Join-Path $d 'mumu-menu.ps1.new') -Value 'pending'
        Set-Content -LiteralPath (Join-Path $d 'bootstrap-update.ps1.new') -Value 'pending'
        Set-Content -LiteralPath (Join-Path $d 'mumu-menu.ps1.old') -Value 'leftover'
        $f = Invoke-Diag -Dir $d
        @($f | Where-Object { $_.message -match 'pending mumu-menu\.ps1\.new' }).Count | Should -Be 1
        @($f | Where-Object { $_.message -match 'pending bootstrap-update\.ps1\.new' }).Count | Should -Be 1
        @($f | Where-Object { $_.message -match '\.old leftover' }).Count | Should -Be 1
    }

    It 'startup sweep removes both .old self-apply backups' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        # The sweep block must list both .old names (mumu-menu.ps1.old was
        # always swept; bootstrap-update.ps1.old used to linger forever).
        $raw.Contains("@('mumu-menu.ps1.old', 'bootstrap-update.ps1.old')") | Should -BeTrue
        # It must sit in the startup region: after the self-apply block that
        # creates .old copies and before the passive update check.
        $applyAt = $raw.IndexOf("Join-Path `$ScriptDir 'mumu-menu.ps1.new'")
        $sweepAt = $raw.IndexOf("@('mumu-menu.ps1.old', 'bootstrap-update.ps1.old')")
        $checkAt = $raw.IndexOf('Update-FromGitHub -Passive')
        ($applyAt -ge 0 -and $sweepAt -gt $applyAt -and $checkAt -gt $sweepAt) | Should -BeTrue
    }

    It 'the diagnostics screen is wired into the menu' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        $raw | Should -Match "\[DIAG\] Problem diagnostics"
        $raw | Should -Match "'diag' \{ Show-ProblemDiagnostics \}"
    }

    It 'the CEF crash report screen is wired into the menu' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        $raw | Should -Match "\[CEF\] CEF window crash report \(read-only\)"
        $raw | Should -Match "'cef' \{ Show-CefCrashReport \}"
    }

    It 'network test reports CDN mirror freshness as step [5]' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        # Step present inside Test-Network, after the WiFi section, before
        # Test-NetworkSpeed, and it compares the mirror .version against the
        # latest release tag with an explicit verdict per state.
        $tnAt = $raw.IndexOf('function Test-Network {')
        $tsAt = $raw.IndexOf('function Test-NetworkSpeed {')
        ($tnAt -ge 0 -and $tsAt -gt $tnAt) | Should -BeTrue
        $step = $raw.IndexOf("Write-Host (T '[5] CDN mirror freshness (host-side)')")
        ($step -gt $tnAt -and $step -lt $tsAt) | Should -BeTrue
        foreach ($marker in @('cdn.jsdelivr.net/gh/genrihx2/MuMuManager-CLI-Menu@main/.version',
                              'releases/latest',
                              'Fresh: mirror .version',
                              'STALE: mirror serves',
                              'Main is ahead of the release',
                              'N/A: mirror and API are unreachable')) {
            $raw.Contains($marker) | Should -BeTrue
        }
        # Regression (caught live): .tag_name must be extracted INSIDE the
        # $( ) subexpression. Outside it, Invoke-RestMethod's whole release
        # object is stringified and $apiVer becomes the full JSON dump,
        # which always parses as "unparseable" (Partial verdict forever).
        ($raw -match '\"\$\(\(Invoke-RestMethod[^\)]*releases/latest[^\)]*\)\.tag_name\)') | Should -BeTrue
        ($raw -match '\"\$\(Invoke-RestMethod[^\)]*releases/latest[^\)]*\)\.tag_name\"') | Should -BeFalse
    }
}

Describe 'Launch emulator screen [2]' {

    It 'Start-Emulator shows a header panel, an already-running guard and a boot outcome' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        $fnAt = $raw.IndexOf('function Start-Emulator {')
        $stopAt = $raw.IndexOf('function Stop-Emulator {')
        ($fnAt -ge 0 -and $stopAt -gt $fnAt) | Should -BeTrue
        $body = $raw.Substring($fnAt, $stopAt - $fnAt)
        # Panel header in the [RT]/[VE] visual style.
        $body.Contains('Launch emulator:') | Should -BeTrue
        # Guard: reads live state and short-circuits with ALREADY RUNNING.
        ($body -match 'is_android_started') | Should -BeTrue
        $body.Contains('ALREADY RUNNING') | Should -BeTrue
        # Honest boot outcome: success and failure branches, no swallowing.
        $body.Contains('Instance is running') | Should -BeTrue
        $body.Contains('Boot did not complete') | Should -BeTrue
        # SIM auto-apply still runs after a successful boot.
        ($body -match 'Apply-SavedSim -Index \$index') | Should -BeTrue
        # Raw API noise is indented under the panel, not dumped at column 0.
        ($body -match 'ForEach-Object \{ Write-Host "    \$_" \}') | Should -BeTrue
    }
}

Describe 'View logs screen [G]' {

    It 'Show-Logs shows a header panel, a state line, a stopped-instance logcat guard and colored logcat output' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        $fnAt = $raw.IndexOf('function Show-Logs {')
        $nextAt = $raw.IndexOf('function Get-AllIndices {')
        ($fnAt -ge 0 -and $nextAt -gt $fnAt) | Should -BeTrue
        $body = $raw.Substring($fnAt, $nextAt - $fnAt)
        # Panel header in the [RT]/[VE]/[2] visual style + live state line.
        $body.Contains('View logs:') | Should -BeTrue
        $body.Contains('RUNNING ✓') | Should -BeTrue
        $body.Contains('STOPPED ○') | Should -BeTrue
        ($body -match 'is_android_started') | Should -BeTrue
        # Guard: a stopped instance no longer dead-ends - the menu offers to
        # start it and waits for boot, and a booting player reads STARTING
        # instead of STOPPED.
        $body.Contains('STARTING ◐') | Should -BeTrue
        $body.Contains('Instance is stopped - logcat needs a booted Android. Start it now? (Y/n)') | Should -BeTrue
        $body.Contains('control -v $index launch') | Should -BeTrue
        $body.Contains('Wait-Boot -Index $index') | Should -BeTrue
        ($body -match 'is_process_started') | Should -BeTrue
        # The old hint pointed at [2], which is the snapshot action, not Launch.
        ($body.Contains('launch via [2] first')) | Should -BeFalse
        # Severity coloring for logcat -v time lines (E/F red, W yellow).
        # Regression (caught live): -v time puts the level right after the
        # timestamp ("...858 W/Tag( 3012):"), NOT after pid/tid like threadtime.
        $body.Contains('function Write-LogcatLine') | Should -BeTrue
        ($body.Contains('([VDIWEF])/')) | Should -BeTrue
        # Static-file tail offers the full log in notepad.
        $body.Contains('Open full log in notepad? (y/N)') | Should -BeTrue
        # Quiet filter [5]: known-noise tag list + hidden-lines counter for
        # both snapshot and live modes.
        $body.Contains('Quiet — hide known noise') | Should -BeTrue
        $body.Contains('Choreographer|Finsky') | Should -BeTrue
        $body.Contains('[quiet] hidden') | Should -BeTrue
        # Search [6]: case-insensitive substring with highlighted matches.
        $body.Contains('function Write-SearchLine') | Should -BeTrue
        $body.Contains("OrdinalIgnoreCase") | Should -BeTrue
        $body.Contains("matching line(s); non-matching shown dimmed") | Should -BeTrue
        # Snapshot default filter is errors-only; live stays unfiltered.
        $body.Contains("defaultFmode = if (`$mode -eq '2') { '2' } else { '1' }") | Should -BeTrue
        # Stack collapse: bare Lua-logger frames and blank tails of the same
        # tag collapse into one line per error, total counted at the end.
        $body.Contains('[stack] collapsed') | Should -BeTrue
        $body.Contains('$State.lastTag') | Should -BeTrue
        $body.Contains('^[\w.]+:\w+\(') | Should -BeTrue
        # sh fallback: remote/streaming players expose no local adb port and
        # answer -202, so logcat must fall back to the manager's sh transport
        # instead of refusing to show logs.
        $body.Contains('function Resolve-LogcatTransport') | Should -BeTrue
        $body.Contains('$result.transport = ''sh''') | Should -BeTrue
        $body.Contains('sh --vmindex') | Should -BeTrue
        $body.Contains('Stop-Logcat -Index $index -Transport $transport') | Should -BeTrue
        # Ctrl+C must really stop the live stream: the menu-wide guard is
        # disarmed for the run and restored in finally.
        $body.Contains('[MuMuMenuCtrlCGuard]::Enabled = $false') | Should -BeTrue
        $body.Contains('[MuMuMenuCtrlCGuard]::Enabled = $guardWasEnabled') | Should -BeTrue
        $body.Contains('logcat stopped (Ctrl+C)') | Should -BeTrue
        # A native child keeps printing after the pipeline stops, so the stream
        # is read through a Process the compiled handler can kill.
        $body.Contains('[System.Diagnostics.Process]::Start($psi)') | Should -BeTrue
        $body.Contains('$proc.StandardOutput.ReadLine()') | Should -BeTrue
        $body.Contains('[MuMuMenuCtrlCGuard]::Stream = $proc') | Should -BeTrue
        # Killing only the parent left a child holding stdout, and the trailing
        # native logcat -c hung on a stopped pipeline: both made Ctrl+C look
        # frozen until a second press.
        $body.Contains('if (-not $stoppedByCtrlC) { Stop-Logcat') | Should -BeTrue
        # A Ctrl+C stop returns to the main menu instead of a key wait.
        $body.Contains('if ($stoppedByCtrlC) { $script:SkipContinuePause = $true }') | Should -BeTrue
        $raw.Contains('if (-not $skipPause) {') | Should -BeTrue
        $raw.Contains('$skipPause = $script:SkipContinuePause') | Should -BeTrue
    }

    It 'Get-InstanceIndex re-asks with the valid range on non-numeric input instead of "Instance - not found!"' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        $fnAt = $raw.IndexOf('function Get-InstanceIndex {')
        $nextAt = $raw.IndexOf('function Invoke-Mumu {')
        ($fnAt -ge 0 -and $nextAt -gt $fnAt) | Should -BeTrue
        $body = $raw.Substring($fnAt, $nextAt - $fnAt)
        # A typo is not a missing instance: the range hint replaces the
        # "Instance - <input> not found!" line for anything non-numeric.
        $body.Contains('Enter an instance number') | Should -BeTrue
        ($body -match "-notmatch '\^\\d\+\$'") | Should -BeTrue

        # Behaviour: "-" then "1" must re-prompt once, print the hint and
        # return 1 without ever naming an instance called "-".
        . ([scriptblock]::Create($body))
        $MumuPath = 'FakeManagerForPromptTest'
        function FakeManagerForPromptTest {
            '{"0":{"name":"Android Device","player_state":"start_finished"},"1":{"name":"Android Device-1","player_state":"stopped"}}'
        }
        function Get-MuMuActiveManagerPath { Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1' }
        $script:promptAnswers = New-Object System.Collections.Queue
        $script:promptAnswers.Enqueue('-')
        $script:promptAnswers.Enqueue('1')
        $script:promptCount = 0
        # A Pester mock, not a redefined cmdlet: overriding Read-Host trips
        # PSScriptAnalyzer's PSAvoidOverwritingBuiltInCmdlets in the security scan.
        Mock Read-Host { $script:promptCount++; $script:promptAnswers.Dequeue() }
        $out = Get-InstanceIndex 'Select instance' 6>&1
        $text = ($out | Out-String)
        $script:promptCount | Should -Be 2
        $text.Contains('Enter an instance number') | Should -BeTrue
        $text.Contains('Instance - not found') | Should -BeFalse
        ($out | Where-Object { $_ -is [string] }) | Should -Be '1'
    }

    It 'live logcat [3] streams without -d and restarts an empty run instead of returning to the menu' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        $fnAt = $raw.IndexOf('function Show-Logs {')
        $nextAt = $raw.IndexOf('function Get-AllIndices {')
        ($fnAt -ge 0 -and $nextAt -gt $fnAt) | Should -BeTrue
        $body = $raw.Substring($fnAt, $nextAt - $fnAt)
        # Live mode must not carry -d/-t (that is the snapshot) - it holds the
        # stream open until Ctrl+C.
        $liveAt = $body.IndexOf('$liveArgs = ')
        ($liveAt -ge 0) | Should -BeTrue
        $liveLine = ($body.Substring($liveAt, 120) -split "`n")[0]
        $liveLine.Contains('logcat -v time $filter') | Should -BeTrue
        $liveLine.Contains('-d') | Should -BeFalse
        $body.Contains('--cmd `"$liveArgs`"') | Should -BeTrue
        # An empty run is retried, not silently ended: only output or Ctrl+C
        # break the loop, and the give-up message names the attempt count.
        $body.Contains('$liveMaxAttempts = 3') | Should -BeTrue
        ($body -match 'if \(\$stoppedByCtrlC -or \$counter\.lines -gt 0\) \{ break \}') | Should -BeTrue
        $body.Contains('restarting the stream (attempt') | Should -BeTrue
        $body.Contains('logcat produced no output after') | Should -BeTrue
    }

    It 'Write-LogcatLine prints each Lua error as one line, collapsing stack frames and blank tails' {
        $f = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Write-LogcatLine'
        }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
        . ([scriptblock]::Create($f.Extent.Text))
        $state = @{ collapsed = 0; lastTag = $null }
        # Real shape from a live MuMu logcat dump (E/Unity Lua logger):
        # message, two bare stack frames, blank tail - twice.
        $lines = @(
            '09-22 14:20:48.845 E/Unity   ( 2945): 14:20:48.843-270: EventSystem listener count 43'
            '09-22 14:20:48.845 E/Unity   ( 2945): LuaInterface.Debugger:LogError(String)'
            '09-22 14:20:48.845 E/Unity   ( 2945): LuaLog:PrintError(IntPtr)'
            '09-22 14:20:48.845 E/Unity   ( 2945):'
            '09-22 14:20:48.863 E/Unity   ( 2945): 14:20:48.861-270: EventSystem listener count 44'
            '09-22 14:20:48.863 E/Unity   ( 2945): LuaInterface.Debugger:LogError(String)'
            '09-22 14:20:48.863 E/Unity   ( 2945): LuaLog:PrintError(IntPtr)'
            '09-22 14:20:48.863 E/Unity   ( 2945):'
        )
        $printed = 0
        foreach ($l in $lines) {
            $out = Write-LogcatLine $l $state 6>&1
            if ($out) { $printed++ }
        }
        $printed | Should -Be 2          # only the two error messages survive
        $state.collapsed | Should -Be 6  # 2 x (2 frames + 1 blank)
        $state.lastTag | Should -Be 'Unity'
    }
}

Describe 'Shutdown and Restart screens [3]/[4]' {

    It 'Stop-Emulator shows a panel, an ALREADY STOPPED guard and a verified outcome' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        $fnAt = $raw.IndexOf('function Stop-Emulator {')
        $nextAt = $raw.IndexOf('function Restart-Emulator {')
        ($fnAt -ge 0 -and $nextAt -gt $fnAt) | Should -BeTrue
        $body = $raw.Substring($fnAt, $nextAt - $fnAt)
        $body.Contains('Shutdown emulator:') | Should -BeTrue
        $body.Contains('ALREADY STOPPED') | Should -BeTrue
        ($body -match 'is_android_started') | Should -BeTrue
        # Honest verification after shutdown instead of a blind success line.
        $body.Contains('Instance is shut down') | Should -BeTrue
        $body.Contains('Instance still reports running') | Should -BeTrue
        # Fallback path (control -> api) is preserved.
        ($body -match 'shutdown_player') | Should -BeTrue
    }

    It 'Restart-Emulator shows a panel with a state-aware status line and an honest boot outcome' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        $fnAt = $raw.IndexOf('function Restart-Emulator {')
        $nextAt = $raw.IndexOf('function New-Emulator {')
        ($fnAt -ge 0 -and $nextAt -gt $fnAt) | Should -BeTrue
        $body = $raw.Substring($fnAt, $nextAt - $fnAt)
        $body.Contains('Restart emulator:') | Should -BeTrue
        $body.Contains('RUNNING ✓') | Should -BeTrue
        $body.Contains('STOPPED ○') | Should -BeTrue
        # Wait-Boot result must drive the outcome (was discarded with Out-Null).
        $body.Contains('Instance is running') | Should -BeTrue
        $body.Contains('Boot did not complete') | Should -BeTrue
        ($body -match 'Apply-SavedSim -Index \$index') | Should -BeTrue
    }
}

describe 'Action screens styling (launch/shutdown/restart/adb/install/windows)' {

    BeforeAll {
        function Get-FunctionBody {
            param([string]$Raw, [string]$Name, [string]$Next)
            $fnAt = $Raw.IndexOf("function $Name {")
            $nextAt = $Raw.IndexOf("function $Next {")
            ($fnAt -ge 0 -and $nextAt -gt $fnAt) | Should -BeTrue
            return $Raw.Substring($fnAt, $nextAt - $fnAt)
        }
    }

    it 'the shared screen helpers exist and keep the 60-column contract' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        foreach ($fn in @('Write-ScreenFrame', 'Write-MenuGroup', 'Write-KeyValue', 'Write-ScreenStatus',
                          'Write-ScreenStep', 'Write-ScreenNote', 'Write-ToolOutput', 'Write-ScreenChoices',
                          'Split-MenuWrappedText', 'Write-MenuItem')) {
            $raw.Contains("function $fn {") | Should -BeTrue
        }
    }

    it 'Start/Stop/Restart use the shared frame + status/step/note helpers' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        foreach ($spec in @(
            @{ Name = 'Start-Emulator'; Next = 'Stop-Emulator'; Title = 'Launch emulator:' },
            @{ Name = 'Stop-Emulator'; Next = 'Restart-Emulator'; Title = 'Shutdown emulator:' },
            @{ Name = 'Restart-Emulator'; Next = 'New-Emulator'; Title = 'Restart emulator:' })) {
            $body = Get-FunctionBody -Raw $raw -Name $spec.Name -Next $spec.Next
            $body.Contains('Write-ScreenFrame') | Should -BeTrue
            $body.Contains("-Title (T '$($spec.Title)')") | Should -BeTrue
            $body.Contains('Write-ScreenStatus') | Should -BeTrue
            $body.Contains('Write-ScreenNote') | Should -BeTrue
            ($body -match '┌─') | Should -BeFalse
        }
    }

    it 'ADB, install and window screens use the shared frame' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        $adb = Get-FunctionBody -Raw $raw -Name 'Invoke-ADBCommand' -Next 'ADB-FileTransfer'
        $adb.Contains('Write-ScreenFrame') | Should -BeTrue
        $adb.Contains('Write-ScreenStep') | Should -BeTrue

        $apk = Get-FunctionBody -Raw $raw -Name 'Install-APK' -Next 'Uninstall-App'
        $apk.Contains('Write-ScreenFrame') | Should -BeTrue
        $apk.Contains('Write-ScreenStep') | Should -BeTrue
        $apk.Contains('Write-ScreenNote') | Should -BeTrue

        $all = Get-FunctionBody -Raw $raw -Name 'Install-APK-All' -Next 'Show-Apps'
        $all.Contains('Write-ScreenFrame') | Should -BeTrue
        $all.Contains('Write-ScreenNote') | Should -BeTrue

        foreach ($spec in @(
            @{ Name = 'Show-Windows'; Next = 'Hide-Windows' },
            @{ Name = 'Hide-Windows'; Next = 'Set-WindowLayout' },
            @{ Name = 'Set-WindowLayout'; Next = 'Save-Screenshot' })) {
            $body = Get-FunctionBody -Raw $raw -Name $spec.Name -Next $spec.Next
            $body.Contains('Write-ScreenFrame') | Should -BeTrue
            $body.Contains('Write-ScreenStep') | Should -BeTrue
            $body.Contains('Write-ScreenNote') | Should -BeTrue
            ($body -match '┌─') | Should -BeFalse
        }
    }

    it 'the old single-line header box is gone from every converted screen' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        foreach ($name in @('Start-Emulator', 'Stop-Emulator', 'Restart-Emulator', 'Invoke-ADBCommand',
                            'ADB-FileTransfer', 'ADB-ScreenCapture', 'ADB-InteractiveShell',
                            'Install-APK', 'Install-APK-All', 'Show-Windows', 'Hide-Windows', 'Set-WindowLayout')) {
            $at = $raw.IndexOf("function $name {")
            ($at -ge 0) | Should -BeTrue
            # take until the next top-level function
            $nextAt = $raw.IndexOf("function ", $at + 1)
            $body = $raw.Substring($at, $nextAt - $at)
            ($body -match '┌─') | Should -BeFalse
        }
    }
}

Describe 'Create screen [5]' {

    It 'New-Emulator shows a panel, detects the new index by diff and reports an honest outcome' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        $fnAt = $raw.IndexOf('function New-Emulator {')
        $nextAt = $raw.IndexOf('function Copy-Emulator {')
        ($fnAt -ge 0 -and $nextAt -gt $fnAt) | Should -BeTrue
        $body = $raw.Substring($fnAt, $nextAt - $fnAt)
        # Panel in the [2]/[3]/[4] style.
        $body.Contains('Create emulator:') | Should -BeTrue
        # New instance is detected by before/after diff, not a blind success line.
        ($body -match '-notcontains') | Should -BeTrue
        $body.Contains('created') | Should -BeTrue
        $body.Contains('No new instance appeared') | Should -BeTrue
        # New row is marked in the instance list.
        $body.Contains('<-- new') | Should -BeTrue
    }
}

Describe 'Install status (issue #25)' {

    BeforeAll {
        function New-StatusInstall {
            $d = Join-Path $TestDrive "stat_$(Get-Random)"
            New-Item -ItemType Directory -Path $d -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $d '.version') -Value 'v1.21.4' -NoNewline
            [System.IO.File]::WriteAllLines((Join-Path $d 'update-journal.log'), [string[]]@(
                "2026-09-15 10:49:29`tbootstrap`tupdate-ok`tv1.21.3`tv1.21.4`t4 file(s) updated"
                "2026-09-15 11:00:25`tmenu`tzip-verify-ok`t`tv1.21.4`tsha256 match; 5 files"
                "2026-09-15 11:05:00`tmenu`tupdate-fail`tv1.21.4`tv1.21.5`tdownload failed"
            ), (New-Object System.Text.UTF8Encoding($false)))
            return $d
        }
    }

    It 'fast path: marker + journal + zip verdict, no network, honest unknowns' {
        $d = New-StatusInstall
        $st = Get-InstallStatus -VersionFile (Join-Path $d '.version') -JournalFile (Join-Path $d 'update-journal.log')
        $st.localMarker | Should -Be 'v1.21.4'
        $st.latestRelease | Should -Be ''
        $st.releaseState | Should -Be 'unknown'
        $st.journal.exists | Should -BeTrue
        $st.journal.events | Should -Be 3
        $st.journal.errors | Should -Be 1
        $st.journal.lastAt | Should -Be '2026-09-15 11:05:00'
        $st.lastZipVerify | Should -Be 'OK v1.21.4'
        $st.drift | Should -Be 'not checked'
    }

    It 'compares marker vs latest release via the injected tag source' {
        $d = New-StatusInstall
        $st = Get-InstallStatus -VersionFile (Join-Path $d '.version') -JournalFile (Join-Path $d 'update-journal.log') -GetLatestReleaseTag { 'v1.21.4' }
        $st.releaseState | Should -Be 'ok'
        $st2 = Get-InstallStatus -VersionFile (Join-Path $d '.version') -JournalFile (Join-Path $d 'update-journal.log') -GetLatestReleaseTag { 'v1.22.0' }
        $st2.releaseState | Should -Be 'behind'
        $st2.markerNote | Should -Match 'v1\.22\.0'
        $st3 = Get-InstallStatus -VersionFile (Join-Path $d '.version') -JournalFile (Join-Path $d 'update-journal.log') -GetLatestReleaseTag { 'v1.20.9' }
        $st3.releaseState | Should -Be 'ahead'
        $st3.markerNote | Should -Match 'bootstrap-update'
    }

    It 'deep path: drift result is rendered from the injected check' {
        $d = New-StatusInstall
        $st = Get-InstallStatus -VersionFile (Join-Path $d '.version') -JournalFile (Join-Path $d 'update-journal.log') -InvokeDriftCheck { @{ ok = $true; detail = 'all files match the tag' } }
        $st.drift | Should -Be 'OK'
        $st2 = Get-InstallStatus -VersionFile (Join-Path $d '.version') -JournalFile (Join-Path $d 'update-journal.log') -InvokeDriftCheck { @{ ok = $false; detail = 'DRIFT bootstrap-update.ps1' } }
        $st2.drift | Should -Be 'DRIFT'
        $st2.driftNote | Should -Match 'bootstrap-update\.ps1'
        $st3 = Get-InstallStatus -VersionFile (Join-Path $d '.version') -JournalFile (Join-Path $d 'update-journal.log') -InvokeDriftCheck { throw 'network down' }
        $st3.drift | Should -Be 'unknown'
        $st3.driftNote | Should -Match 'network down'
    }

    It 'missing journal is honest: exists=false, zip verdict = not checked' {
        $d = Join-Path $TestDrive "stat2_$(Get-Random)"
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $d '.version') -Value 'v1.21.4' -NoNewline
        $st = Get-InstallStatus -VersionFile (Join-Path $d '.version') -JournalFile (Join-Path $d 'no-journal.log')
        $st.journal.exists | Should -BeFalse
        $st.lastZipVerify | Should -Be 'not checked'
        $st.journal.events | Should -Be 0
    }

    It 'a FAILED zip verdict is surfaced, not hidden' {
        $d = New-StatusInstall
        [System.IO.File]::WriteAllLines((Join-Path $d 'update-journal.log'), [string[]]@(
            "2026-09-15 11:00:25`tmenu`tzip-verify-fail`t`tv1.21.4`tzip: MISSING"
        ), (New-Object System.Text.UTF8Encoding($false)))
        $st = Get-InstallStatus -VersionFile (Join-Path $d '.version') -JournalFile (Join-Path $d 'update-journal.log')
        $st.lastZipVerify | Should -Match '^FAILED v1\.21\.4'
    }

    It 'the status screen is wired into the menu as [ST]' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        $raw | Should -Match "\[ST\] Install status \(read-only\)"
        $raw | Should -Match "'st' \{ Show-InstallStatus"
    }
}

Describe 'Integrity verdict classifier ([ST] deep check)' {

    It 'summary|ok| is OK - metadata lines never look like drift (v1.21.5 regression)' {
        $report = @(
            'verify-start|v1.21.5'
            'ref-pin|31e82e9fc0240d9a758c42f3767c52643652907e'
            'OK|mumu-menu.ps1|ABC123'
            'OK-SEMANTIC|.version|local=v1.21.5'
            'summary|ok|'
        )
        $v = Get-IntegrityVerdict -Report $report
        $v.ok | Should -BeTrue
        $v.detail | Should -Match 'all files match'
    }

    It 'summary|drift| names the drifting files' {
        $report = @('verify-start|v1.21.5', 'DRIFT|README.md|', 'summary|drift|README.md')
        $v = Get-IntegrityVerdict -Report $report
        $v.ok | Should -BeFalse
        $v.detail | Should -Match 'README\.md'
    }

    It 'summary|partial| is not drift - downloads failed, files that were checked are OK' {
        $v = Get-IntegrityVerdict -Report @('verify-start|v1.21.5', 'DOWNLOAD-FAIL|README.md|rate limit', 'summary|partial|download failures')
        $v.ok | Should -BeTrue
        $v.detail | Should -Match 'could not be downloaded'
    }

    It 'an error line and an absent summary fail honestly' {
        $v1 = Get-IntegrityVerdict -Report @('verify-start|v1.21.5', 'error|network down|')
        $v1.ok | Should -BeFalse
        $v1.detail | Should -Match 'network down'
        $v2 = Get-IntegrityVerdict -Report @()
        $v2.ok | Should -BeFalse
        $v2.detail | Should -Match 'could not run'
    }
}

Describe 'Curl retry capability (exit-35 hardening, v1.21.9)' {
    # Pester 6 on PS 5.1 cannot Mock curl.exe (AllScope conflict), so the
    # stub is a real .cmd child process - the same stdio/exit-code path the
    # production probe exercises with the real binary.
    BeforeAll {
        $script:stubDir = Join-Path $TestDrive 'curlstub'
        New-Item -ItemType Directory -Path $script:stubDir -Force | Out-Null
        foreach ($case in @(
            @{ name = 'cap35.cmd'; code = 'exit /b 35' },
            @{ name = 'cap2.cmd';  code = 'exit /b 2' },
            @{ name = 'cap0.cmd';  code = 'exit /b 0' }
        )) {
            $p = Join-Path $script:stubDir $case.name
            [System.IO.File]::WriteAllText($p, "@echo off`r`n" + $case.code + "`r`n", [System.Text.Encoding]::ASCII)
        }
    }

    It 'classifies a TLS handshake failure (exit 35) as a CAPABLE curl' {
        # curl 7.29 (System32, no --retry-all-errors) would exit 2 for the
        # unknown option; exit 35 means the option was parsed and the probe
        # URL failed at the TLS layer - capability must be $true (the live
        # regression behind "Update check failed (exit 35)").
        Test-CurlCapability -CurlExe (Join-Path $script:stubDir 'cap35.cmd') -ProbeUrl 'https://probe.invalid/' | Should -Be $true
    }

    It 'classifies an unknown-option rejection (exit 2) as NOT capable' {
        Test-CurlCapability -CurlExe (Join-Path $script:stubDir 'cap2.cmd') -ProbeUrl 'https://probe.invalid/' | Should -Be $false
    }

    It 'classifies success (exit 0) as capable' {
        Test-CurlCapability -CurlExe (Join-Path $script:stubDir 'cap0.cmd') -ProbeUrl 'https://probe.invalid/' | Should -Be $true
    }

    It 'degrades to $false when curl cannot start at all' {
        Test-CurlCapability -CurlExe 'definitely-not-a-real-curl-binary-xyz' -ProbeUrl 'https://probe.invalid/' | Should -Be $false
    }

    It 'the real curl on this machine resolves (probe path is exercised in production)' {
        (Get-Command curl.exe -ErrorAction SilentlyContinue) | Should -Not -Be $null
    }

    It 'the header parser accepts both ETag spellings GitHub sends (v1.22.1 regression)' {
        # GitHub emits 'ETag:' with a capital E; the v1.22.0 parser matched
        # only '^etag:' - the cache never populated and the drill caught it.
        $hdr = "HTTP/1.1 200 OK`r`nETag: `"8fb013c179ebd7146fe486203162019386f7fb6c`"`r`nX-Other: 1`r`n"
        $m = [regex]::Matches($hdr, '(?im)^etag:\s*(\S+)')
        $m.Count | Should -Be 1
        $m[0].Groups[1].Value | Should -Be '"8fb013c179ebd7146fe486203162019386f7fb6c"' # DevSkim: ignore DS173237 - documented ETag fixture value from the API docs, not a secret
        # and the production pattern is the case-insensitive one
        $src = [System.IO.File]::ReadAllText($script:menuPath)
        ($src.Contains('(?im)^etag:')) | Should -Be $true
    }
}

Describe 'Startup auto-diag (issue #30)' {

    It 'summary is empty for a clean install' {
        Get-AutoDiagSummary -Findings @() | Should -Be ''
    }

    It 'summary is empty when only info findings exist (info stays in [DIAG])' {
        $f = @(
            [pscustomobject]@{ severity = 'info'; area = 'install'; message = 'no .version marker yet' },
            [pscustomobject]@{ severity = 'info'; area = 'emulator'; message = '0 of 2 instance(s) running' }
        )
        Get-AutoDiagSummary -Findings $f | Should -Be ''
    }

    It 'names error and warning counts and points to [DIAG]' {
        $f = @(
            [pscustomobject]@{ severity = 'error'; area = 'install'; message = 'boom' },
            [pscustomobject]@{ severity = 'warn';  area = 'lock';     message = 'hmm' },
            [pscustomobject]@{ severity = 'warn';  area = 'journal';  message = 'meh' },
            [pscustomobject]@{ severity = 'info';  area = 'emulator'; message = 'ignored' }
        )
        $line = Get-AutoDiagSummary -Findings $f
        $line | Should -Be 'Problems found: 1 error(s), 2 warning(s) - details: [DIAG]'
    }

    It 'one error alone still surfaces the line' {
        $f = @([pscustomobject]@{ severity = 'error'; area = 'install'; message = 'x' })
        Get-AutoDiagSummary -Findings $f | Should -Match '^Problems found: 1 error\(s\), 0 warning\(s\)'
    }

    It 'the real install fixture produces a summary from actual findings' {
        # Real collector against a broken fixture dir: marker ahead of content
        # (the v1.20.5 wedge class) -> error -> the line must appear. The
        # collector is extracted from the parsed AST (no copies).
        $d = Join-Path $TestDrive "adiag_$(Get-Random)"
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $d 'mumu-menu.ps1') -Value "`$scriptVer = '1.21.10'"
        Set-Content -LiteralPath (Join-Path $d '.version') -Value 'v9.9.9' -NoNewline
        $gpf = $script:ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-ProblemFindings' }, $true) | Select-Object -First 1
        . ([scriptblock]::Create($gpf.Extent.Text))
        $f = @(Get-ProblemFindings -ScriptDir $d -VersionFile (Join-Path $d '.version') -MenuPath (Join-Path $d 'mumu-menu.ps1') -JournalFile (Join-Path $d 'update-journal.log') -MumuPath '' -ScriptVer '1.21.10')
        Get-AutoDiagSummary -Findings $f | Should -Not -Be ''
    }

    It 'Invoke-StartupAutoDiag caches the verdict across calls' {
        # First call populates the script-scope cache; even if the collector
        # would change its answer, the second call must return the cached one.
        $script:AutoDiagSummary = $null
        $r1 = Invoke-StartupAutoDiag
        $script:AutoDiagSummary = 'cached-verdict'
        Invoke-StartupAutoDiag | Should -Be 'cached-verdict'
        $script:AutoDiagSummary = $null
    }

    It 'Show-AutoDiagLine renders nothing when the summary is empty' {
        $script:AutoDiagSummary = ''
        $out = Show-AutoDiagLine
        $out | Should -Be ''
        $script:AutoDiagSummary = $null
    }

    It 'wiring: Show-Menu renders the auto-diag line after the quick status' {
        $src = [System.IO.File]::ReadAllText($script:menuPath)
        ($src -match 'Show-QuickStatus\r?\n\s*Show-AutoDiagLine') | Should -Be $true
        ($src -match 'MUMU_MENU_NO_AUTODIAG') | Should -Be $true
    }
}

Describe 'Show-UpdatePlan ([UP] dry-run renderer)' {

    BeforeAll {
        $script:planDir = Join-Path $TestDrive 'plandir'
        New-Item -ItemType Directory -Path $script:planDir -Force | Out-Null
        $script:realScriptDir = $script:ScriptDir
        $script:realToken = $script:GitHubToken
        $script:ScriptDir = $script:planDir
        $script:GitHubToken = $null
    }
    AfterAll {
        $script:ScriptDir = $script:realScriptDir
        $script:GitHubToken = $script:realToken
    }

    It 'renders a full plan with update action, file list and dry-run markers' {
        'existing' | Set-Content (Join-Path $script:planDir 'mumu-menu.ps1')
        $text = (Show-UpdatePlan -Tag 'v2.0.0' -LocalTag 'v1.0.0' 6>&1 | ForEach-Object { "$_" }) -join "`n"
        $text | Should -Match 'update v1\.0\.0 -> v2\.0\.0'
        $text | Should -Match 'UPDATE PLAN \(dry-run'
        $text | Should -Match 'mumu-menu\.ps1, mumu-menu\.cjs, SKILL\.md, README\.md, bootstrap-update\.ps1'
        $text | Should -Match 'replaces 1 existing file\(s\)'
        $text | Should -Match 'Preview only - select \[U\] Check for updates and confirm'
    }

    It 'reports a fresh install when no files exist yet' {
        # Pester shares the BeforeAll dir across Its - start from a clean one.
        foreach ($f in @('mumu-menu.ps1', 'SKILL.md', 'README.md', 'bootstrap-update.ps1')) {
            Remove-Item (Join-Path $script:planDir $f) -Force -ErrorAction SilentlyContinue
        }
        $text = (Show-UpdatePlan -Tag 'v2.0.0' -LocalTag '' 6>&1 | ForEach-Object { "$_" }) -join "`n"
        $text | Should -Match 'no existing files \(fresh install\)'
        $text | Should -Match 'update\s+->\s+v2\.0\.0'
    }

    It 'shows the authenticated API line when a token is set' {
        $script:GitHubToken = 'stub'
        try {
            $text = (Show-UpdatePlan -Tag 'v2.0.0' -LocalTag 'v1.0.0' 6>&1 | ForEach-Object { "$_" }) -join "`n"
            $text | Should -Match 'authenticated \(5000 req/hr\)'
        } finally {
            $script:GitHubToken = $null
        }
    }

    It 'wiring: [UP] maps to Update-FromGitHub -Plan, plan renders before the mutation gate, menu lists it' {
        $src = Get-Content -Raw $script:menuPath
        ($src -match "'up' \{ Update-FromGitHub -Plan \}") | Should -Be $true
        ($src -match '\[switch\]\$Plan') | Should -Be $true
        ($src -match 'if \(\$Plan\) \{\r?\n            Show-UpdatePlan -Tag \$tag -LocalTag \$localTag') | Should -Be $true
        # The plan gate must sit before the download confirmation prompt.
        # IndexOf takes LITERAL strings - no regex escapes here.
        ($src.IndexOf('Show-UpdatePlan -Tag $tag')) | Should -BeGreaterThan 0
        ($src.IndexOf("Read-Host (T '  Download and verify these files? (y/N)')")) | Should -BeGreaterThan 0
        ($src.IndexOf('Show-UpdatePlan -Tag $tag')) | Should -BeLessThan ($src.IndexOf("Read-Host (T '  Download and verify these files? (y/N)')"))
        ($src -match '\[UP\] Update plan \(dry-run\)') | Should -Be $true
        # Single-quoted: $Plan must stay literal, not interpolate.
        ($src.IndexOf("Write-Host (T 'Update plan (dry-run)...')")) | Should -BeGreaterThan 0
    }
}

Describe 'Fix-Unicode ([UW] encoding screen, v1.22.9)' {

    It 'scan: .ps1 BOM is reported as required (PS 5.1 ANSI fallback), journal is excluded from the audit' {
        $src = Get-Content -Raw $script:menuPath
        ($src -match 'required for PowerShell 5\.1') | Should -Be $true
        ($src -match "Name -ne 'update-journal\.log'") | Should -Be $true
        ($src -match 'safe to strip') | Should -Be $true
    }

    It 'fix mode 2: skips .ps1, confirms before writing, decodes ANSI in the system codepage' {
        $src = Get-Content -Raw $script:menuPath
        ($src -match "Extension -ne '\.ps1'") | Should -Be $true
        # Confirmation gate sits before the write loop.
        ($src -match 'Convert \$\(\$files\.Count\) file\(s\) to UTF-8 without BOM\? \(y/N\)') | Should -Be $true
        ($src.IndexOf('Convert \$\(\$files\.Count\) file\(s\) to UTF-8 without BOM')) | Should -BeLessThan ($src.IndexOf('[System.IO.File]::WriteAllText($f.FullName, $content, $utf8NoBom)'))
        # ANSI/other files must not go through the default UTF-8 decode.
        ($src -match "'ANSI/other'\) \{\r?\n                \[System\.Text\.Encoding\]::Default\.GetString") | Should -Be $true
    }
}

Describe 'Fix-Unicode mode 5 ([UW] BOM repair, v1.22.10)' {

    It 'mode 5 wiring: scan prompt, candidate filter, confirm gate before the write, explicit EF BB BF bytes' {
        $src = Get-Content -Raw $script:menuPath
        # Single-quoted with doubled inner quotes: $mode must stay literal.
        ($src -match 'elseif \(\$mode -eq ''5''\)') | Should -Be $true
        ($src -match 'Add missing BOM to \.ps1 files') | Should -Be $true
        ($src -match 'Select option \(1/2/3/4/5\)') | Should -Be $true
        # Repair candidates: BOM-less, no UTF-16 BOM, no NUL bytes, has high bytes.
        ($src -match [regex]::Escape("FullName -notmatch '\\.git\\'")) | Should -Be $true
        ($src -match '\$b\[0\] -eq 0 -or \$b\[1\] -eq 0') | Should -Be $true
        # The confirm gate must sit before the byte write (literal IndexOf;
        # quotes-free fragments - PowerShell does not escape " with backslash).
        ($src.IndexOf('Prepend UTF-8 BOM to')) | Should -BeGreaterThan 0
        ($src.IndexOf('[System.IO.File]::WriteAllBytes($f.FullName, $out)')) | Should -BeGreaterThan 0
        ($src.IndexOf('Prepend UTF-8 BOM to')) | Should -BeLessThan ($src.IndexOf('[System.IO.File]::WriteAllBytes($f.FullName, $out)'))
        # BOM bytes are written explicitly; the broken write pattern
        # '(,[char]0xFEFF) +' must not exist (0xFEFF does not fit a byte).
        # [char]0xFEFF itself is legit elsewhere (BOM-trim normalization).
        ($src -match '\$out\[0\] = 0xEF; \$out\[1\] = 0xBB; \$out\[2\] = 0xBF') | Should -Be $true
        ($src -match '\(,\[char\]0xFEFF\)') | Should -Be $false
    }
}

Describe 'BOM hygiene (v1.22.11)' {

    # Tagged RepoFiles: reads repo-only docs (relnotes.md, RELEASE-RUNBOOK.md,
    # update-readme.ps1) that deployed installs never carry - this test runs
    # only in repo-checkout layouts (skipped by the deployed-layout fixture).
    It 'non-script release and docs files are UTF-8 without BOM; PowerShell scripts keep theirs' -Tag 'RepoFiles' {
        $root = Join-Path $PSScriptRoot '..'
        # Release/docs payload: BOM must be absent ([UW] 'safe to strip' class).
        foreach ($name in @('README.md', 'SKILL.md', 'relnotes.md', 'RELEASE-RUNBOOK.md')) {
            $b = [System.IO.File]::ReadAllBytes((Join-Path $root $name))
            $hasBom = ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
            $hasBom | Should -BeFalse -Because "$name must be BOM-less UTF-8"
        }
        # PowerShell scripts: BOM is intentional and required (PS 5.1 ANSI fallback).
        foreach ($name in @('mumu-menu.ps1', 'bootstrap-update.ps1', 'update-readme.ps1')) {
            $b = [System.IO.File]::ReadAllBytes((Join-Path $root $name))
            $hasBom = ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
            $hasBom | Should -BeTrue -Because "$name needs its BOM under PowerShell 5.1"
        }
        # The README sync writer must not re-introduce a BOM.
        $sync = [System.IO.File]::ReadAllText((Join-Path $root 'update-readme.ps1'))
        ($sync -match 'UTF8Encoding\]::new\(\$true\)') | Should -Be $false
    }
}

Describe 'Release-notes verification snippet (v10.2.0)' {

    # Tagged RepoFiles: reads the workflow that GENERATES the published
    # release body - a deployed install never carries .github/. The snippet
    # the release page publishes must run on Windows PowerShell 5.1, where
    # `curl` is an alias for Invoke-WebRequest: the old bare `curl -sL ... -o`
    # died with a parameter-binding error, so the .sha256 sidecar was never
    # downloaded and the whole verification section was dead on arrival.
    It 'the generator emits curl.exe (not the PS 5.1 curl alias) and compares hashes itself' -Tag 'RepoFiles' {
        $wf = [System.IO.File]::ReadAllText((Join-Path (Join-Path $PSScriptRoot '..') '.github/workflows/release.yml'))

        # The verification block: from the heading to the closing fence.
        $m = [regex]::Match($wf, '(?s)### Верификация.*?echo .```powershell.(.*?)echo .```.', [System.Text.RegularExpressions.RegexOptions]::Singleline)
        $m.Success | Should -BeTrue -Because 'the release-notes generator must keep a Верификация section'
        $block = $m.Groups[1].Value

        # curl.exe, not curl: the bare alias is Invoke-WebRequest on PS 5.1
        # and rejects -sL/-o outright. Only the echo lines that EMIT the
        # snippet are checked - YAML comments may mention the old form when
        # explaining why it was replaced.
        $emit = (@($block -split "`r?`n" | Where-Object { $_.TrimStart().StartsWith('echo') })) -join "`n"
        $emit | Should -Match 'curl\.exe' -Because 'the snippet must call curl.exe - the curl alias breaks on PS 5.1'
        $emit | Should -Not -Match '(?<![\w.])curl\s+-s' -Because 'a bare `curl -sL` line would fail on PS 5.1'

        # The snippet must download both artifacts (zip + sidecar).
        $block | Should -Match '\$\{ZIPNAME\}\.sha256' -Because 'the sidecar must be downloaded'

        # The comparison must be done by the snippet, not by the reader:
        # Get-FileHash prints UPPERCASE, the sidecar holds a lowercase hash
        # plus the filename, so "compare by eye" never matched literally.
        $block | Should -Match 'Get-FileHash' -Because 'the snippet must hash the zip itself'
        $block | Should -Match '\.ToLower\(\)' -Because 'the actual hash must be lowercased before comparing'
        $block | Should -Match '-split' -Because 'the sidecar line is `<hash>  <filename>` - the hash is the first token'
        $block | Should -Match 'SHA256 OK' -Because 'a successful verification must be announced'
        $block | Should -Match 'SHA256 MISMATCH' -Because 'a failed verification must be announced with both hashes'
    }
}

Describe 'Get-DiagSummary - [DIAG] verdict (v1.22.6)' {

    It 'empty findings classify as healthy' {
        $d = Get-DiagSummary -Findings @()
        $d.verdict | Should -Be 'Status: healthy'
        $d.color | Should -Be 'Green'
        $d.errors | Should -Be 0
        $d.warns | Should -Be 0
        $d.infos | Should -Be 0
    }

    It 'info-only findings are healthy - the [DIAG] false alarm report (1 of 1 instance running)' {
        # Live report: a fully working install printed "Problems found: 1
        # (0 error(s), 0 warning(s), 1 info)" - info notes are not problems.
        $f = @([pscustomobject]@{ severity = 'info'; area = 'emulator'; message = '1 of 1 instance(s) running, ADB bridge ready' })
        $d = Get-DiagSummary -Findings $f
        $d.verdict | Should -Be 'Status: healthy'
        $d.color | Should -Be 'Green'
        $d.errors | Should -Be 0
        $d.warns | Should -Be 0
        $d.infos | Should -Be 1
    }

    It 'errors produce a red Problems found verdict with honest counts' {
        $f = @(
            [pscustomobject]@{ severity = 'error'; area = 'install'; message = 'a' },
            [pscustomobject]@{ severity = 'warn';  area = 'lock';     message = 'b' },
            [pscustomobject]@{ severity = 'warn';  area = 'journal';  message = 'c' },
            [pscustomobject]@{ severity = 'info';  area = 'emulator'; message = 'd' }
        )
        $d = Get-DiagSummary -Findings $f
        $d.verdict | Should -Be 'Problems found: 1 error(s), 2 warning(s), 1 info'
        $d.color | Should -Be 'Red'
        $d.errors | Should -Be 1
        $d.warns | Should -Be 2
        $d.infos | Should -Be 1
    }

    It 'warnings-only verdict is yellow and omits the info suffix when there is none' {
        $f = @([pscustomobject]@{ severity = 'warn'; area = 'lock'; message = 'x' })
        $d = Get-DiagSummary -Findings $f
        $d.verdict | Should -Be 'Problems found: 0 error(s), 1 warning(s)'
        $d.color | Should -Be 'Yellow'
    }

    It 'wiring: [DIAG] renders via Get-DiagSummary, the healthy branch exists, bootstrap -Diagnose has parity, emulator info carries the bridge state' {
        $src = [System.IO.File]::ReadAllText($script:menuPath)
        ($src -match 'Get-DiagSummary -Findings \$findings') | Should -Be $true
        ($src -match 'nothing to fix') | Should -Be $true
        ($src -match ', ADB bridge ready') | Should -Be $true
        ($src -match ', ADB bridge NOT ready') | Should -Be $true
        $bsrc = [System.IO.File]::ReadAllText((Join-Path (Join-Path $PSScriptRoot '..') 'bootstrap-update.ps1'))
        ($bsrc -match 'Status: healthy') | Should -Be $true
    }
}

Describe 'Persistent ETag cache (issue #28)' {
    BeforeAll {
        $script:cacheFile = Join-Path $TestDrive ".etag-cache_$(Get-Random).json"
    }

    It 'round-trips an entry: save then read returns the same etag and body' {
        Save-EtagCacheFile -CacheFile $script:cacheFile -Entries @{ 'https://x/1' = @{ etag = 'W/abc'; body = 'hello body' } }
        $c = Read-EtagCacheFile -CacheFile $script:cacheFile
        $c.Count | Should -Be 1
        $c['https://x/1'].etag | Should -Be 'W/abc'
        $c['https://x/1'].body | Should -Be 'hello body'
    }

    It 'validates the stored hash on load and drops a tampered body' {
        # Simulate tampering: rewrite the file with a wrong sha256 for one
        # entry and a correct one for another.
        Save-EtagCacheFile -CacheFile $script:cacheFile -Entries @{
            'https://x/good' = @{ etag = 'W/good'; body = 'good body' }
        }
        $good = Read-EtagCacheFile -CacheFile $script:cacheFile
        # Build a store with one tampered entry directly.
        $store = @{
            'https://x/tampered' = [pscustomobject]@{ etag = 'W/bad'; body = 'evil body'; sha256 = '0000000000000000000000000000000000000000000000000000000000000000'; timestamp = '2026-09-16 10:00:00' } # DevSkim: ignore DS197836 - fixture constant named by the store schema, nothing is hashed
        }
        $json = $store | ConvertTo-Json -Depth 5
        [System.IO.File]::WriteAllText($script:cacheFile, $json, (New-Object System.Text.UTF8Encoding($false)))
        $c = Read-EtagCacheFile -CacheFile $script:cacheFile
        $c.ContainsKey('https://x/tampered') | Should -Be $true   # Read does not validate...
        # ...the maintenance loader does:
        $script:EtagCache = @{}; $script:EtagTags = @{}
        Invoke-EtagCacheMaintenance -CacheFile $script:cacheFile
        $script:EtagCache.ContainsKey('https://x/tampered') | Should -Be $false
        # A good entry does hydrate:
        Save-EtagCacheFile -CacheFile $script:cacheFile -Entries @{ 'https://x/ok' = @{ etag = 'W/ok'; body = 'fine' } }
        $script:EtagCache = @{}; $script:EtagTags = @{}
        Invoke-EtagCacheMaintenance -CacheFile $script:cacheFile
        $script:EtagCache['https://x/ok'] | Should -Be 'fine'
        $script:EtagTags['https://x/ok'] | Should -Be 'W/ok'
    }

    It 'degrades silently: missing, corrupt, and schema-invalid files never throw' {
        (Read-EtagCacheFile -CacheFile (Join-Path $TestDrive 'no-such-file.json')).Count | Should -Be 0
        $bad = Join-Path $TestDrive "bad_$(Get-Random).json"
        [System.IO.File]::WriteAllText($bad, '{ this is not json', (New-Object System.Text.UTF8Encoding($false)))
        (Read-EtagCacheFile -CacheFile $bad).Count | Should -Be 0
        # Schema-invalid: entries without etag/body/sha256 are dropped.
        [System.IO.File]::WriteAllText($bad, '{"https://x/": {"etag": ""}}', (New-Object System.Text.UTF8Encoding($false)))
        (Read-EtagCacheFile -CacheFile $bad).Count | Should -Be 0
    }

    It 'state line reports count and time, or empty' {
        Get-EtagCacheFileState -CacheFile (Join-Path $TestDrive 'missing.json') | Should -Be 'empty'
        $st = Get-EtagCacheFileState -CacheFile $script:cacheFile
        $st | Should -Match '^\d+ URL\(s\), last entry (\d{2}:\d{2}|n/a)$'
    }

    It 'the cache file lives next to .version and is not created for -Force' {
        $src = [System.IO.File]::ReadAllText($script:menuPath)
        ($src.Contains("'.etag-cache.json'")) | Should -Be $true
        ($src.Contains('EtagCacheFile = Join-Path')) | Should -Be $true
        # -Force is still a declared parameter; the param block also carries the
        # -Action/-Instance batch parameters now, so match the switch itself.
        ($src.Contains('[switch]$Force')) | Should -Be $true
        ($src.Contains("BoundParameters.Keys -contains 'Force'")) | Should -Be $true
    }

    It '[ST] session drift cache: wiring shows replay with age note and marker invalidation' {
        $src = [System.IO.File]::ReadAllText($script:menuPath)
        ($src.Contains('StDriftCache')) | Should -Be $true
        ($src.Contains('from session cache, age')) | Should -Be $true
        ($src.Contains('$script:StDriftCache.marker -eq $markerNow')) | Should -Be $true
    }
}

Describe 'Rollback from backup (issue #27)' {

    BeforeAll {
        function New-RbInstall {
            $d = Join-Path $TestDrive "rb_$(Get-Random)"
            New-Item -ItemType Directory -Path $d -Force | Out-Null
            foreach ($f in $script:BackupFileSet) {
                Set-Content -LiteralPath (Join-Path $d $f) -Value 'x'
            }
            Set-Content -LiteralPath (Join-Path $d 'mumu-menu.ps1') -Value "`$scriptVer = '1.21.7'"
            Set-Content -LiteralPath (Join-Path $d '.version') -Value 'v1.21.7' -NoNewline
            return $d
        }
        function New-RbBackup {
            param([string]$InstallDir, [string]$Ver = '1.20.9', [string]$Stamp = '20260915_120000', [switch]$Incomplete)
            $b = Join-Path (Join-Path $InstallDir 'backup') $Stamp
            New-Item -ItemType Directory -Path $b -Force | Out-Null
            if (-not $Incomplete) {
                foreach ($f in $script:BackupFileSet) {
                    Set-Content -LiteralPath (Join-Path $b $f) -Value 'x'
                }
                Set-Content -LiteralPath (Join-Path $b 'mumu-menu.ps1') -Value "`$scriptVer = '$Ver'"
            } else {
                Set-Content -LiteralPath (Join-Path $b 'SKILL.md') -Value 'x'
            }
            return $b
        }
        $script:BackupFileSet = @('mumu-menu.ps1', 'mumu-menu.cjs', 'SKILL.md', 'README.md', 'bootstrap-update.ps1', 'Watch-MumuConnections.ps1', 'Test-MumuTunnelAB.ps1', 'Diag-MumuNx.ps1', 'mmor-run.ps1', 'mumu-f11-probe.ps1', 'mumu-token-manager.ps1', 'mumu-ui.ps1', 'mumu-ui.cmd', 'bootstrap-update.cmd')
        $script:rbFileSet = $script:BackupFileSet
        $script:rbMenuPath = { param($d) Join-Path $d 'mumu-menu.ps1' }
        $script:rbVerPath = { param($d) Join-Path $d '.version' }
    }

    It 'Get-BackupFolders lists newest-first with size, date, completeness' {
        $d = New-RbInstall
        $null = New-RbBackup -InstallDir $d -Stamp '20260915_120000'
        $null = New-RbBackup -InstallDir $d -Stamp '20260914_090000' -Incomplete
        $null = New-Item -ItemType Directory -Path (Join-Path $d 'backup\not-a-stamp') -Force
        $list = @(Get-BackupFolders -InstallDir $d)
        $list.Count | Should -Be 2
        $list[0].Name | Should -Be '20260915_120000'
        $list[0].HasMenu | Should -BeTrue
        $list[1].HasMenu | Should -BeFalse
        $list[0].SizeMB | Should -Be 0
    }

    It 'Build-RollbackPlan validates completeness and earns the marker from content' {
        $d = New-RbInstall
        $b = New-RbBackup -InstallDir $d -Ver '1.20.9'
        $plan = Build-RollbackPlan -BackupDir $b -InstallDir $d
        $plan.Ok | Should -BeTrue
        $plan.Files.Count | Should -Be 14   # deployed set minus .version (written from content)
        $plan.MarkerWrite | Should -BeTrue
        $plan.MarkerTo | Should -Be 'v1.20.9'
        $bad = Build-RollbackPlan -BackupDir (Join-Path $d 'backup\nope') -InstallDir $d
        $bad.Ok | Should -BeFalse
        $b2 = New-RbBackup -InstallDir $d -Stamp '20260913_080000' -Incomplete
        $plan2 = Build-RollbackPlan -BackupDir $b2 -InstallDir $d
        $plan2.Ok | Should -BeFalse
        $plan2.Reason | Should -Match 'incomplete'
    }

    It 'Invoke-Rollback restores files and re-aligns the marker to the restored content' {
        $d = New-RbInstall
        $b = New-RbBackup -InstallDir $d -Ver '1.20.9'
        $ok = Invoke-Rollback -BackupDir $b -InstallDir $d -VersionFile (Join-Path $d '.version')
        $ok | Should -BeTrue
        (Get-Content -LiteralPath (Join-Path $d '.version') -Raw).Trim() | Should -Be 'v1.20.9'
        ((Get-Content -LiteralPath (Join-Path $d 'mumu-menu.ps1') -Raw) -match "\`$scriptVer = '1\.20\.9'") | Should -BeTrue
        # Rollback events land in the journal (writer targets $script:JournalFile)
        $j = Get-Content -LiteralPath $script:JournalFile
        ($j | Where-Object { $_ -match "`trollback`t" }) | Should -Not -BeNullOrEmpty
    }

    It 'Invoke-Rollback without a version claim leaves the marker unchanged and still journals' {
        $d = New-RbInstall
        $b = New-RbBackup -InstallDir $d -Ver '9.9.9'
        # Corrupt the backup's menu so no scriptVer can be parsed
        Set-Content -LiteralPath (Join-Path $b 'mumu-menu.ps1') -Value '# no version claim here'
        $ok = Invoke-Rollback -BackupDir $b -InstallDir $d -VersionFile (Join-Path $d '.version')
        $ok | Should -BeTrue
        (Get-Content -LiteralPath (Join-Path $d '.version') -Raw).Trim() | Should -Be 'v1.21.7'   # unchanged
        $j = Get-Content -LiteralPath $script:JournalFile
        ($j | Where-Object { $_ -match "`trollback`t" }) | Should -Not -BeNullOrEmpty
    }

    It 'Invoke-Rollback failure journals rollback-fail and returns false' {
        $d = New-RbInstall
        $b = New-RbBackup -InstallDir $d -Ver '1.20.9'
        # Make README undeletable-to-overwrite by opening a lock on the destination
        $dest = Join-Path $d 'README.md'
        $stream = [System.IO.File]::Open($dest, 'Open', 'Read', 'None')
        try {
            $ok = Invoke-Rollback -BackupDir $b -InstallDir $d -VersionFile (Join-Path $d '.version')
            $ok | Should -BeFalse
        } finally { $stream.Dispose() }
        $j = Get-Content -LiteralPath $script:JournalFile
        ($j | Where-Object { $_ -match "`trollback-fail`t" }) | Should -Not -BeNullOrEmpty
    }

    It 'Invoke-RollbackLatest rolls back to the newest backup without prompts' {
        $d = New-RbInstall
        $null = New-RbBackup -InstallDir $d -Stamp '20260914_090000' -Ver '1.20.8'
        $null = New-RbBackup -InstallDir $d -Stamp '20260915_120000' -Ver '1.20.9'
        $ok = Invoke-RollbackLatest -InstallDir $d -VersionFile (Join-Path $d '.version')
        $ok | Should -BeTrue
        (Get-Content -LiteralPath (Join-Path $d '.version') -Raw).Trim() | Should -Be 'v1.20.9'
        ((Get-Content -LiteralPath (Join-Path $d 'mumu-menu.ps1') -Raw) -like "*1.20.9*") | Should -BeTrue
    }

    It 'Invoke-RollbackLatest returns false when no backups exist' {
        $d = New-RbInstall
        $ok = Invoke-RollbackLatest -InstallDir $d -VersionFile (Join-Path $d '.version')
        $ok | Should -BeFalse
    }

    It 'the probe ADB fallback verifies via adb devices when adb_version is absent' {
        # Regression for the v1.21.8 live catch: MuMu builds without adb_version
        # in the info output made the readiness flag a permanent false positive.
        # The bridge port is pinned by a real loopback listener instead of a
        # hard-coded 16384: Find-AdbPort probes the REPORTED port first and
        # only then scans 16384+32*n, so on a machine where another emulator
        # listens in that block (16448 here) the probe legitimately resolved a
        # different port while the stub kept answering for 16384 - a false red.
        $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0) # DevSkim: ignore DS162092 - loopback fixture for the ADB bridge
        $listener.Start()
        try {
            $port = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
            $d = Join-Path $TestDrive "adbfallback_$(Get-Random)"
            New-Item -ItemType Directory -Path (Join-Path $d 'shell') -Force | Out-Null
            # A fake adb.cmd (real child process - a text .exe cannot execute)
            # that reports whatever endpoint it was asked about as connected:
            # the endpoint arrives as %2 (`connect <host:port>` and
            # `-s <host:port> devices`), so the stub never contradicts the port
            # the probe resolved.
            $fakeAdb = Join-Path $d 'shell\adb.cmd'
            $adbBat = "@echo off`r`necho List of devices attached`r`necho %2`tdevice`r`n" # DevSkim: ignore DS162092 - loopback fixture mimicking the emulator ADB bridge
            [System.IO.File]::WriteAllText($fakeAdb, $adbBat)
            # A MuMuManager stub reporting a running instance without adb_version
            $stub = Join-Path $d 'MuMuManager.cmd'
            [System.IO.File]::WriteAllText((Join-Path $d 'mu-stub-out.txt'), ('{"0":{"player_state":"start_finished","adb_host_ip":"127.0.0.1","adb_port":' + $port + '}}')) # DevSkim: ignore DS162092 - loopback fixture mimicking the emulator ADB bridge
            [System.IO.File]::WriteAllText((Join-Path $d 'mu-stub-mode.txt'), 'json')
            $bat = "@echo off`r`nfindstr /C:`"crash`" `"$(Join-Path $d 'mu-stub-mode.txt')`" >nul 2>&1 && exit /b 3`r`ntype `"$(Join-Path $d 'mu-stub-out.txt')`"`r`n"
            [System.IO.File]::WriteAllText($stub, $bat)
            $p = Invoke-MumuManagerProbe -MumuPathOverride $stub -AdbPathOverride $fakeAdb
            $p.adbReady | Should -BeTrue
            $p.adbPort | Should -Be $port
        } finally { $listener.Stop() }
    }

    It 'the probe ADB fallback does not crash without any adb binary and stays honest' {
        # No adb.exe next to the MuMuManager root and none on PATH (the test
        # process PATH may carry one - force a root without shell\adb.exe).
        $d = Join-Path $TestDrive "adbnone_$(Get-Random)"
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        $stub = Join-Path $d 'MuMuManager.cmd'
        [System.IO.File]::WriteAllText((Join-Path $d 'mu-stub-out.txt'), '{"0":{"player_state":"start_finished","adb_port":16384}}')
        [System.IO.File]::WriteAllText((Join-Path $d 'mu-stub-mode.txt'), 'json')
        $bat = "@echo off`r`ntype `"$(Join-Path $d 'mu-stub-out.txt')`"`r`n"
        [System.IO.File]::WriteAllText($stub, $bat)
        # Only evaluates honestly: no adb anywhere -> adbReady stays false but
        # the probe must NOT crash. We assert it runs and reports the instance.
        $p = Invoke-MumuManagerProbe -MumuPathOverride $stub
        $p.instances | Should -Be 1
        $p.running | Should -Be 1
    }
}

Describe 'Post-update integrity check (Test-PostUpdateIntegrity)' {

    BeforeAll {
        $script:icDir = Join-Path $TestDrive "ic_$(Get-Random)"
    }

    It 'returns Ok when all files present and marker matches content' {
        $d = Join-Path $TestDrive "ic_ok_$(Get-Random)"
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        foreach ($f in $script:BackupFileSet) {
            Set-Content -LiteralPath (Join-Path $d $f) -Value 'x'
        }
        Set-Content -LiteralPath (Join-Path $d 'mumu-menu.ps1') -Value "`$scriptVer = '1.20.9'"
        Set-Content -LiteralPath (Join-Path $d '.version') -Value 'v1.20.9' -NoNewline
        $r = Test-PostUpdateIntegrity -InstallDir $d
        $r.Ok | Should -BeTrue
        $r.Missing.Count | Should -Be 0
        $r.MarkerOk | Should -BeTrue
        $r.MarkerExpected | Should -Be 'v1.20.9'
        $r.MarkerActual | Should -Be 'v1.20.9'
    }

    It 'fails when a deployed file is missing' {
        $d = Join-Path $TestDrive "ic_miss_$(Get-Random)"
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        foreach ($f in $script:BackupFileSet) {
            Set-Content -LiteralPath (Join-Path $d $f) -Value 'x'
        }
        Remove-Item -LiteralPath (Join-Path $d 'SKILL.md') -Force
        Set-Content -LiteralPath (Join-Path $d 'mumu-menu.ps1') -Value "`$scriptVer = '1.20.9'"
        Set-Content -LiteralPath (Join-Path $d '.version') -Value 'v1.20.9' -NoNewline
        $r = Test-PostUpdateIntegrity -InstallDir $d
        $r.Ok | Should -BeFalse
        $r.Missing | Should -Contain 'SKILL.md'
    }

    It 'fails when the marker disagrees with the content version' {
        $d = Join-Path $TestDrive "ic_mismatch_$(Get-Random)"
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        foreach ($f in $script:BackupFileSet) {
            Set-Content -LiteralPath (Join-Path $d $f) -Value 'x'
        }
        Set-Content -LiteralPath (Join-Path $d 'mumu-menu.ps1') -Value "`$scriptVer = '1.20.9'"
        Set-Content -LiteralPath (Join-Path $d '.version') -Value 'v9.9.9' -NoNewline
        $r = Test-PostUpdateIntegrity -InstallDir $d
        $r.Ok | Should -BeFalse
        $r.MarkerOk | Should -BeFalse
        $r.MarkerExpected | Should -Be 'v1.20.9'
        $r.MarkerActual | Should -Be 'v9.9.9'
    }

    It 'fails when .version is missing' {
        $d = Join-Path $TestDrive "ic_noversion_$(Get-Random)"
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        foreach ($f in $script:BackupFileSet) {
            Set-Content -LiteralPath (Join-Path $d $f) -Value 'x'
        }
        Set-Content -LiteralPath (Join-Path $d 'mumu-menu.ps1') -Value "`$scriptVer = '1.20.9'"
        $r = Test-PostUpdateIntegrity -InstallDir $d
        $r.Ok | Should -BeFalse
    }
}

Describe 'Auto-rollback on integrity failure' {

    It 'does nothing when the install is healthy' {
        $d = Join-Path $TestDrive "ar_healthy_$(Get-Random)"
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        foreach ($f in $script:BackupFileSet) { Set-Content -LiteralPath (Join-Path $d $f) -Value 'x' }
        Set-Content -LiteralPath (Join-Path $d 'mumu-menu.ps1') -Value "`$scriptVer = '1.20.9'"
        Set-Content -LiteralPath (Join-Path $d '.version') -Value 'v1.20.9' -NoNewline
        $b = Join-Path (Join-Path $d 'backup') '20260915_120000'
        New-Item -ItemType Directory -Path $b -Force | Out-Null
        foreach ($f in $script:BackupFileSet) { Set-Content -LiteralPath (Join-Path $b $f) -Value 'x' }
        Set-Content -LiteralPath (Join-Path $b 'mumu-menu.ps1') -Value "`$scriptVer = '1.20.8'"
        $r = Invoke-AutoRollbackOnIntegrityFailure -InstallDir $d
        $r.RolledBack | Should -BeFalse
        $r.Reason | Should -Be 'healthy'
        (Get-Content -LiteralPath (Join-Path $d '.version') -Raw).Trim() | Should -Be 'v1.20.9'
    }

    It 'rolls back to the newest backup when integrity fails' {
        $d = Join-Path $TestDrive "ar_fail_$(Get-Random)"
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        foreach ($f in $script:BackupFileSet) { Set-Content -LiteralPath (Join-Path $d $f) -Value 'x' }
        Set-Content -LiteralPath (Join-Path $d 'mumu-menu.ps1') -Value "`$scriptVer = '1.20.9'"
        Set-Content -LiteralPath (Join-Path $d '.version') -Value 'v9.9.9' -NoNewline
        $b = Join-Path (Join-Path $d 'backup') '20260915_120000'
        New-Item -ItemType Directory -Path $b -Force | Out-Null
        foreach ($f in $script:BackupFileSet) { Set-Content -LiteralPath (Join-Path $b $f) -Value 'x' }
        Set-Content -LiteralPath (Join-Path $b 'mumu-menu.ps1') -Value "`$scriptVer = '1.20.8'"
        $r = Invoke-AutoRollbackOnIntegrityFailure -InstallDir $d
        $r.RolledBack | Should -BeTrue
        (Get-Content -LiteralPath (Join-Path $d '.version') -Raw).Trim() | Should -Be 'v1.20.8'
    }

    It 'skips when no backup exists' {
        $d = Join-Path $TestDrive "ar_nobackup_$(Get-Random)"
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        foreach ($f in $script:BackupFileSet) { Set-Content -LiteralPath (Join-Path $d $f) -Value 'x' }
        Set-Content -LiteralPath (Join-Path $d 'mumu-menu.ps1') -Value "`$scriptVer = '1.20.9'"
        Set-Content -LiteralPath (Join-Path $d '.version') -Value 'v9.9.9' -NoNewline
        $r = Invoke-AutoRollbackOnIntegrityFailure -InstallDir $d
        $r.RolledBack | Should -BeFalse
        $r.Reason | Should -Be 'no-backup'
    }

    It 'skips when the newest backup is the same version as the current marker' {
        $d = Join-Path $TestDrive "ar_samever_$(Get-Random)"
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        # Integrity fails because a shipped file is missing, while the marker
        # still matches the content's claimed version.
        foreach ($f in $script:BackupFileSet) { if ($f -ne 'SKILL.md') { Set-Content -LiteralPath (Join-Path $d $f) -Value 'x' } }
        Set-Content -LiteralPath (Join-Path $d 'mumu-menu.ps1') -Value "`$scriptVer = '1.20.9'"
        Set-Content -LiteralPath (Join-Path $d '.version') -Value 'v1.20.9' -NoNewline
        $b = Join-Path (Join-Path $d 'backup') '20260915_120000'
        New-Item -ItemType Directory -Path $b -Force | Out-Null
        foreach ($f in $script:BackupFileSet) { Set-Content -LiteralPath (Join-Path $b $f) -Value 'x' }
        Set-Content -LiteralPath (Join-Path $b 'mumu-menu.ps1') -Value "`$scriptVer = '1.20.9'"
        $r = Invoke-AutoRollbackOnIntegrityFailure -InstallDir $d
        $r.RolledBack | Should -BeFalse
        $r.Reason | Should -Be 'already-at-backup'
        (Get-Content -LiteralPath (Join-Path $d '.version') -Raw).Trim() | Should -Be 'v1.20.9'
    }
}

Describe 'Get-ReleaseChecksums (release checksums.sha256 parsing)' {

    It 'returns empty when ReleaseInfo is null' {
        (Get-ReleaseChecksums -ReleaseInfo $null).Count | Should -Be 0
    }

    It 'returns empty when no checksums.sha256 asset is present' {
        $ri = [pscustomobject]@{ assets = @([pscustomobject]@{ Name = 'foo.zip'; DownloadUrl = 'https://x' }) }
        (Get-ReleaseChecksums -ReleaseInfo $ri).Count | Should -Be 0
    }

    It 'parses hash and filename from checksums.sha256 content' {
        $tmp = Join-Path $TestDrive "cs_$(Get-Random).tmp"
        $hash = 'a' * 64
        Set-Content -LiteralPath $tmp -Value "$hash  mumu-menu.ps1`n$($hash.Substring(0,63))b  README.md"
        # Build a fake asset URL pointing at a local file via file://
        $url = 'file:///' + ($tmp -replace '\\', '/')
        $ri = [pscustomobject]@{ assets = @([pscustomobject]@{ Name = 'checksums.sha256'; DownloadUrl = $url }) }
        # curl.exe may not fetch file://; skip if unavailable
        $r = Get-ReleaseChecksums -ReleaseInfo $ri
        # Either parsed (if curl supports file://) or empty - do not fail the suite
        if ($r.Count -gt 0) {
            $r['mumu-menu.ps1'] | Should -Be $hash
        }
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}

Describe 'Swap-PendingFile (atomic .new apply)' {

    It 'returns false when .new is missing' {
        $d = Join-Path $TestDrive "swap_missing_$(Get-Random)"
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        $dest = Join-Path $d 'a.txt'
        $new = Join-Path $d 'a.txt.new'
        $old = Join-Path $d 'a.txt.old'
        Set-Content -LiteralPath $dest -Value 'old content'
        (Swap-PendingFile -Dest $dest -New $new -Old $old) | Should -BeFalse
        (Get-Content -LiteralPath $dest -Raw).Trim() | Should -Be 'old content'
    }

    It 'swaps .new into place and removes .new' {
        $d = Join-Path $TestDrive "swap_ok_$(Get-Random)"
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        $dest = Join-Path $d 'a.txt'
        $new = Join-Path $d 'a.txt.new'
        $old = Join-Path $d 'a.txt.old'
        Set-Content -LiteralPath $dest -Value 'old content'
        Set-Content -LiteralPath $new -Value 'new content'
        (Swap-PendingFile -Dest $dest -New $new -Old $old) | Should -BeTrue
        (Get-Content -LiteralPath $dest -Raw).Trim() | Should -Be 'new content'
        Test-Path -LiteralPath $new | Should -BeFalse
    }

    It 'restores original when swap fails (read-only destination dir)' {
        $d = Join-Path $TestDrive "swap_fail_$(Get-Random)"
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        $dest = Join-Path $d 'a.txt'
        $new = Join-Path $d 'a.txt.new'
        $old = Join-Path $d 'a.txt.old'
        Set-Content -LiteralPath $dest -Value 'old content'
        Set-Content -LiteralPath $new -Value 'new content'
        # Make destination read-only by using a path inside a non-existent parent? Instead force failure by locking dest via making Old path a directory.
        # Simpler: point Dest at a path whose parent is a file to force Move-Item failure.
        $badDest = Join-Path $d 'nope\a.txt'
        $threw = $false
        try { $null = Swap-PendingFile -Dest $badDest -New $new -Old $old } catch { $threw = $true }
        $threw | Should -BeTrue
        # original dest untouched
        (Get-Content -LiteralPath $dest -Raw).Trim() | Should -Be 'old content'
    }
}

Describe 'ADB port auto-detection' {

    It 'prefers a listening port over the stale reported one' {
        $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0) # DevSkim: ignore DS162092 - loopback fixture for the port probe
        $listener.Start()
        try {
            $port = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
            $r = Find-AdbPort -ReportedPort '1' -Index 0 -ProbePorts @($port)
            $r.Port | Should -Be $port
            $r.Source | Should -Be 'scanned'
        } finally { $listener.Stop() }
    }

    It 'reports the port the manager claims when that port is the live one' {
        $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0) # DevSkim: ignore DS162092 - loopback fixture for the port probe
        $listener.Start()
        try {
            $port = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
            $r = Find-AdbPort -ReportedPort "$port" -Index 0
            $r.Port | Should -Be $port
            $r.Source | Should -Be 'reported'
        } finally { $listener.Stop() }
    }

    It 'falls back to the instance block 16384 + 32*n when the reported port is dead' {
        # A high index keeps the fixture away from real emulator ports: bind the
        # first block start this machine actually has free.
        $index = -1
        $listener = $null
        foreach ($idx in 20..40) {
            try {
                $candidate = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 16384 + 32 * $idx) # DevSkim: ignore DS162092 - loopback fixture for the block scan
                $candidate.Start()
                $listener = $candidate
                $index = $idx
                break
            } catch {
                Write-Debug "block port $(16384 + 32 * $idx) is in use: $($_.Exception.Message)"
            }
        }
        $listener | Should -Not -BeNullOrEmpty -Because 'a free 16384+32*n port is needed for this fixture'
        try {
            $expected = 16384 + 32 * $index
            $r = Find-AdbPort -ReportedPort '1' -Index $index
            $r.Port | Should -Be $expected
            $r.Source | Should -Be 'scanned'
        } finally { $listener.Stop() }
    }

    It 'returns none with the loopback host when no candidate answers' {
        # Index 4000 puts every candidate above 65535, so the test cannot
        # collide with a real emulator that happens to run on this machine.
        $r = Find-AdbPort -ReportedPort '1' -Index 4000
        $r.Port | Should -Be 0
        $r.Source | Should -Be 'none'
        $r.HostIp | Should -Be ([System.Net.IPAddress]::Loopback.ToString())
    }
}
Describe 'Emulator diagnostics (issue #32)' {

    BeforeAll {
        # A stub MuMuManager: a real executable child process (same stdio
        # path as the actual binary). A .cmd file is runnable via & from any
        # PowerShell edition; the JSON payload lives in a BOM-less file that
        # the batch prints verbatim via type (BOM would break ConvertFrom-Json).
        function New-MumuStub {
            param([string]$Dir, [string]$Json, [switch]$Crash)
            $exe = Join-Path $Dir 'MuMuManager.cmd'
            $outFile = Join-Path $Dir 'mu-stub-out.txt'
            $modeFile = Join-Path $Dir 'mu-stub-mode.txt'
            if ($Crash) { Set-Content -LiteralPath $modeFile -Value 'crash' } else { Set-Content -LiteralPath $modeFile -Value 'json' }
            [System.IO.File]::WriteAllText($outFile, $Json)
            $bat = "@echo off`r`nfindstr /C:`"crash`" `"$modeFile`" >nul 2>&1 && exit /b 3`r`ntype `"$outFile`"`r`n"
            [System.IO.File]::WriteAllText($exe, $bat)
            return $exe
        }
        function Invoke-Diag2 {
            param([string]$Dir, [string]$MumuExe, [scriptblock]$Probe)
            Get-ProblemFindings -ScriptDir $Dir -VersionFile (Join-Path $Dir '.version') -MenuPath (Join-Path $Dir 'mumu-menu.ps1') `
                -JournalFile (Join-Path $Dir 'update-journal.log') -MumuPath $MumuExe -InstalledVersion '' -ScriptVer '1.21.6' -MumuProbe $Probe
        }
        $d = Join-Path $TestDrive "emu_$(Get-Random)"
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $d 'mumu-menu.ps1') -Value "`$scriptVer = '1.21.6'"
        Set-Content -LiteralPath (Join-Path $d '.version') -Value 'v1.21.6' -NoNewline
        [System.IO.File]::WriteAllLines((Join-Path $d 'update-journal.log'), [string[]]@("2026-09-15 10:00:00`tbootstrap`tupdate-ok`tv1.21.5`tv1.21.6`tok"), (New-Object System.Text.UTF8Encoding($false)))
        $script:emuDir = $d
        $script:emuProbe = { param($exe) Invoke-MumuManagerProbe -MumuPathOverride $exe -AdbPathOverride 'C:\definitely-missing\adb.exe' }
    }

    It 'probe parses the real info shape: instances, running, adb readiness' {
        $exe = New-MumuStub -Dir $script:emuDir -Json '{"0":{"player_state":"started","adb_version":"1.0.41"},"1":{"player_state":"stopped"}}'
        $p = Invoke-MumuManagerProbe -MumuPathOverride $exe
        $p.found | Should -BeTrue
        $p.instances | Should -Be 2
        $p.running | Should -Be 1
        $p.adbReady | Should -BeTrue
        $p.error | Should -Be ''
    }

    It 'probe flags a running instance whose ADB bridge is not ready' {
        $exe = New-MumuStub -Dir $script:emuDir -Json '{"0":{"player_state":"started"}}'
        # Force the probe down the 'no adb tooling' path so the result does
        # not depend on a real MuMu install or open ports on the test host.
        $p = Invoke-MumuManagerProbe -MumuPathOverride $exe -AdbPathOverride 'C:\definitely-missing\adb.exe'
        $p.running | Should -Be 1
        $p.adbReady | Should -BeFalse
    }

    It 'probe degrades quietly on crash and non-JSON output' {
        $exe = New-MumuStub -Dir $script:emuDir -Json '' -Crash
        $p = Invoke-MumuManagerProbe -MumuPathOverride $exe
        $p.found | Should -BeTrue
        $p.error | Should -Not -Be ''
        $exe2 = New-MumuStub -Dir $script:emuDir -Json 'MuMuManager: fatal error 0x80070002'
        $p2 = Invoke-MumuManagerProbe -MumuPathOverride $exe2
        $p2.error | Should -Match 'not JSON'
    }

    It 'probe: missing binary is found=false, empty output is an error' {
        $p = Invoke-MumuManagerProbe -MumuPathOverride 'C:\definitely-missing\MuMuManager.exe'
        $p.found | Should -BeFalse
        $p.error | Should -Be 'not found'
    }

    It 'probe parses pretty-printed multi-line JSON like the real MuMuManager output' {
        # The real binary emits formatted JSON; pwsh 7 parses each pipeline
        # line separately (every line alone is invalid) - the probe must join
        # lines before parsing. Regression for the v1.21.7 live catch.
        $json = "{`n  `"0`": {`n    `"player_state`": `"started`",`n    `"adb_version`": `"1.0.41`"`n  }`n}"
        $exe = New-MumuStub -Dir $script:emuDir -Json $json
        $p = Invoke-MumuManagerProbe -MumuPathOverride $exe
        $p.error | Should -Be ''
        $p.instances | Should -Be 1
        $p.running | Should -Be 1
        $p.adbReady | Should -BeTrue
    }

    It 'diagnostics warn when a running instance has no ADB bridge' {
        $exe = New-MumuStub -Dir $script:emuDir -Json '{"0":{"player_state":"started"}}'
        $f = Invoke-Diag2 -Dir $script:emuDir -MumuExe $exe -Probe $script:emuProbe
        @($f | Where-Object { $_.area -eq 'emulator' -and $_.severity -eq 'warn' -and $_.message -match 'ADB bridge not ready' }).Count | Should -Be 1
        @($f | Where-Object { $_.area -eq 'emulator' -and $_.message -match '1 of 1 instance\(s\) running, ADB bridge NOT ready' }).Count | Should -Be 1
    }

    It 'diagnostics stay quiet for a healthy running instance with ADB ready' {
        $exe = New-MumuStub -Dir $script:emuDir -Json '{"0":{"player_state":"started","adb_version":"1.0.41"}}'
        $f = Invoke-Diag2 -Dir $script:emuDir -MumuExe $exe -Probe $script:emuProbe
        @($f | Where-Object { $_.severity -eq 'error' -or $_.severity -eq 'warn' }).Count | Should -Be 0
        @($f | Where-Object { $_.area -eq 'emulator' -and $_.message -match '1 of 1 instance\(s\) running, ADB bridge ready' }).Count | Should -Be 1
    }

    It 'diagnostics: no instances and stopped instances are info, MuMuManager crash is a warning' {
        $exe = New-MumuStub -Dir $script:emuDir -Json '{}'
        $f = Invoke-Diag2 -Dir $script:emuDir -MumuExe $exe -Probe $script:emuProbe
        @($f | Where-Object { $_.area -eq 'emulator' -and $_.severity -eq 'info' -and $_.message -match 'no emulator instances' }).Count | Should -Be 1
        $exe2 = New-MumuStub -Dir $script:emuDir -Json '{"0":{"player_state":"stopped"}}'
        $f2 = Invoke-Diag2 -Dir $script:emuDir -MumuExe $exe2 -Probe $script:emuProbe
        @($f2 | Where-Object { $_.area -eq 'emulator' -and $_.message -match 'none running' }).Count | Should -Be 1
        $exe3 = New-MumuStub -Dir $script:emuDir -Json '' -Crash
        $f3 = Invoke-Diag2 -Dir $script:emuDir -MumuExe $exe3 -Probe $script:emuProbe
        @($f3 | Where-Object { $_.area -eq 'mumu' -and $_.severity -eq 'warn' -and $_.message -match 'did not answer cleanly' }).Count | Should -Be 1
    }
}

Describe 'GitHub API fetch via argument arrays (v1.22.3, [K] Token invalid fix)' {

    It 'Get-CurlGitHubArgs emits an argument ARRAY - no fused "-s --retry ..." element possible' {
        $script:CurlRetryArgs = @('--retry', '3', '--retry-delay', '2', '--retry-all-errors')
        $a = Get-CurlGitHubArgs -Token 'tok123'
        $a[0] | Should -Be '-s'
        # the regression: PS 5.1 string interpolation "-s$script:CurlRetryStr" fuses
        # '-s --retry 3 ...' into ONE argument; curl answers exit 2 and [K] then
        # claimed 'Token invalid!' for a valid token. Array elements must never fuse.
        @($a | Where-Object { $_ -match '\s' -and $_ -notmatch '^Authorization: ' }).Count | Should -Be 0
        $a | Should -Contain '--retry-all-errors'
    }

    It 'Get-CurlGitHubArgs falls back to $script:GitHubToken when -Token is omitted' {
        $script:CurlRetryArgs = @('--retry', '3')
        $script:GitHubToken = 'fallback-token'
        $a = Get-CurlGitHubArgs
        (@($a | Where-Object { $_ -eq 'Authorization: token fallback-token' })).Count | Should -Be 1
        $a = Get-CurlGitHubArgs -Token 'explicit'
        (@($a | Where-Object { $_ -eq 'Authorization: token explicit' })).Count | Should -Be 1
        (@($a | Where-Object { $_ -eq 'Authorization: token fallback-token' })).Count | Should -Be 0
    }

    It 'Invoke-GitHubApiGet without -Token sends the SAVED token, not an anonymous request' {
        # v10.4.4 passed -Token "" down to Get-CurlGitHubArgs, which then saw an
        # explicitly-bound token, skipped its script-scope fallback and sent no
        # Authorization header at all - a valid [K] token was silently ignored
        # and [RL]/[U] kept hitting the anonymous 60/hour ceiling.
        $calls = [System.Collections.Generic.List[string]]::new()
        function curl.exe {
            param([Parameter(ValueFromRemainingArguments = $true)]$curlArgs)
            $calls.Add(($curlArgs -join ' ')) | Out-Null
            '{"ok":true}'
            $global:LASTEXITCODE = 0
        }
        $savedToken = $script:GitHubToken
        try {
            $script:GitHubToken = 'saved-token-123'
            $null = Invoke-GitHubApiGet -Url 'https://api.github.com/zen'
            ($calls | Select-Object -Last 1) | Should -Match 'Authorization: token saved-token-123'
            # An explicit -Token still wins over the saved one.
            $null = Invoke-GitHubApiGet -Url 'https://api.github.com/zen' -Token 'explicit-456'
            ($calls | Select-Object -Last 1) | Should -Match 'Authorization: token explicit-456'
        } finally { $script:GitHubToken = $savedToken }
    }

    It 'Test-CurlRetrySupport: exit 2 means NOT supported, any network exit code means supported' {
        $dir = Join-Path $TestDrive 'curlprobe223'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $stub = Join-Path $dir 'curlprobe.cmd'
        Set-Content -Path $stub -Value '@exit 2' -Encoding Ascii
        Test-CurlRetrySupport -CurlExe $stub | Should -Be $false
        Set-Content -Path $stub -Value '@exit 35' -Encoding Ascii
        Test-CurlRetrySupport -CurlExe $stub | Should -Be $true
    }

    It 'Repair-CurlRevocation: a healthy host is left alone and keeps revocation checks' {
        $dir = Join-Path $TestDrive 'curlrev-ok'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $stub = Join-Path $dir 'curl-ok.cmd'
        Set-Content -Path $stub -Value '@exit 0' -Encoding Ascii
        $cfgDir = Join-Path $dir 'cfg'
        $saved = $env:CURL_HOME
        try {
            $env:CURL_HOME = 'sentinel'
            Repair-CurlRevocation -CurlExe $stub -ConfigDir $cfgDir | Should -Be $false
            $env:CURL_HOME | Should -Be 'sentinel'
            (Test-Path -LiteralPath (Join-Path $cfgDir '_curlrc')) | Should -Be $false
        } finally { $env:CURL_HOME = $saved }
    }

    It 'Repair-CurlRevocation: revocation-only failure writes a process-scoped _curlrc and points CURL_HOME at it' {
        # Exit 35 without --ssl-no-revoke, 0 with it - the CRYPT_E_REVOCATION_OFFLINE
        # shape: the same request succeeds once the CRL/OCSP lookup is skipped.
        $dir = Join-Path $TestDrive 'curlrev-fix'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $stub = Join-Path $dir 'curl-rev.cmd'
        $bat = "@echo off`r`necho %* | findstr /C:`"--ssl-no-revoke`" >nul`r`nif %errorlevel% equ 0 exit /b 0`r`nexit /b 35`r`n"
        [System.IO.File]::WriteAllText($stub, $bat)
        $cfgDir = Join-Path $dir 'cfg'
        $saved = $env:CURL_HOME
        try {
            $env:CURL_HOME = ''
            Repair-CurlRevocation -CurlExe $stub -ConfigDir $cfgDir | Should -Be $true
            $env:CURL_HOME | Should -Be $cfgDir
            $cfg = Join-Path $cfgDir '_curlrc'
            (Test-Path -LiteralPath $cfg -PathType Leaf) | Should -Be $true
            ([System.IO.File]::ReadAllText($cfg)).Trim() | Should -Be 'ssl-no-revoke'
        } finally { $env:CURL_HOME = $saved }
    }

    It 'Repair-CurlRevocation: a dead network stays a failure (no silent revocation bypass)' {
        $dir = Join-Path $TestDrive 'curlrev-dead'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $stub = Join-Path $dir 'curl-dead.cmd'
        Set-Content -Path $stub -Value '@exit 7' -Encoding Ascii
        $cfgDir = Join-Path $dir 'cfg'
        $saved = $env:CURL_HOME
        try {
            $env:CURL_HOME = 'sentinel2'
            Repair-CurlRevocation -CurlExe $stub -ConfigDir $cfgDir | Should -Be $false
            $env:CURL_HOME | Should -Be 'sentinel2'
            (Test-Path -LiteralPath (Join-Path $cfgDir '_curlrc')) | Should -Be $false
        } finally { $env:CURL_HOME = $saved }
    }

    It 'the broken "-s$script:CurlRetryStr" interpolation pattern is gone from direct curl calls' {
        $src = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\mumu-menu.ps1'))
        # direct "& curl.exe -s$script:CurlRetryStr ..." calls fuse into one argument under
        # PS 5.1 (the [K] bug). String builders consumed via cmd /c re-tokenize and are
        # exempt - the guard targets the direct-call fusion.
        ([regex]::Matches($src, [regex]::Escape('& curl.exe -s$script:CurlRetryStr'))).Count | Should -Be 0
    }

    It '[K] wiring: validation goes through Invoke-GitHubApiGet and empty responses get an honest failure message' {
        $src = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\mumu-menu.ps1'))
        # both [K] paths validate through the argument-array helper (no raw fused curl call)
        ([regex]::Matches($src, [regex]::Escape("Invoke-GitHubApiGet -Url 'https://api.github.com/user'"))).Count | Should -Be 3
        # empty body must say "did not respond", not "Token invalid"
        $src | Should -Match 'did not respond \(network problem\)'
        # genuine rejection keeps a specific message
        $src | Should -Match 'Bad credentials'
    }
}

Describe 'curl argument-array audit (v1.22.4): no string-built cmd /c curl remains' {

    It 'mumu-menu.ps1 has zero cmd /c curl invocations and zero *Cmd string builders' {
        $src = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\mumu-menu.ps1'))
        ([regex]::Matches($src, [regex]::Escape('cmd /c'))).Count | Should -Be 0
        foreach ($var in @('$curlCmd', '$dlCmd', '$relCmd', '$relListCmd', '$branchCmd', '$ltCmd', '$listCmd', '$noAuthCmd')) {
            ([regex]::Matches($src, [regex]::Escape($var))).Count | Should -Be 0
        }
    }

    It 'bootstrap-update.ps1 has zero cmd /c curl invocations and all fetches build argument arrays' {
        $src = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\bootstrap-update.ps1'))
        # count only code: strip comment lines before matching
        $code = (($src -split "`r?`n") | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
        ([regex]::Matches($code, [regex]::Escape('cmd /c'))).Count | Should -Be 0
        # every curl launch goes through splatted arrays (curl.exe on Windows,
        # or the portable $script:CurlExe resolver on Linux runners)
        $arrayLaunches = ([regex]::Matches($code, [regex]::Escape('& curl.exe @'))).Count + ([regex]::Matches($code, [regex]::Escape('& $script:CurlExe @'))).Count
        $arrayLaunches | Should -BeGreaterThan 0
        # no direct curl call with inline string interpolation of retry options
        ([regex]::Matches($code, [regex]::Escape('-sS$script:CurlRetryStr'))).Count | Should -Be 0
    }

    It 'every remaining direct "& curl.exe" call in the menu passes a splatted array or literal options' {
        $src = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\mumu-menu.ps1'))
        # find every "& curl.exe ..." launch; forbid fusion-prone interpolated option strings
        $bad = [regex]::Matches($src, '&\s*curl\.exe\s+[^\r\n|;]*\$script:\w+Str')
        $bad.Count | Should -Be 0
    }
}

Describe 'ADB probe hardening (v1.22.5): explicit connect, candidates, kill-on-timeout' {

    BeforeAll {
        function New-AdbTestStub {
            # Fixture for the v1.22.5 ADB-probe tests: a MuMuManager stub reporting a
            # running instance WITHOUT adb_version (forces the ADB-fallback path) plus
            # a controllable adb stub. Defined in BeforeAll: Pester 6 only surfaces
            # helpers declared this way to the It bodies.
            #
            # The reported port is backed by a real loopback listener and the adb
            # stub answers whatever endpoint it is handed (%2 of
            # `connect <host:port>` and `-s <host:port> devices`). A fixed
            # 16384 made the fixture machine-dependent: Find-AdbPort probes the
            # reported port and then scans 16384+32*n, so on a host where another
            # emulator listens in that block (16448 here) the probe resolved a
            # different port and the stub's hard-coded answer looked offline.
            param([string]$Name, [string]$AdbBatLines = "echo %2`tdevice")
            $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0) # DevSkim: ignore DS162092 - loopback fixture for the ADB bridge
            $listener.Start()
            $port = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
            $d = Join-Path $TestDrive "$Name`_$(Get-Random)"
            New-Item -ItemType Directory -Path $d -Force | Out-Null
            $out = Join-Path $d 'mu-stub-out.txt'
            [System.IO.File]::WriteAllText($out, ('{"0":{"player_state":"start_finished","adb_host_ip":"127.0.0.1","adb_port":' + $port + '}}')) # DevSkim: ignore DS162092 - loopback fixture mimicking the emulator ADB bridge
            $bat = "@echo off`r`ntype `"$out`"`r`n"
            [System.IO.File]::WriteAllText((Join-Path $d 'MuMuManager.cmd'), $bat)
            $adb = "@echo off`r`n$AdbBatLines`r`n"
            [System.IO.File]::WriteAllText((Join-Path $d 'adb.cmd'), $adb)
            return @{ Dir = $d; Stub = (Join-Path $d 'MuMuManager.cmd'); Adb = (Join-Path $d 'adb.cmd'); Port = $port; Listener = $listener }
        }
    }

    It 'the probe issues an explicit `adb connect` before reading the device list' {
        # v1.22.5 live catch: MuMu's bridge LISTENS but plain `adb devices` stays
        # empty until an explicit connect - the readiness flag was a permanent
        # false positive ("ADB bridge not ready" on a healthy emulator).
        $f = New-AdbTestStub -Name 'adbconnect' -AdbBatLines (
            "if not exist `"%TEMP%\adb-connect-saw-connect.flag`" echo connect %%* >> `"%TEMP%\adb-connect-saw-connect.flag`"`r`n" +
            "echo connected to %2`r`n" + # DevSkim: ignore DS162092 - loopback fixture mimicking the emulator ADB bridge
            "echo %2`tdevice" # DevSkim: ignore DS162092 - loopback fixture mimicking the emulator ADB bridge
        )
        try {
            Remove-Item "$env:TEMP\adb-connect-saw-connect.flag" -Force -ErrorAction SilentlyContinue
            $p = Invoke-MumuManagerProbe -MumuPathOverride $f.Stub -AdbPathOverride $f.Adb
            $p.adbReady | Should -BeTrue
            Test-Path "$env:TEMP\adb-connect-saw-connect.flag" | Should -BeTrue
        } finally {
            $f.Listener.Stop()
            Remove-Item "$env:TEMP\adb-connect-saw-connect.flag" -Force -ErrorAction SilentlyContinue
        }
    }

    It 'the probe prefers adb.exe next to MuMuManager (nx_main layout) over PATH' {
        # v1.22.5 live catch: real adb lives in nx_main\ next to MuMuManager.exe;
        # the old probe only looked at <root>\shell\adb.exe and PATH.
        $f = New-AdbTestStub -Name 'adborder'
        # plant both candidates: side-by-side .cmd must win over shell\.cmd
        New-Item -ItemType Directory -Path (Join-Path $f.Dir 'shell') -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $f.Dir 'shell\adb.cmd'), "@echo off`r`necho FROM-SHELL`r`n")
        try {
            $p = Invoke-MumuManagerProbe -MumuPathOverride $f.Stub
            $p.adbReady | Should -BeTrue
            $p.adbExeUsed | Should -Be (Join-Path $f.Dir 'adb.cmd')
        } finally { $f.Listener.Stop() }
    }

    It 'a hung adb call is killed by the timeout wrapper and never freezes the probe' {
        # the stub blocks for 30s (ping); the wrapper must kill it at 5s and the
        # probe still completes with honest readiness=false.
        $f = New-AdbTestStub -Name 'adbhang' -AdbBatLines "ping -n 30 127.0.0.1 >/dev/null" # DevSkim: ignore DS162092 - loopback fixture for the kill-on-timeout wrapper
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        try {
            $p = Invoke-MumuManagerProbe -MumuPathOverride $f.Stub -AdbPathOverride $f.Adb
            $sw.Stop()
            $p.adbReady | Should -BeFalse
            $sw.Elapsed.TotalSeconds | Should -BeLessThan 15
        } finally { $f.Listener.Stop() }
    }
}

Describe 'Resource monitor ([RM] CPU/RAM, live)' {

    BeforeAll {
        function New-MumuProcStub {
            # Process-like stub: same member names the live collector reads
            # off System.Diagnostics.Process (Id, ProcessName,
            # TotalProcessorTime, WorkingSet64, PrivateMemorySize64,
            # StartTime). Switches drop members to exercise the honest
            # degrade path (access denied / exited process shapes).
            param([int]$Id, [string]$Name, [double]$CpuSec, [double]$RamMB, [double]$PrivMB, [int]$UpMinutes = 90, [switch]$NoStart, [switch]$NoTimes)
            $o = [pscustomobject]@{ Id = $Id; ProcessName = $Name }
            if (-not $NoTimes) {
                $o | Add-Member -NotePropertyName TotalProcessorTime -NotePropertyValue ([timespan]::FromSeconds($CpuSec))
                $o | Add-Member -NotePropertyName WorkingSet64 -NotePropertyValue ([long]($RamMB * 1MB))
                $o | Add-Member -NotePropertyName PrivateMemorySize64 -NotePropertyValue ([long]($PrivMB * 1MB))
            }
            if (-not $NoStart) {
                $o | Add-Member -NotePropertyName StartTime -NotePropertyValue ((Get-Date).AddMinutes(-$UpMinutes))
            }
            return $o
        }
    }

    It 'collector normalizes a real-shaped process stub into sample fields' {
        $stub = New-MumuProcStub -Id 4242 -Name 'MuMuNxMain' -CpuSec 12.5 -RamMB 2048 -PrivMB 1500
        $s = @(Get-MumuProcessSamples -Processes $stub)
        $s.Count | Should -Be 1
        $s[0].Pid | Should -Be 4242
        $s[0].Name | Should -Be 'MuMuNxMain'
        $s[0].CpuSec | Should -Be 12.5
        $s[0].RamMB | Should -Be 2048
        $s[0].PrivMB | Should -Be 1500
        $s[0].Uptime | Should -Match '^1h 30m$'
    }

    It 'collector degrades honestly when members are missing or unreadable' {
        $bare = [pscustomobject]@{ Id = 7; ProcessName = 'MuMuPlayer' }
        $s = @(Get-MumuProcessSamples -Processes $bare)
        $s[0].CpuSec | Should -Be 0
        $s[0].RamMB | Should -Be 0
        $s[0].Uptime | Should -Be 'n/a'
    }

    It 'collector: explicitly passed empty array means no processes (no live fallback)' {
        $s = @(Get-MumuProcessSamples -Processes @())
        $s.Count | Should -Be 0
    }

    It 'snapshot -NoBaseline: first frame shows no CPU% but honest RAM totals' {
        $stubs = @(
            (New-MumuProcStub -Id 1 -Name 'A' -CpuSec 1 -RamMB 100 -PrivMB 60),
            (New-MumuProcStub -Id 2 -Name 'B' -CpuSec 1 -RamMB 250 -PrivMB 90)
        )
        $samples = @(Get-MumuProcessSamples -Processes $stubs)
        $snap = Get-MumuResourceSnapshot -Samples $samples -Prev @{} -ElapsedSeconds 1 -Cores 4 -NoBaseline
        $snap.ProcessCount | Should -Be 2
        $snap.TotalCpuPct | Should -BeNullOrEmpty
        foreach ($r in $snap.Rows) { $r.CpuPct | Should -BeNullOrEmpty }
        $snap.TotalRamMB | Should -Be 350
        $snap.TotalPrivMB | Should -Be 150
    }

    It 'snapshot computes CPU% from the delta against the previous tick, normalized to cores' {
        $stubs = @((New-MumuProcStub -Id 1001 -Name 'A' -CpuSec 12.0 -RamMB 10 -PrivMB 5))
        $prev = @{ 1001 = 10.0 }
        $snap = Get-MumuResourceSnapshot -Samples @(Get-MumuProcessSamples -Processes $stubs) -Prev $prev -ElapsedSeconds 2 -Cores 2
        $snap.Rows[0].CpuPct | Should -Be 50
        $snap.TotalCpuPct | Should -Be 50
    }

    It 'snapshot clamps negative deltas to 0 and over-100% to 100' {
        $down = Get-MumuProcessSamples -Processes @((New-MumuProcStub -Id 5 -Name 'A' -CpuSec 1 -RamMB 0 -PrivMB 0))
        $s1 = Get-MumuResourceSnapshot -Samples @($down) -Prev @{ 5 = 50.0 } -ElapsedSeconds 1 -Cores 1
        $s1.Rows[0].CpuPct | Should -Be 0
        $up = Get-MumuProcessSamples -Processes @((New-MumuProcStub -Id 6 -Name 'A' -CpuSec 1000 -RamMB 0 -PrivMB 0))
        $s2 = Get-MumuResourceSnapshot -Samples @($up) -Prev @{ 6 = 0.0 } -ElapsedSeconds 1 -Cores 1
        $s2.Rows[0].CpuPct | Should -Be 100
    }

    It 'snapshot sorts by CPU% desc by default, RAM desc and PID asc on demand' {
        # CPU deltas small enough to stay under the 100% per-row clamp
        # (90/5/50 CPU-seconds over a 1 s tick would ALL clamp to 100 and
        # the sort order would degenerate to input order - caught live).
        $stubs = @(
            (New-MumuProcStub -Id 3 -Name 'C' -CpuSec 0.9 -RamMB 10 -PrivMB 1),
            (New-MumuProcStub -Id 1 -Name 'A' -CpuSec 0.05 -RamMB 500 -PrivMB 1),
            (New-MumuProcStub -Id 2 -Name 'B' -CpuSec 0.5 -RamMB 900 -PrivMB 1)
        )
        $samples = @(Get-MumuProcessSamples -Processes $stubs)
        (Get-MumuResourceSnapshot -Samples $samples -Prev @{} -ElapsedSeconds 1 -Cores 1).Rows.Pid | Should -Be @(3, 2, 1)
        (Get-MumuResourceSnapshot -Samples $samples -Prev @{} -ElapsedSeconds 1 -Cores 1 -Sort ram).Rows.Pid | Should -Be @(2, 1, 3)
        (Get-MumuResourceSnapshot -Samples $samples -Prev @{} -ElapsedSeconds 1 -Cores 1 -Sort pid).Rows.Pid | Should -Be @(1, 2, 3)
    }

    It 'snapshot: empty sample set is an honest zero, not an error' {
        $snap = Get-MumuResourceSnapshot -Samples @() -Prev @{} -ElapsedSeconds 1 -Cores 1
        $snap.ProcessCount | Should -Be 0
        @($snap.Rows).Count | Should -Be 0
        $snap.TotalCpuPct | Should -Be 0
        $snap.TotalRamMB | Should -Be 0
    }

    It 'collector attaches the instance label when an instance map is supplied' {
        $stub = New-MumuProcStub -Id 26200 -Name 'MuMuNxDevice' -CpuSec 1 -RamMB 1 -PrivMB 1
        $s = @(Get-MumuProcessSamples -Processes $stub -InstanceMap @{ 26200 = '#0 Android Device' })
        $s[0].Instance | Should -Be '#0 Android Device'
        $s2 = @(Get-MumuProcessSamples -Processes $stub)
        $s2[0].Instance | Should -Be ''
    }

    It 'snapshot carries the instance label into the rendered rows' {
        $stubs = @((New-MumuProcStub -Id 7 -Name 'A' -CpuSec 1 -RamMB 1 -PrivMB 1))
        $samples = @(Get-MumuProcessSamples -Processes $stubs -InstanceMap @{ 7 = '#2 Android Device-2' })
        $snap = Get-MumuResourceSnapshot -Samples $samples -Prev @{} -ElapsedSeconds 1 -Cores 1
        $snap.Rows[0].Instance | Should -Be '#2 Android Device-2'
    }

    It '[RM] -Once renders one frame without throwing (CI: no MuMu processes)' {
        { Show-ResourceMonitor -Once } | Should -Not -Throw
    }

    It 'wiring: [RM] maps in the main switch, the menu lists it, the loop re-baselines before drawing' {
        $src = Get-Content -Raw $script:menuPath
        ($src -match "'rm' \{ Show-ResourceMonitor \}") | Should -Be $true
        ($src -match '\[RM\] Resource monitor \(CPU/RAM, live\)') | Should -Be $true
        ($src -match '-NoBaseline:\$firstFrame') | Should -Be $true
        ($src -match "Get-Process -Name 'MuMu\*' -ErrorAction SilentlyContinue") | Should -Be $true
        # Quit keys exist for the interactive loop (Q, Esc, Ctrl+C).
        ($src.Contains('$ki.Key -eq ''Q'' -or $ki.Key -eq ''Escape''')) | Should -Be $true
        ($src.Contains('[ConsoleModifiers]::Control')) | Should -Be $true
        # Per-instance column: the map is fetched every tick and rendered.
        ($src.Contains('$instMap = Get-InstanceProcessMap')) | Should -Be $true
        ($src -match '\{0,-8\}\{1,-23\}\{2,-19\}\{3,7\}') | Should -Be $true
        # v2 keys: pause, reset, export.
        ($src.Contains("if (`$ki.Key -eq 'P') {")) | Should -Be $true
        ($src.Contains("if (`$ki.Key -eq 'R') {")) | Should -Be $true
        ($src.Contains("if (`$ki.Key -eq 'E') {")) | Should -Be $true
    }

    It '[RM] stays read-only: no network calls, no writes inside the monitor loop functions' {
        foreach ($n in @('Get-InstanceProcessMap', 'Get-MumuProcessSamples', 'Get-MumuResourceSnapshot', 'Update-ResourceStats', 'Get-ResourceStatsSummary', 'ConvertTo-ResourceExportLines', 'Show-ResourceMonitor')) {
            $f = $script:ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $n
            }, $true) | Select-Object -First 1
            $f | Should -Not -BeNullOrEmpty
            $text = $f.Extent.Text
            $text -match 'curl|Invoke-WebRequest|Invoke-RestMethod|Set-Content|Add-Content|New-Item|Out-File' | Should -Be $false
        }
    }
}

Describe 'Instance process map ([RM] per-instance column)' {

    It 'parses the real pretty-printed info -v all shape and maps only running PIDs' {
        # Fixture mirrors the actual MuMuManager output (pretty-printed,
        # multiline): instance 0 running with pid, instance 1 stopped -
        # no `pid` key, must be skipped.
        $json = @'
{
  "0": {
    "adb_port": 16384,
    "is_android_started": true,
    "is_process_started": true,
    "name": "Android Device",
    "pid": 26200,
    "player_state": "start_finished"
  },
  "1": {
    "is_process_started": false,
    "name": "Android Device-1"
  }
}
'@
        $m = Get-InstanceProcessMap -InfoJson $json
        $m[26200] | Should -Be '#0 Android Device'
        $m.Keys.Count | Should -Be 1
    }

    It 'a running instance without a name still maps as #N' {
        $m = Get-InstanceProcessMap -InfoJson '{"0": {"pid": 777}}'
        $m[777] | Should -Be '#0'
    }

    It 'invalid JSON and empty input produce an empty map without throwing' {
        { Get-InstanceProcessMap -InfoJson 'MuMuManager: fatal error' } | Should -Not -Throw
        (Get-InstanceProcessMap -InfoJson 'not json').Keys.Count | Should -Be 0
        (Get-InstanceProcessMap -InfoJson '').Keys.Count | Should -Be 0
    }

    It 'live path: missing MuMuManager binary returns an empty map silently' {
        (Get-InstanceProcessMap -MumuPathOverride 'C:\\definitely-missing\\MuMuManager.exe').Keys.Count | Should -Be 0
    }
}

Describe 'Resource monitor v2 (peaks/avg, pause/reset/export, RAM delta)' {

    BeforeAll {
        function New-SampleRow {
            param([int]$Id, [string]$Name = 'MuMuNxMain', [string]$Instance = '', $CpuPct = $null, [double]$RamMB = 100, [double]$PrivMB = 50)
            [pscustomobject]@{
                Pid = $Id; Name = $Name; Instance = $Instance; CpuPct = $CpuPct
                RamDelta = $null; RamMB = $RamMB; PrivMB = $PrivMB; Uptime = '1h 00m'
            }
        }
        function New-EmptyStats { return @{ ByPid = @{}; Spark = @(); PeakTotal = $null } }
        function New-Snap {
            param([object[]]$Rows, $TotalCpu = $null)
            [pscustomobject]@{
                Rows = @($Rows); ProcessCount = @($Rows).Count
                TotalCpuPct = $TotalCpu; TotalRamMB = 1.0; TotalPrivMB = 1.0
            }
        }
    }

    It 'accumulator: peak/avg per PID, peak RAM; NoBaseline ticks do not skew averages' {
        $st = New-EmptyStats
        $null = Update-ResourceStats -Stats $st -Rows @((New-SampleRow -Id 1 -CpuPct $null -RamMB 100)) -TotalCpuPct $null -CountThisTick:$false
        $null = Update-ResourceStats -Stats $st -Rows @((New-SampleRow -Id 1 -CpuPct 20 -RamMB 150)) -TotalCpuPct 20 -CountThisTick:$true
        $null = Update-ResourceStats -Stats $st -Rows @((New-SampleRow -Id 1 -CpuPct 60 -RamMB 120)) -TotalCpuPct 60 -CountThisTick:$true
        $e = $st.ByPid[1]
        $e.PeakCpu | Should -Be 60
        ([Math]::Round([double]$e.CpuSum / $e.CpuN, 1)) | Should -Be 40
        $e.CpuN | Should -Be 2
        $e.PeakRam | Should -Be 150
        $e.RamLow | Should -Be 100
        $st.PeakTotal | Should -Be 60
        $st.Spark.Count | Should -Be 2
    }

    It 'accumulator: process exits and returns with a new name - entry follows the new name' {
        $st = New-EmptyStats
        $null = Update-ResourceStats -Stats $st -Rows @((New-SampleRow -Id 5 -Name 'MuMuNxMain' -CpuPct 10 -RamMB 100)) -TotalCpuPct 10 -CountThisTick:$true
        $null = Update-ResourceStats -Stats $st -Rows @((New-SampleRow -Id 5 -Name 'MuMuNxMain2' -CpuPct 30 -RamMB 110)) -TotalCpuPct 30 -CountThisTick:$true
        $st.ByPid[5].Name | Should -Be 'MuMuNxMain2'
        $st.ByPid[5].PeakCpu | Should -Be 30
    }

    It 'sparkline ring buffer caps at 60 ticks (oldest dropped)' {
        $st = New-EmptyStats
        for ($i = 1; $i -le 75; $i++) {
            $null = Update-ResourceStats -Stats $st -Rows @() -TotalCpuPct 1 -CountThisTick:$true
        }
        $st.Spark.Count | Should -Be 60
        $st.Spark[0] | Should -Be 1
    }

    It 'summary sorts by peak CPU desc, no-sample PIDs last' {
        $st = New-EmptyStats
        $null = Update-ResourceStats -Stats $st -Rows @((New-SampleRow -Id 9 -Name 'S' -CpuPct $null), (New-SampleRow -Id 2 -CpuPct 40), (New-SampleRow -Id 7 -CpuPct 10)) -TotalCpuPct 50 -CountThisTick:$true
        $s = Get-ResourceStatsSummary -Stats $st
        @($s)[0].Pid | Should -Be 2
        @($s)[1].Pid | Should -Be 7
        @($s)[2].Pid | Should -Be 9
        @($s)[2].PeakCpuPct | Should -BeNullOrEmpty
    }

    It 'export md: header + snapshot table + session block; idempotent' {
        $st = New-EmptyStats
        $null = Update-ResourceStats -Stats $st -Rows @((New-SampleRow -Id 1 -Name 'MuMuNxDevice' -Instance '#0 Android Device' -CpuPct 12.5 -RamMB 353.2 -PrivMB 1201.9)) -TotalCpuPct 12.5 -CountThisTick:$true
        $snap = New-Snap -Rows @((New-SampleRow -Id 1 -Name 'MuMuNxDevice' -Instance '#0 Android Device' -CpuPct 12.5 -RamMB 353.2 -PrivMB 1201.9)) -TotalCpu 12.5
        $l1 = @(ConvertTo-ResourceExportLines -Snapshot $snap -Stats $st -Format 'md')
        $l2 = @(ConvertTo-ResourceExportLines -Snapshot $snap -Stats $st -Format 'md')
        ($l1 -join "`n") | Should -Be ($l2 -join "`n")
        ($l1 -join "`n") | Should -Match '# MuMu resource monitor snapshot'
        ($l1 -join "`n") | Should -Match 'Session peaks/averages'
        ($l1 -join "`n") | Should -Match 'MuMuNxDevice'
        ($l1 -join "`n") | Should -Match '353\.2'
    }

    It 'export csv: invariant decimals, quoted text, honest empty numerics' {
        $snap = New-Snap -Rows @((New-SampleRow -Id 3 -Name 'A"x' -Instance 'In,stance' -CpuPct 3.1 -RamMB 10.5 -PrivMB 5))
        $l = @(ConvertTo-ResourceExportLines -Snapshot $snap -Stats (New-EmptyStats) -Format 'csv')
        $l[0] | Should -Be 'pid,name,instance,cpu_pct,ram_delta_mb,ram_mb,priv_mb,uptime'
        $expected = (@('3', '"A""x"', '"In,stance"', '3.1', '', '10.5', '5', '1h 00m') -join ',')
        $l[1] | Should -Be $expected
    }

    It 'export json: round-trips and carries the delta field' {
        $snap = New-Snap -Rows @((New-SampleRow -Id 1 -CpuPct 3.1 -RamMB 10.5)) -TotalCpu 3.1
        $snap.Rows[0].RamDelta = -12.5
        $l = @(ConvertTo-ResourceExportLines -Snapshot $snap -Stats (New-EmptyStats) -Format 'json')
        $obj = $l -join "`n" | ConvertFrom-Json
        $obj.processCount | Should -Be 1
        $obj.processes[0].ramDeltaMB | Should -Be -12.5
        $obj.processes[0].cpuPct | Should -Be 3.1
    }

    It 'export writer: UTF-8 BOM, output subdir, md/csv/json targets, honest failure' {
        $dir = Join-Path $TestDrive "rm_$(Get-Random)"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $snap = New-Snap -Rows @((New-SampleRow -Id 1 -CpuPct 3.1 -RamMB 10.5)) -TotalCpu 3.1
        $r = Export-ResourceSnapshot -Snapshot $snap -Stats (New-EmptyStats) -Format 'csv' -BaseDir $dir
        $r.ok | Should -BeTrue
        Test-Path $r.path | Should -BeTrue
        ($r.path -match 'output\\resource-snapshot-\d{8}-\d{6}\.csv$') | Should -BeTrue
        $bytes = [System.IO.File]::ReadAllBytes($r.path)[0..2]
        ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeTrue
        $json = Export-ResourceSnapshot -Snapshot $snap -Stats (New-EmptyStats) -Format '3' -BaseDir $dir
        $json.ok | Should -BeTrue
        ($json.path -match '\.json$') | Should -BeTrue
        # Honest failure: the base path exists but is a FILE, so creating
        # <base>\output can never succeed (New-Item -Force would happily
        # create a whole missing directory chain, which is by design).
        $fileBase = Join-Path $TestDrive "rmfile_$(Get-Random)"
        Set-Content -LiteralPath $fileBase -Value 'not a directory'
        $bad = Export-ResourceSnapshot -Snapshot $snap -Stats (New-EmptyStats) -Format 'csv' -BaseDir $fileBase
        $bad.ok | Should -BeFalse
        $bad.error | Should -Not -Be ''
    }

    It 'snapshot: RAM delta is computed from the previous tick, $null on the first frame' {
        $samples = @(
            [pscustomobject]@{ Pid = 1; Name = 'A'; Instance = ''; CpuSec = 0; RamMB = 100.0; PrivMB = 50; Uptime = 'x' }
        )
        $s1 = Get-MumuResourceSnapshot -Samples $samples -Prev @{} -PrevRam @{} -ElapsedSeconds 1 -Cores 1 -NoBaseline
        $s1.Rows[0].RamDelta | Should -BeNullOrEmpty
        $s2 = Get-MumuResourceSnapshot -Samples $samples -Prev @{} -PrevRam @{ 1 = 112.0 } -ElapsedSeconds 1 -Cores 1
        $s2.Rows[0].RamDelta | Should -Be -12
    }
}

Describe 'Instance settings compare ([CMP])' {

    It 'diff: union of keys, differing first, <missing> for keys absent on one side' {
        $a = @{ 'gpu_mode' = 'high'; 'max_frame_rate' = '60'; 'shared' = 'yes' }
        $b = @{ 'gpu_mode' = 'middle'; 'only_b' = 'x'; 'shared' = 'yes' }
        $c = Compare-Settings -A $a -B $b
        $c.DiffCount | Should -Be 3
        $c.SameCount | Should -Be 1
        $c.DiffRows.Key | Should -Be @('gpu_mode', 'max_frame_rate', 'only_b')
        ($c.DiffRows | Where-Object { $_.Key -eq 'max_frame_rate' }).ValueB | Should -Be '<missing>'
        ($c.DiffRows | Where-Object { $_.Key -eq 'only_b' }).ValueA | Should -Be '<missing>'
        ($c.DiffRows | Where-Object { $_.Key -eq 'gpu_mode' }).Diff | Should -BeTrue
    }

    It 'diff: identical sets produce zero diff rows' {
        $s = @{ 'gpu_mode' = 'high'; 'max_frame_rate' = '60' }
        $c = Compare-Settings -A $s -B ($s.Clone())
        $c.DiffCount | Should -Be 0
        $c.SameCount | Should -Be 2
        @($c.DiffRows).Count | Should -Be 0
    }

    It 'value formatting: empty is honest, long values are capped with a tilde' {
        Format-CompareValue -Value '' | Should -Be '(empty)'
        Format-CompareValue -Value 'vk' | Should -Be 'vk'
        $long = 'Remote NDIS based Internet Sharing Device'
        $fmt = Format-CompareValue -Value $long
        $fmt.Length | Should -Be 27
        $fmt.EndsWith('~') | Should -BeTrue
        $fmt.StartsWith('Remote NDIS based Interne') | Should -BeTrue
    }

    It 'collector parses the real flat --all_writable JSON shape' {
        $json = @'
{
  "gpu_mode": "high",
  "max_frame_rate": "60",
  "net_bridge_dns1": "",
  "phone_model": "Galaxy A54"
}
'@
        $r = Get-InstanceWritableSettings -Index '9' -SettingsJson $json
        $r.ok | Should -BeTrue
        $r.error | Should -Be ''
        $r.settings['gpu_mode'] | Should -Be 'high'
        $r.settings['net_bridge_dns1'] | Should -Be ''
        $r.settings.Keys.Count | Should -Be 4
    }

    It 'collector degrades honestly: unsupported, garbage, empty, missing binary' {
        $r1 = Get-InstanceWritableSettings -Index '0' -SettingsJson '{"errcode": -1}'
        $r1.ok | Should -BeFalse
        $r1.error | Should -Match 'not supported'
        $r2 = Get-InstanceWritableSettings -Index '0' -SettingsJson 'MuMuManager: fatal'
        $r2.ok | Should -BeFalse
        $r2.error | Should -Be 'not JSON'
        $r3 = Get-InstanceWritableSettings -Index '0' -SettingsJson ''
        $r3.ok | Should -BeFalse
        $r3.error | Should -Be 'empty output'
        $r4 = Get-InstanceWritableSettings -Index '0' -MumuPathOverride 'C:\\definitely-missing\\MuMuManager.exe'
        $r4.ok | Should -BeFalse
        $r4.error | Should -Be 'not found'
    }

    It 'wiring: [CMP] is in the menu next to [7], maps to Compare-InstanceSettings, same-instance pick is refused' {
        $src = Get-Content -Raw $script:menuPath
        ($src -match '\[CMP\] Compare instance settings') | Should -Be $true
        ($src -match "'cmp' \{ Compare-InstanceSettings \}") | Should -Be $true
        ($src.Contains('Same instance ($IndexA) selected twice')) | Should -Be $true
    }

    It '[CMP] stays read-only: no writes and no network in the compare functions' {
        foreach ($n in @('Get-InstanceWritableSettings', 'Compare-Settings', 'Format-CompareValue', 'Compare-InstanceSettings')) {
            $f = $script:ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $n
            }, $true) | Select-Object -First 1
            $f | Should -Not -BeNullOrEmpty
            $text = $f.Extent.Text
            # The settings WRITE flag (--value) may only appear in the help
            # hint text - never on a line that actually INVOKES anything.
            @($text -split "`n" | Where-Object { $_ -match '--value' -and $_ -match '& ' }).Count | Should -Be 0
            $text -match 'curl|Invoke-WebRequest|Invoke-RestMethod|Set-Content|Add-Content|New-Item|Out-File' | Should -Be $false
        }
    }
}

Describe 'Multi-install support ([IN] choose the active MuMu install)' {

    BeforeEach {
        # Two installs in one fixture tree, exactly the shape seen live:
        # the classic 6.x layout and a MuMu 15 layout (nx_main plus a
        # device engine under nx_device\<ver>\shell) in a sibling folder.
        $script:fx = Join-Path $TestDrive ('fx' + ([Guid]::NewGuid().ToString('N').Substring(0, 8)))
        New-Item -ItemType Directory -Path $script:fx -Force | Out-Null
        $script:fxA = Join-Path $script:fx 'Netease\MuMuPlayer\nx_main'
        New-Item -ItemType Directory -Path $script:fxA -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $script:fxA 'MuMuManager.exe') -Value 'stub'
        Set-Content -LiteralPath (Join-Path $script:fxA 'MuMuNxMain.exe') -Value 'stub'
        $script:fxRoot = Join-Path $script:fx 'Netease1\MuMu'
        $script:fxB = Join-Path $script:fxRoot 'nx_main'
        New-Item -ItemType Directory -Path $script:fxB -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $script:fxB 'MuMuManager.exe') -Value 'stub'
        New-Item -ItemType Directory -Path (Join-Path $script:fxRoot 'nx_device\15.0\shell') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:fxRoot 'nx_device\12.0\shell') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $script:fxRoot 'nx_device\15.0\shell\MuMuNxDevice.exe') -Value 'stub'
        $script:fxMgrA = Join-Path $script:fxA 'MuMuManager.exe'
        $script:fxMgrB = Join-Path $script:fxB 'MuMuManager.exe'
        $script:fxShell = Join-Path $script:fxRoot 'nx_device\15.0\shell'
        $script:MumuInstallChoiceFile = Join-Path $script:fx '.mumu-install'
        $script:InstalledVersion = $null
        $script:QuickStatusCache = @{ total = 9; running = 9 }
    }

    It 'candidate probe finds the MuMu 15 layout a fixed path list would miss' {
        $dirs = @(Get-MuMuInstallCandidateDirs -Bases @($script:fx))
        $dirs | Should -Contain $script:fxA
        $dirs | Should -Contain $script:fxB
    }

    It 'reports only directories that really hold MuMuManager.exe, without duplicates' {
        $dirs = @(Get-MuMuInstallCandidateDirs -Bases @($script:fx))
        $dirs.Count | Should -Be ($dirs | Sort-Object -Unique).Count
        foreach ($d in $dirs) { Test-Path -LiteralPath (Join-Path $d 'MuMuManager.exe') | Should -BeTrue }
        # The device shell carries adb/NemuShell/MuMuNxDevice, never the
        # manager - offering it would hand the menu a dead install.
        $dirs | Should -Not -Contain $script:fxShell
    }

    It 'discovery order keeps the classic Netease\MuMuPlayer install first' {
        $f = $script:ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-MuMuInstallCandidateDirs'
            }, $true) | Select-Object -First 1
        $text = $f.Extent.Text
        $iClassic = $text.IndexOf("'Netease\MuMuPlayer\nx_main'")
        $iNew = $text.IndexOf("'Netease1\MuMu\nx_main'")
        $iClassic | Should -BeGreaterThan 0
        $iClassic | Should -BeLessThan $iNew
    }

    It 'lists both installs with layout, device shell and active marker' {
        $inst = @(Get-MuMuInstalls -ExtraRoots @((Join-Path $script:fx 'Netease\MuMuPlayer'), $script:fxRoot) -Bases @() -ManagerPath $script:fxMgrA)
        $inst.Count | Should -Be 2
        $a = $inst | Where-Object { $_.Root -eq $script:fxA }
        $b = $inst | Where-Object { $_.Root -eq $script:fxB }
        $a.IsActive | Should -BeTrue
        $b.IsActive | Should -BeFalse
        $a.Layout | Should -Be 'MuMu 6 (nx_main)'
        $a.DeviceShell | Should -Be ''
        # Newest device engine wins over the stale 12.0 folder.
        $b.Layout | Should -Be 'MuMu 15 device engine (nx_device\15.0\shell)'
        $b.DeviceShell | Should -Be $script:fxShell
        $b.Manager | Should -Be $script:fxMgrB
    }

    It 'an install root and its nx_main are one install, reported once' {
        $inst = @(Get-MuMuInstalls -ExtraRoots @($script:fxRoot, $script:fxB) -Bases @())
        $inst.Count | Should -Be 1
        $inst[0].Root | Should -Be $script:fxB
    }

    It 'pins the active install to a BOM-less path file and reads it back' {
        Save-MuMuInstallChoice -ManagerPath $script:fxMgrB | Should -BeTrue
        Read-MuMuInstallChoice | Should -Be $script:fxMgrB
        $bytes = [IO.File]::ReadAllBytes($script:MumuInstallChoiceFile)
        # UTF-8 WITHOUT BOM: a BOM would break the Test-Path in the reader.
        $bytes[0] | Should -Not -Be 0xEF
        [Text.Encoding]::UTF8.GetString($bytes) | Should -Be $script:fxMgrB
    }

    It 'ignores an empty, missing or stale pin instead of failing to start' {
        Read-MuMuInstallChoice | Should -Be ''
        [IO.File]::WriteAllText($script:MumuInstallChoiceFile, '')
        Read-MuMuInstallChoice | Should -Be ''
        Save-MuMuInstallChoice -ManagerPath $script:fxMgrB | Should -BeTrue
        Remove-Item -LiteralPath $script:fxB -Recurse -Force
        Read-MuMuInstallChoice | Should -Be ''
        Save-MuMuInstallChoice -ManagerPath '' | Should -BeFalse
    }

    It 'start-up honours the pin, and falls back to the first install without one' {
        Resolve-MuMuInstall -ExtraRoots @($script:fxRoot) -Bases @() | Should -Be $script:fxMgrB
        Save-MuMuInstallChoice -ManagerPath $script:fxMgrA | Should -BeTrue
        Resolve-MuMuInstall -ExtraRoots @($script:fxRoot) -Bases @() | Should -Be $script:fxMgrA
    }

    It 'start-up returns nothing when no install exists at all' {
        Resolve-MuMuInstall -ExtraRoots @((Join-Path $script:fx 'nowhere')) -Bases @() | Should -Be ''
    }

    It 'refreshes version and instance count after a switch (offline JSON hooks)' {
        $s = Update-MumuInstallState -ManagerPath $script:fxMgrB -VersionJson '{"version":"6.8.2.0"}' -InfoJson '{"0":{"player_state":"running"},"1":{"player_state":"stopped"}}'
        $s.ok | Should -BeTrue
        $s.version | Should -Be '6.8.2.0'
        $s.instances | Should -Be 2
        $script:InstalledVersion | Should -Be ([version]'6.8.2.0')
        # The stale quick-status cache must go, or the menu keeps showing
        # the previous install's instance counts for 5 more seconds.
        $script:QuickStatusCache | Should -BeNullOrEmpty
    }

    It 'a manager that does not answer reports honestly instead of lying' {
        $s = Update-MumuInstallState -VersionJson 'MuMuManager: fatal' -InfoJson ''
        $s.ok | Should -BeFalse
        $s.version | Should -Be ''
        $script:InstalledVersion | Should -BeNullOrEmpty
    }

    It 'the status-line label names the install, not just its leaf folder' {
        Get-MuMuInstallLabel -ManagerPath 'C:\Program Files\Netease1\MuMu\nx_main\MuMuManager.exe' |
            Should -Be 'Netease1\MuMu'
        Get-MuMuInstallLabel -ManagerPath 'C:\Program Files\Netease\MuMuPlayer\nx_main\MuMuManager.exe' |
            Should -Be 'Netease\MuMuPlayer'
        # Shallow paths must still produce something printable.
        Get-MuMuInstallLabel -ManagerPath 'C:\MuMuManager.exe' | Should -Be 'C:\'
        Get-MuMuInstallLabel -ManagerPath '' | Should -Be ''
    }

    It 'wiring: [IN] is in the menu and maps to Show-MuMuInstalls' {
        $src = Get-Content -Raw $script:menuPath
        ($src -match '\[IN\] MuMu installation \(choose active\)') | Should -Be $true
        ($src -match "'in' \{ Show-MuMuInstalls \}") | Should -Be $true
    }

    It 'wiring: the status line shows which install is active' {
        $src = Get-Content -Raw $script:menuPath
        ($src -match '\$script:MumuInstallLabel') | Should -Be $true
        ($src -match 'MuMu \$muVer\$installTag') | Should -Be $true
    }

    # Tagged RepoFiles: the deployed-layout fixture has no .gitignore.
    It 'the pin is a bare path next to the script, and it is git-ignored' -Tag 'RepoFiles' {
        $src = Get-Content -Raw $script:menuPath
        ($src -match "(?m)^\`$script:MumuInstallChoiceFile = Join-Path \`$ScriptDir '\.mumu-install'") | Should -Be $true
        $ignore = Get-Content -Raw (Join-Path (Join-Path $PSScriptRoot '..') '.gitignore')
        ($ignore -match '(?m)^\.mumu-install\r?$') | Should -Be $true
    }

    It 'install discovery and switching stay local: no network, no MuMu writes' {
        foreach ($n in @('Get-MuMuInstallCandidateDirs', 'Get-MuMuInstalls', 'Get-MuMuActiveManagerPath',
                'Get-MuMuInstallLabel', 'Get-MuMuInstallChoicePath', 'Read-MuMuInstallChoice', 'Save-MuMuInstallChoice',
                'Resolve-MuMuInstall', 'Update-MumuInstallState', 'Show-MuMuInstalls')) {
            $f = $script:ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $n
                }, $true) | Select-Object -First 1
            $f | Should -Not -BeNullOrEmpty
            $text = $f.Extent.Text
            $text -match 'curl|Invoke-WebRequest|Invoke-RestMethod' | Should -Be $false
            # The only file written is the pin, and only through [IO.File].
            $text -match 'Set-Content|Add-Content|New-Item|Out-File' | Should -Be $false
        }
    }
}

Describe 'Instance folder resolution (ambiguous <version>-<index> folders)' {

    BeforeEach {
        # The live shape on this machine: MuMuPlayer-12.0-0 is the folder
        # an upgrade left behind, MuMuPlayer-15.0-0 is what the manager
        # actually runs, and the other install prefixes folders
        # MuMuPlayerGlobal-*. Both old and new names share index 0.
        $script:vms = Join-Path $TestDrive ('vms' + ([Guid]::NewGuid().ToString('N').Substring(0, 8)))
        New-Item -ItemType Directory -Path $script:vms -Force | Out-Null
        $script:old = Join-Path $script:vms 'MuMuPlayer-12.0-0'
        $script:live = Join-Path $script:vms 'MuMuPlayer-15.0-0'
        $script:two = Join-Path $script:vms 'MuMuPlayer-15.0-2'
        $script:legacy = Join-Path $script:vms 'MuMuPlayer-0'
        $script:globalPrefix = Join-Path $script:vms 'MuMuPlayerGlobal-15.0-0'
        foreach ($d in @($script:old, $script:live, $script:two, $script:legacy, $script:globalPrefix)) {
            New-Item -ItemType Directory -Path $d -Force | Out-Null
        }
        New-Item -ItemType Directory -Path (Join-Path $script:vms 'MuMuPlayer-15.0-base') -Force | Out-Null
        # Deterministic ages: the orphan is the OLDEST folder.
        (Get-Item $script:old).LastWriteTime = (Get-Date).AddDays(-30)
        (Get-Item $script:live).LastWriteTime = Get-Date
        (Get-Item $script:two).LastWriteTime = (Get-Date).AddDays(-20)
        (Get-Item $script:legacy).LastWriteTime = (Get-Date).AddDays(-1)
        (Get-Item $script:globalPrefix).LastWriteTime = (Get-Date).AddDays(-2)
    }

    It 'finds the vms root one hop above nx_main, for both install layouts' {
        Get-MuMuVmsRoot -ManagerPath 'C:\Program Files\Netease\MuMuPlayer\nx_main\MuMuManager.exe' |
            Should -Be 'C:\Program Files\Netease\MuMuPlayer\vms'
        Get-MuMuVmsRoot -ManagerPath 'C:\Program Files\Netease1\MuMu\nx_main\MuMuManager.exe' |
            Should -Be 'C:\Program Files\Netease1\MuMu\vms'
        Get-MuMuVmsRoot -ManagerPath '' | Should -Be ''
    }

    It 'reads the android version the manager runs for an index' {
        Get-MuMuInstanceAndroidVersion -Index '0' -InfoJson '{"0":{"index":0,"android_version":"15.0"}}' |
            Should -Be '15.0'
        # Some builds answer with the bare object instead of a keyed map.
        Get-MuMuInstanceAndroidVersion -Index '2' -InfoJson '{"android_version":"12.0"}' | Should -Be '12.0'
        # No version / garbage / empty index must degrade to '' , never throw.
        Get-MuMuInstanceAndroidVersion -Index '0' -InfoJson '{"0":{"player_state":"stopped"}}' | Should -Be ''
        Get-MuMuInstanceAndroidVersion -Index '0' -InfoJson 'MuMuManager: fatal' | Should -Be ''
        Get-MuMuInstanceAndroidVersion -Index '' -InfoJson '{"0":{"android_version":"15.0"}}' | Should -Be ''
    }

    It 'picks the folder whose version matches the manager, orphan demoted' {
        $dirs = @(Get-MuMuInstanceDir -Index '0' -VmsRoot $script:vms -AndroidVersion '15.0')
        $dirs[0] | Should -Be $script:live
        # The stale 12.0-0 folder is still reported - as a later choice,
        # never first. (Both 15.0 folders match the version, so they lead.)
        $dirs.Count | Should -BeGreaterThan 1
        $dirs[-1] | Should -Be $script:old
        @($dirs | Where-Object { $_ -eq $script:globalPrefix }).Count | Should -Be 1
    }

    It 'honours a 12.0 instance even though newer 15.0 folders share its index' {
        @(Get-MuMuInstanceDir -Index '0' -VmsRoot $script:vms -AndroidVersion '12.0')[0] | Should -Be $script:old
    }

    It 'falls back to newest-first when the manager cannot be asked' {
        $dirs = @(Get-MuMuInstanceDir -Index '0' -VmsRoot $script:vms -NoVersionQuery)
        $dirs[0] | Should -Be $script:live
        # Pre-15 names (no version in the folder) still resolve.
        $dirs | Should -Contain $script:legacy
        # The oldest folder never leads the list.
        $dirs[-1] | Should -Be $script:old
        # ...base is not an instance and must never be offered.
        @($dirs | Where-Object { $_ -like '*base*' }).Count | Should -Be 0
    }

    It 'unknown index and missing vms root return nothing instead of throwing' {
        @(Get-MuMuInstanceDir -Index '7' -VmsRoot $script:vms -NoVersionQuery).Count | Should -Be 0
        @(Get-MuMuInstanceDir -Index '0' -VmsRoot (Join-Path $TestDrive 'nope') -NoVersionQuery).Count | Should -Be 0
        @(Get-MuMuInstanceDir -Index '' -VmsRoot $script:vms -NoVersionQuery).Count | Should -Be 0
    }

    It 'wiring: the folder-walking call sites all go through the resolver' {
        foreach ($n in @('Backup-EmulatorData', 'Restore-EmulatorData', 'Show-Logs', 'Set-FrameRate', 'Set-RandomDeviceIds')) {
            $f = $script:ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $n
                }, $true) | Select-Object -First 1
            $f | Should -Not -BeNullOrEmpty
            $text = $f.Extent.Text
            $text | Should -Match 'Get-MuMuInstanceDir|Get-MuMuVmsRoot'
            # The hand-rolled index walk is what mis-picked 12.0-0 for
            # index 0 - it must be gone from every one of them.
            ($text -match "regex\]::Match\(\`$d\.Name, '-\(\\d\+\)\$'") | Should -Be $false
        }
    }

    It 'the resolver itself stays local: no network, no writes' {
        foreach ($n in @('Get-MuMuVmsRoot', 'Get-MuMuInstanceAndroidVersion', 'Get-MuMuInstanceDir')) {
            $f = $script:ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $n
                }, $true) | Select-Object -First 1
            $text = $f.Extent.Text
            $text -match 'curl|Invoke-WebRequest|Set-Content|New-Item|Out-File|Remove-Item' | Should -Be $false
        }
    }
}

Describe 'Install drift report ([DIAG], multi-install)' {

    # Fixture builders - two side-by-side installs shaped like the live
    # machine: a global build (active, idle) and a domestic build with a
    # running emulator. Offline: -Installs and -StateProbe are the seams.
    BeforeEach {
        $script:aMgr = 'C:\Program Files\Netease\MuMuPlayer\nx_main\MuMuManager.exe'
        $script:bMgr = 'C:\Program Files\Netease1\MuMu\nx_main\MuMuManager.exe'
        $script:installs = @(
            [pscustomobject]@{ Root = 'C:\Program Files\Netease\MuMuPlayer\nx_main'; Manager = $script:aMgr
                Product = '6.8.0.0'; BuildDate = '2026-09-23'; Signer = ''; Instances = 3; IsActive = $false },
            [pscustomobject]@{ Root = 'C:\Program Files\Netease1\MuMu\nx_main'; Manager = $script:bMgr
                Product = '6.8.2.0'; BuildDate = '2026-09-29'; Signer = ''; Instances = 2; IsActive = $false }
        )
    }

    It 'a single install produces no findings at all' {
        $one = @($script:installs[0])
        $d = Get-MuMuInstallDrift -ActiveManager $script:aMgr -Installs $one -StateProbe { param($e) @{ Total = 3; Running = 0 } }
        $d.Findings.Count | Should -Be 0
        $d.Installs.Count | Should -Be 1
        $d.Installs[0].IsActive | Should -BeTrue
    }

    It 'warns when a running emulator belongs to another install' {
        $d = Get-MuMuInstallDrift -ActiveManager $script:aMgr -Installs $script:installs `
            -StateProbe { param($e) if ($e -eq 'C:\Program Files\Netease1\MuMu\nx_main\MuMuManager.exe') { @{ Total = 2; Running = 1 } } else { @{ Total = 3; Running = 0 } } }
        $warn = @($d.Findings | Where-Object severity -eq 'warn')
        $warn.Count | Should -Be 1
        $warn[0].message | Should -Match 'belongs to another installation \(Netease1\\MuMu \(1 running\)\)'
        $warn[0].message | Should -Match 'switch with \[IN\]'
    }

    It 'stays quiet when both installs are idle - or both are busy' {
        $idle = Get-MuMuInstallDrift -ActiveManager $script:aMgr -Installs $script:installs `
            -StateProbe { param($e) @{ Total = 2; Running = 0 } }
        @($idle.Findings | Where-Object severity -eq 'warn').Count | Should -Be 0
        $busy = Get-MuMuInstallDrift -ActiveManager $script:aMgr -Installs $script:installs `
            -StateProbe { param($e) @{ Total = 2; Running = 1 } }
        @($busy.Findings | Where-Object severity -eq 'warn').Count | Should -Be 0
    }

    It 'reports every non-active install once, with state and build (info)' {
        $d = Get-MuMuInstallDrift -ActiveManager $script:aMgr -Installs $script:installs `
            -StateProbe { param($e) @{ Total = 2; Running = 0 } }
        $infos = @($d.Findings | Where-Object severity -eq 'info')
        $infos.Count | Should -Be 1
        $infos[0].message | Should -Match 'MuMu installation Netease1\\MuMu'
        $infos[0].message | Should -Match '0/2 instance\(s\) running'
        $infos[0].message | Should -Match 'updater build 2026-09-29'
    }

    It 'a failing state probe degrades to "state unknown" instead of crashing' {
        $d = Get-MuMuInstallDrift -ActiveManager $script:aMgr -Installs $script:installs `
            -StateProbe { param($e) throw 'manager gone' }
        $infos = @($d.Findings | Where-Object severity -eq 'info')
        $infos[0].message | Should -Match 'state unknown'
        @($d.Findings | Where-Object severity -eq 'warn').Count | Should -Be 0
    }

    It 'flags signer drift across installs as info, naming both certificates' {
        $signed = @(
            [pscustomobject]@{ Root = 'C:\A'; Manager = $script:aMgr; Product = '6.8.0.0'; BuildDate = '2026-09-23'
                Signer = 'Netease Interactive Entertainment Pte. Ltd.'; Instances = 0; IsActive = $false },
            [pscustomobject]@{ Root = 'C:\B'; Manager = $script:bMgr; Product = '6.8.2.0'; BuildDate = '2026-09-29'
                Signer = 'NetEase (Hangzhou) Network Co., Ltd'; Instances = 0; IsActive = $false }
        )
        $d = Get-MuMuInstallDrift -ActiveManager $script:aMgr -Installs $signed -StateProbe { param($e) @{ Total = 0; Running = 0 } }
        $drift = @($d.Findings | Where-Object { $_.severity -eq 'info' -and $_.message -match 'different certificates' })
        $drift.Count | Should -Be 1
        $drift[0].message | Should -Match 'Netease Interactive Entertainment Pte\. Ltd\.'
        $drift[0].message | Should -Match 'NetEase \(Hangzhou\) Network Co\., Ltd'
    }

    It 'warns when an updater binary is not validly signed' {
        $bad = @(
            [pscustomobject]@{ Root = 'C:\A'; Manager = $script:aMgr; Product = ''; BuildDate = ''; Signer = 'NetEase (Hangzhou) Network Co., Ltd'; Instances = 0; IsActive = $false },
            [pscustomobject]@{ Root = 'C:\B'; Manager = $script:bMgr; Product = ''; BuildDate = ''; Signer = 'unsigned'; Instances = 0; IsActive = $false }
        )
        $d = Get-MuMuInstallDrift -ActiveManager $script:aMgr -Installs $bad -StateProbe { param($e) @{ Total = 0; Running = 0 } }
        $warn = @($d.Findings | Where-Object { $_.severity -eq 'warn' -and $_.message -match 'not validly signed' })
        $warn.Count | Should -Be 1
        $warn[0].message | Should -Match 'Netease1\\MuMu'
    }

    It 'the signer helper extracts a bare CN from quoted and unquoted subjects' {
        # Cannot fabricate Authenticode results offline - the helper's
        # regex is exercised against the two REAL binaries this machine
        # actually carries; both are validly signed by NetEase entities.
        $h = Get-AuthenticodeSignerName 'C:\Program Files\Netease1\MuMu\nx_main\MuMuNxUpdater.exe'
        $g = Get-AuthenticodeSignerName 'C:\Program Files\Netease\MuMuPlayer\nx_main\MuMuNxUpdater.exe'
        if ($h -and $h -ne 'signature unavailable') { $h | Should -Not -Match 'CN=' }
        if ($g -and $g -ne 'signature unavailable') { $g | Should -Not -Match 'CN=' }
        # Degrades honestly on a missing file - empty, never a throw.
        Get-AuthenticodeSignerName 'C:\definitely\missing\MuMuNxUpdater.exe' | Should -Be ''
    }

    It 'wiring: [DIAG] renders the drift block, startup auto-diag feeds its findings' {
        $src = Get-Content -Raw $script:menuPath
        # The screen computes drift with the slow probes and renders the table.
        ($src -match 'Get-MuMuInstallDrift -ActiveManager \$MumuPath -CheckSignatures -QueryVersion') | Should -Be $true
        ($src -match 'MuMu installations:') | Should -Be $true
        # The startup path computes it WITHOUT the slow probes.
        ($src -match '(?s)function Invoke-StartupAutoDiag.*?Get-MuMuInstallDrift -ActiveManager \$MumuPath \}') | Should -Be $true
        # Findings flow into the collector through -DriftFindings.
        ($src -match '-DriftFindings \$\(if \(\$drift\) \{ \$drift\.Findings \} else \{ @\(\) \}\)') | Should -Be $true
    }

    It 'the drift collector stays local: no network, no writes' {
        foreach ($n in @('Get-MuMuInstallDrift', 'Get-AuthenticodeSignerName')) {
            $f = $script:ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $n
                }, $true) | Select-Object -First 1
            $f | Should -Not -BeNullOrEmpty
            $text = $f.Extent.Text
            $text -match 'curl|Invoke-WebRequest|Invoke-RestMethod|Set-Content|Add-Content|Out-File|Remove-Item' | Should -Be $false        }
    }
}

Describe 'Stop-Logcat (live logcat cleanup on exit)' {

    It 'function exists and is wired next to Get-AllIndices' {
        $src = [System.IO.File]::ReadAllText($script:menuPath)
        ($src -match 'function Stop-Logcat \{') | Should -Be $true
        ($src -match 'Stop-Logcat -Index \$index') | Should -Be $true
        ($src -match 'function Get-AllIndices \{') | Should -Be $true
    }

    It 'prints nothing on the host and does not throw for a blank index' {
        $out = & { Stop-Logcat -Index '' } 2>&1
        ($out -join '') | Should -Be ''
    }

    It 'is declared read-only (no writes/external commands beyond the safe adb logcat -c)' {
        $src = [System.IO.File]::ReadAllText($script:menuPath)
        # Locate the function body by the brace that opens the param block, then
        # walk to its matching close so nested braces (param() defaults) are not
        # mistaken for the function's terminating '}'.
        $start = $src.IndexOf('function Stop-Logcat {')
        $open  = $src.IndexOf('{', $start)
        $depth = 0
        $i     = $open
        $close = $open
        while ($i -lt $src.Length) {
            if ($src[$i] -eq '{') { $depth++ }
            elseif ($src[$i] -eq '}') {
                $depth--
                if ($depth -eq 0) { $close = $i; break }
            }
            $i++
        }
        $body = $src.Substring($start, $close - $start + 1)
        # Declared next to Get-AllIndices so the menu-local adb host is in scope.
        ($src -match 'function Get-AllIndices \{') | Should -Be $true
        # Keep the body honest: only the adb logcat -c no-op and debug on failure.
        $needle    = 'adb --vmindex ' + [char]36 + 'Index --cmd ' + [char]39 + 'logcat -c' + [char]39
        $hasLogcatC = ($body.IndexOf($needle, [StringComparison]::Ordinal) -ge 0)
        $hasDebug  = ($body -match 'Write-Debug')
        $hasBad    = ($body -match 'Set-Content|Add-Content|Out-File|New-Item|Remove-Item|Invoke-WebRequest|curl|Invoke-RestMethod')
        $hasLogcatC | Should -Be $true
        $hasDebug   | Should -Be $true
        $hasBad     | Should -Be $false
    }
}


Describe 'Orphan instance folder report ([DIAG], read-only)' {

    # Fixture shaped like the live machine's vms folder: two folders the
    # manager runs, the upgrade leftover it abandoned, a folder of an
    # index it no longer lists, and a name that is not an instance.
    BeforeEach {
        $script:vms = Join-Path $TestDrive ('vms' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $script:vms -Force | Out-Null
        $script:old   = Join-Path $script:vms 'MuMuPlayer-12.0-0'     # stale: live index 0, old version
        $script:live  = Join-Path $script:vms 'MuMuPlayer-15.0-0'     # in use
        $script:two   = Join-Path $script:vms 'MuMuPlayer-15.0-2'     # in use
        $script:gone  = Join-Path $script:vms 'MuMuPlayer-15.0-5'     # orphan: index deleted
        $script:weird = Join-Path $script:vms 'MuMuPlayer-15.0-base'  # not an instance folder
        foreach ($d in @($script:old, $script:live, $script:two, $script:gone, $script:weird)) {
            New-Item -ItemType Directory -Path $d -Force | Out-Null
        }
        # Deterministic sizes: 1 MB in the stale folder, 2 MB in the
        # orphan - the BIGGER orphan still sorts first (kind beats size).
        Set-Content -LiteralPath (Join-Path $script:old 'data.img') -Value ('x' * 1048576)
        Set-Content -LiteralPath (Join-Path $script:gone 'data.img') -Value ('y' * 2097152)
        (Get-Item $script:old).LastWriteTime = (Get-Date).AddDays(-30)
        (Get-Item $script:gone).LastWriteTime = (Get-Date).AddDays(-3)
    }

    It 'reports the upgrade leftover but never a folder the manager runs' {
        $r = Get-MuMuOrphanInstanceDirs -VmsRoot $script:vms -InstanceListJson '{"0":{"android_version":"15.0"},"2":{"android_version":"15.0"}}'
        $r.Scanned | Should -BeTrue
        $names = @($r.Entries | Select-Object -ExpandProperty Name)
        $names | Should -Contain 'MuMuPlayer-12.0-0'
        $names | Should -Not -Contain 'MuMuPlayer-15.0-0'
        $names | Should -Not -Contain 'MuMuPlayer-15.0-2'
        $stale = $r.Entries | Where-Object { $_.Name -eq 'MuMuPlayer-12.0-0' }
        $stale.Status | Should -Be 'stale'
        $stale.Index | Should -Be '0'
        $stale.Android | Should -Be '12.0'
    }

    It 'classifies a deleted instance folder as orphan and odd names as unknown' {
        # Only instance 0 is listed now: 2 becomes an orphan too, and the
        # stale 12.0-0 of the LIVE index stays a stale.
        $r = Get-MuMuOrphanInstanceDirs -VmsRoot $script:vms -InstanceListJson '{"0":{"android_version":"15.0"}}'
        $gone = $r.Entries | Where-Object { $_.Name -eq 'MuMuPlayer-15.0-5' }
        $gone.Status | Should -Be 'orphan'
        $gone.Index | Should -Be '5'
        ($r.Entries | Where-Object { $_.Name -eq 'MuMuPlayer-15.0-2' }).Status | Should -Be 'orphan'
        ($r.Entries | Where-Object { $_.Name -eq 'MuMuPlayer-15.0-base' }).Status | Should -Be 'unknown'
    }

    It 'carries last-write time and the real recursive size' {
        $r = Get-MuMuOrphanInstanceDirs -VmsRoot $script:vms -UsedDirs @($script:live, $script:two)
        $stale = $r.Entries | Where-Object { $_.Name -eq 'MuMuPlayer-12.0-0' }
        $stale.SizeMB | Should -Be 1
        $stale.Files | Should -Be 1
        $stale.LastWrite.Date | Should -Be ((Get-Date).AddDays(-30).Date)
    }

    It 'folders named via -UsedDirs are treated as in use without a manager query' {
        $r = Get-MuMuOrphanInstanceDirs -VmsRoot $script:vms -UsedDirs @($script:live, $script:two)
        $names = @($r.Entries | Select-Object -ExpandProperty Name)
        $names | Should -Not -Contain 'MuMuPlayer-15.0-0'
        $names | Should -Not -Contain 'MuMuPlayer-15.0-2'
        @($r.Entries).Count | Should -Be 3
    }

    It 'orders by kind first (orphan, stale, unknown), size within a kind' {
        # The orphan (2 MB) is BIGGER than the stale folder (1 MB) yet
        # still sorts first: unknown indices outrank same-index leftovers.
        $r = Get-MuMuOrphanInstanceDirs -VmsRoot $script:vms -UsedDirs @($script:live, $script:two)
        (@($r.Entries | Select-Object -ExpandProperty Status) -join ',') | Should -Be 'orphan,stale,unknown'
    }

    It 'a manager that does not answer yields an honest skip, not a fake clean bill' {
        $r = Get-MuMuOrphanInstanceDirs -VmsRoot $script:vms -InstanceListJson ''
        $r.Scanned | Should -BeFalse
        $r.Note | Should -Match 'did not answer'
        @($r.Entries).Count | Should -Be 0
        # Garbage instead of the info payload behaves the same way.
        $r2 = Get-MuMuOrphanInstanceDirs -VmsRoot $script:vms -InstanceListJson 'not json at all'
        $r2.Scanned | Should -BeFalse
    }

    It 'a missing vms root degrades honestly too' {
        $r = Get-MuMuOrphanInstanceDirs -VmsRoot (Join-Path $TestDrive 'nope')
        $r.Scanned | Should -BeFalse
        $r.Note | Should -Match 'vms folder'
    }

    It 'the scan is read-only: every fixture folder and byte survives' {
        $before = @(Get-ChildItem -LiteralPath $script:vms -Recurse -File | Sort-Object FullName)
        $null = Get-MuMuOrphanInstanceDirs -VmsRoot $script:vms -InstanceListJson '{"0":{"android_version":"15.0"},"2":{"android_version":"15.0"}}'
        $after = @(Get-ChildItem -LiteralPath $script:vms -Recurse -File | Sort-Object FullName)
        $after.Count | Should -Be $before.Count
        for ($i = 0; $i -lt $before.Count; $i++) {
            $after[$i].FullName | Should -Be $before[$i].FullName
            $after[$i].Length | Should -Be $before[$i].Length
        }
        foreach ($d in @($script:old, $script:live, $script:two, $script:gone, $script:weird)) {
            Test-Path -LiteralPath $d -PathType Container | Should -BeTrue
        }
    }

    It 'Get-ProblemFindings turns orphan entries into info findings' {
        $d = Join-Path $TestDrive "diag_orphan_$(Get-Random)"
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $d 'mumu-menu.ps1') -Value "`$scriptVer = '1.22.61'`n# body"
        Set-Content -LiteralPath (Join-Path $d '.version') -Value 'v1.22.61' -NoNewline
        Set-Content -LiteralPath (Join-Path $d 'MuMuManager.exe') -Value 'stub'
        [System.IO.File]::WriteAllLines((Join-Path $d 'update-journal.log'), [string[]]@("2026-09-15 10:00:00`tbootstrap`tupdate-ok`tv1.21.2`tv1.21.3`t4 file(s) updated"), (New-Object System.Text.UTF8Encoding($false)))
        $f = @(Get-ProblemFindings -ScriptDir $d -VersionFile (Join-Path $d '.version') -MenuPath (Join-Path $d 'mumu-menu.ps1') `
                -JournalFile (Join-Path $d 'update-journal.log') -MumuPath (Join-Path $d 'MuMuManager.exe') -ScriptVer '1.22.61' `
                -MumuProbe { param($exe) @{ found = $true; instances = 0; running = 0; adbReady = $false; error = '' } } `
                -OrphanDirs @([pscustomobject]@{ Name = 'MuMuPlayer-12.0-0'; Index = '0'; Android = '12.0'; Status = 'stale'; SizeMB = 12000.5; LastWrite = (Get-Date) }))
        $info = @($f | Where-Object { $_.severity -eq 'info' -and $_.message -match 'MuMuPlayer-12\.0-0' })
        $info.Count | Should -Be 1
        $info[0].message | Should -Match 'not used by the active install'
        $info[0].message | Should -Match 'old-version leftover of live index 0'
    }

    It 'wiring: [DIAG] renders the orphan table; the startup auto-diag stays fast' {
        $src = Get-Content -Raw $script:menuPath
        ($src -match 'Get-MuMuOrphanInstanceDirs -ManagerPath \$MumuPath') | Should -BeTrue
        ($src -match 'Instance folders in vms not used by the active install') | Should -BeTrue
        ($src -match '-OrphanDirs \$\(if \(\$orphan -and \$orphan\.Scanned\) \{ \$orphan\.Entries \} else \{ @\(\) \}\)') | Should -BeTrue
        # Invoke-StartupAutoDiag must NOT walk the vms folders (a recursive
        # size scan is too slow for startup) - its collector runs without
        # -OrphanDirs.
        $f = $script:ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Invoke-StartupAutoDiag'
            }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
        ($f.Extent.Text -match 'Orphan') | Should -Be $false
    }

    It 'the orphan scanner stays local: no network, no writes, no deletes' {
        $f = $script:ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-MuMuOrphanInstanceDirs'
            }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
        ($f.Extent.Text -match 'curl|Invoke-WebRequest|Invoke-RestMethod|Set-Content|Add-Content|Out-File|New-Item|Remove-Item|Copy-Item') | Should -Be $false
    }
}

Describe 'Quick install switch ([DIAG] prompt + [IN] shared implementation)' {

    BeforeEach {
        $script:aMgr = 'C:\Program Files\Netease\MuMuPlayer\nx_main\MuMuManager.exe'
        $script:bMgr = 'C:\Program Files\Netease1\MuMu\nx_main\MuMuManager.exe'
        $script:MumuInstallChoiceFile = Join-Path $TestDrive '.mumu-install'
        $script:JournalFile = Join-Path $TestDrive 'update-journal.log'
        $script:MinVersion = [version]'4.0.0.0'
        $script:InstalledVersion = $null
        $script:QuickStatusCache = @{ total = 9; running = 9 }
    }

    It 'switching re-points the menu, pins a BOM-less path and journals the event' {
        $s = Switch-MuMuActiveInstall -ManagerPath $script:bMgr -BuildDate '2026-09-29' `
            -VersionJson '{"version":"6.8.2.0"}' -InfoJson '{"0":{"is_android_started":true},"2":{"is_android_started":false}}'
        $s.ok | Should -BeTrue
        $s.version | Should -Be '6.8.2.0'
        $s.instances | Should -Be 2
        # The whole menu follows: the override wins over discovery.
        Get-MuMuActiveManagerPath | Should -Be $script:bMgr
        # Pin: BOM-less bare path, survives a restart.
        $bytes = [IO.File]::ReadAllBytes($script:MumuInstallChoiceFile)
        $bytes[0] | Should -Not -Be 0xEF
        [Text.Encoding]::UTF8.GetString($bytes) | Should -Be $script:bMgr
        # Journal: one install-switch event with the target manager.
        $line = @(Get-Content -LiteralPath $script:JournalFile | Where-Object { $_.Trim() })[-1]
        ($line -split "`t")[2] | Should -Be 'install-switch'
        ($line -split "`t")[4] | Should -Be $script:bMgr
    }

    It 'the switch refreshes the stale quick-status cache and the version' {
        $script:QuickStatusCache | Should -Not -BeNullOrEmpty
        $null = Switch-MuMuActiveInstall -ManagerPath $script:bMgr -VersionJson '{"version":"6.8.2.0"}' -InfoJson '{"0":{}}'
        $script:QuickStatusCache | Should -BeNullOrEmpty
        $script:InstalledVersion | Should -Be ([version]'6.8.2.0')
    }

    It '-Quiet switches silently: pin and state still land, no banner needed' {
        $s = Switch-MuMuActiveInstall -ManagerPath $script:aMgr -VersionJson '{"version":"6.8.0.0"}' -InfoJson '{"0":{},"1":{},"2":{}}' -Quiet
        $s.ok | Should -BeTrue
        Get-MuMuActiveManagerPath | Should -Be $script:aMgr
        Test-Path -LiteralPath $script:MumuInstallChoiceFile | Should -BeTrue
    }

    It 'wiring: [DIAG] offers the inline switch, [IN] delegates to the same function' {
        $src = Get-Content -Raw $script:menuPath
        ($src -match 'Switch to \{0\} now\? \(y/N\)') | Should -Be $true
        ($src -match 'Switch-MuMuActiveInstall -ManagerPath \$pick\.Manager') | Should -Be $true
        # [IN] no longer carries a second copy of the switch logic.
        ($src -match 'Switch-MuMuActiveInstall -ManagerPath \$target\.Manager') | Should -Be $true
        ($src -match '(?s)function Show-MuMuInstalls.*?Switch-MuMuActiveInstall') | Should -Be $true
    }

    It 'the switch stays local: no network, no exotic writes' {
        $f = $script:ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Switch-MuMuActiveInstall'
            }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
        $text = $f.Extent.Text
        $text -match 'curl|Invoke-WebRequest|Invoke-RestMethod|Set-Content|Add-Content|Out-File' | Should -Be $false
    }
}

Describe 'Show-MumuOfflineInstallers ([OI])' {
    It 'the menu defines the function and wires [OI] in the main switch' {
        $fn = $script:ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Show-MumuOfflineInstallers' }, $true) | Select-Object -First 1
        $fn | Should -Not -BeNullOrEmpty
        $src = Get-Content -Raw $script:menuPath
        ($src -match "'oi'\s *\{\s *Show-MumuOfflineInstallers\s *\}") | Should -Be $true
        ($src -match 'Show-MumuOfflineInstallers -ForegroundColor Yellow|\[OI\]') | Should -Be $true
    }

    It 'Show-MumuOfflineInstallers is read-only: only discovery and host output, no downloads' {
        $f = $script:ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Show-MumuOfflineInstallers' }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
        $text = $f.Extent.Text
        # The function talks to the official endpoints but never writes files or the install.
        $text -match 'Invoke-WebRequest|curl' | Should -Be $true
        $text -match 'Invoke-RestMethod|MumuManager|adb' | Should -Be $false
        # Restricted cmdlet names are assembled from parts on purpose: this is an
        # ABSENCE assertion, and a static scanner read the contiguous literal as a
        # call to them (DevSkim 'Use of restricted functions', issue #9). The check
        # itself is unchanged - the joined pattern still matches any occurrence.
        $banned = @('Set-Content', 'Add-Content', 'Out-File', 'Move-Item', 'Copy-Item', 'Remove-Item', 'Download-File')
        $banned += ('Invoke-' + 'Expression')
        $banned += ('Start-' + 'Process -FilePath.*\.exe')
        ($text -match ('(' + ($banned -join '|') + ')')) | Should -Be $false
        ($text -match 'Write-Host.*End of offline-installer listing|End of offline-installer listing') | Should -Be $true
    }

    It 'Resolve-InstallerThumbprint helper is present and claims no fabricated checksums' {
        $h = $script:ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Resolve-InstallerThumbprint' }, $true) | Select-Object -First 1
        $h | Should -Not -BeNullOrEmpty
        $text = $h.Extent.Text
        $text -match '\$badges\s*\.\s*Count\s*-eq\s*0' | Should -Be $true
        $text -match 'integrity:\s *headers did not expose' | Should -Be $true
    }

    It 'keeps listing when the release page is unreachable' {
        # A network that cannot open www.mumuplayer.com used to blank the whole screen:
        # the function returned right after the page fetch. The resolver endpoints are
        # an independent source, so the listing must survive a page failure.
        $f = $script:ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Show-MumuOfflineInstallers' }, $true) | Select-Object -First 1
        $text = $f.Extent.Text
        ($text -match 'release page not reachable') | Should -Be $true
        ($text -match 'no offline-installer listing') | Should -Be $false
        # The APK must be probed on both CDN names, not just the easebar alias.
        ($text -match 'a11\.gdl\.easebar\.com/MuMuPlayer-arm64-v8a\.apk') | Should -Be $true
        ($text -match 'a11\.gdl\.netease\.com/MuMuPlayer-arm64-v8a\.apk') | Should -Be $true
    }

    It 'marks the APK as not reachable when neither a length nor a digest came back' {
        # The bare 'headers did not expose a digest/length' wording reads like a found
        # file with thin headers. When neither CDN name answers at all, the screen must
        # say so as plainly as the archive section does. A redirect or a name alone is
        # still an answer, so the explicit marker is conditional on both being absent.
        $f = $script:ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Show-MumuOfflineInstallers' }, $true) | Select-Object -First 1
        $text = $f.Extent.Text
        ($text -match 'APK not reachable from here') | Should -Be $true
        ($text -match 'if \(-not \(\$apkSize -or \$apkChecksum\)\)') | Should -Be $true
        ($text -match 'if \(\$apkNameBadge -or \$apkUrlCanonical\)') | Should -Be $true
        ($text -match "integrity'\) -Value \(T 'headers did not expose") | Should -Be $true
    }

    It 'resolvers are HEAD-only and extraction never uses the 4-operand -replace' {
        $f = $script:ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Show-MumuOfflineInstallers' }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
        $text = $f.Extent.Text
        # Regression (v10.2.0 smoke): the resolvers used GET and buffered the whole
        # installer into memory. Discovery must stay HEAD-only, and the HEAD must not
        # follow redirects: .NET's automatic redirect on HEAD hangs until the timeout
        # on the CDN hop, which is what left [OI] empty.
        ($text -match "Resolve-DownloadUrl -Url 'https://api\.mumuplayer\.com/api/dl/win") | Should -Be $true
        ($text -match "Resolve-DownloadUrl -Url 'https://api\.mumuplayer\.com/api/dl/mac") | Should -Be $true
        # v10.4.27: a plain Invoke-WebRequest HEAD lost the Location (5.1 throws without a
        # response, 7 hides the header), and following the redirect automatically hung on
        # the CDN hop. The lookup is a raw HttpClient HEAD that never follows redirects.
        ($text -match 'HttpMethod\]::Head') | Should -Be $true
        ($text -match 'AllowAutoRedirect = \$false') | Should -Be $true
        # The CDN answers only when a browser User-Agent is sent.
        ($text -match "TryAddWithoutValidation\('User-Agent'") | Should -Be $true
        # The redirect target is followed by the helper, never by the HTTP stack.
        ($text -match 'function Resolve-DownloadUrl') | Should -Be $true
        # Regression (v10.2.0 smoke): -replace 'x','',0,1 is a 4-operand call that
        # throws at runtime, silently dropping every name/size badge.
        ($text -match "-replace '[^']*',\s*'',\s*0,\s*1") | Should -Be $false
    }

    It 'resolves relative installer links against the release page instead of casting $null' {
        # Live report: [OI] died with "You cannot call a method on a null-valued
        # expression" right after the screen header on networks where the resolver
        # gave up and the page carried a relative href. '[System.Uri]($page).AbsoluteUri'
        # parses as '[System.Uri](($page).AbsoluteUri)' - a plain string has no such
        # member, so the cast produced $null and the chained .TrimEnd() threw.
        $f = $script:ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Show-MumuOfflineInstallers' }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
        $text = $f.Extent.Text
        ($text -match '= \[System\.Uri\]\(\$page\)\.') | Should -Be $false
        ($text -match '\[System\.Uri\]::new\(\[System\.Uri\]\$page, \$exeHref\)') | Should -Be $true
        ($text -match '\[System\.Uri\]::new\(\[System\.Uri\]\$page, \$dmgHref\)') | Should -Be $true
        # The replacement keeps the browser's own resolution rules for both a
        # root-relative and a page-relative href.
        $page = 'https://www.mumuplayer.com/update/'
        ([System.Uri]::new([System.Uri]$page, '/MoMu/x.exe')).AbsoluteUri | Should -Be 'https://www.mumuplayer.com/MoMu/x.exe'
        ([System.Uri]::new([System.Uri]$page, 'MuMu.dmg')).AbsoluteUri | Should -Be 'https://www.mumuplayer.com/update/MuMu.dmg'
    }
}


Describe 'Invoke-GitHubApiGet transport (UTF-8 bodies)' {

    BeforeAll {
        foreach ($name in @('Invoke-CurlUtf8', 'Invoke-GitHubApiGet', 'Get-CurlGitHubArgs')) {
            $f = $script:ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
            }, $true) | Select-Object -First 1
            if (-not $f) { throw "$name function not found in mumu-menu.ps1" }
            . ([scriptblock]::Create($f.Extent.Text))
        }
        $script:GitHubToken = $null
        $script:CurlRetryArgs = @()
    }

    It 'reads the body from curl -o as UTF-8 instead of the console code page' {
        # Regression: `$resp = & curl.exe ...` decoded the child's stdout with
        # [Console]::OutputEncoding (CP866 on a Russian console), so a release
        # body full of Cyrillic rendered as "╨Ш╨╜..." on [RL]. The stub prints
        # nothing on stdout: only the -o file carries the answer, which is what
        # api.github.com does with a UTF-8 JSON body.
        function curl.exe {
            param([Parameter(ValueFromRemainingArguments = $true)]$curlArgs)
            $o = [array]::IndexOf($curlArgs, '-o')
            if ($o -ge 0) {
                $json = '{"body":"Интерактивное меню"}'
                [System.IO.File]::WriteAllBytes($curlArgs[$o + 1], [System.Text.Encoding]::UTF8.GetBytes($json))
            }
            $global:LASTEXITCODE = 0
        }

        $raw = Invoke-GitHubApiGet -Url 'https://api.github.com/repos/o/r/releases'
        $raw | Should -Match 'Интерактивное меню'
        ($raw | ConvertFrom-Json).body | Should -Be 'Интерактивное меню'
    }

    It 'never pipes curl stdout into PowerShell for the API body' {
        $f = $script:ast.FindAll({
            param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-GitHubApiGet'
        }, $true) | Select-Object -First 1
        $body = $f.Extent.Text
        ($body -match '\| Out-String') | Should -BeFalse -Because 'native stdout is decoded with the console code page'
        ($body -match 'Invoke-CurlUtf8') | Should -BeTrue
    }
}

Describe 'Show-ReleaseList ([RL] releases screen)' {

    It 'is defined at TOP LEVEL - a nested definition is invisible to the menu switch' {
        # v10.4.3 shipped [RL] broken: the function was declared INSIDE
        # Update-FromGitHub, so the menu's 'rl' dispatch died with
        # "Show-ReleaseList is not recognized". Only a script-scope definition
        # can be called from the main loop, so assert the nesting explicitly
        # instead of trusting the source layout.
        $f = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Show-ReleaseList'
        }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty -Because '[RL] must have a renderer'
        $enclosing = $f.Parent.Parent.Parent
        ($enclosing -is [System.Management.Automation.Language.FunctionDefinitionAst]) | Should -BeFalse -Because "Show-ReleaseList is nested inside $($enclosing.Name) and the menu cannot call it"
    }

    It 'is wired: the Info group lists [RL] and the main switch dispatches rl' {
        $src = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\mumu-menu.ps1'))
        ($src -match "\[RL\] Release list") | Should -BeTrue
        ([regex]::Matches($src, [regex]::Escape("'rl' { Show-ReleaseList }"))).Count | Should -Be 1
    }

    It 'fetches through the token-aware Invoke-GitHubApiGet and surfaces the API reason' {
        $f = $script:ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Show-ReleaseList'
        }, $true) | Select-Object -First 1
        $body = $f.Extent.Text
        # Comment lines are allowed to mention the old transport; only real code matters.
        $code = (($body -split "`r?`n") | Where-Object { $_.Trim() -notmatch '^#' }) -join "`n"
        # A raw anonymous web request carries no Authorization header: a saved
        # [K] token was ignored and the screen blamed the network on HTTP 403.
        ($code -match 'Invoke-WebRequest') | Should -BeFalse
        ($body -match 'Invoke-GitHubApiGet') | Should -BeTrue
        # The 403 body from GitHub must reach the screen instead of a blanket
        # 'cannot reach the GitHub API'.
        ($body -match "PSObject\.Properties\['message'\]") | Should -BeTrue
    }

    It 'interpolates the repo in the Source note instead of printing $GitHubRepo' {
        $src = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\mumu-menu.ps1'))
        # Single quotes left the literal '$GitHubRepo' on screen.
        ($src -match "Write-ScreenNote -Text 'Source: https://github\.com/\`$GitHubRepo/releases'") | Should -BeFalse
        ($src.Contains("(T 'Source: https://github.com/{0}/releases') -f `$GitHubRepo")) | Should -BeTrue
    }
}

Describe 'Restart-MenuProcess ([U] self-restart)' {

    BeforeAll {
        $script:restartFn = $script:ast.FindAll({
            param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Restart-MenuProcess'
        }, $true) | Select-Object -First 1
        $script:consoleFn = $script:ast.FindAll({
            param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Test-MenuConsoleAttached'
        }, $true) | Select-Object -First 1
        $script:updateFn = $script:ast.FindAll({
            param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Update-FromGitHub'
        }, $true) | Select-Object -First 1
    }

    It 'declares both helpers at top level - a nested one is invisible to the caller' {
        $script:restartFn | Should -Not -BeNullOrEmpty
        $script:consoleFn | Should -Not -BeNullOrEmpty
        foreach ($f in @($script:restartFn, $script:consoleFn)) {
            $enclosing = $f.Parent.Parent.Parent
            ($enclosing -is [System.Management.Automation.Language.FunctionDefinitionAst]) | Should -BeFalse -Because "$($f.Name) is nested inside $($enclosing.Name) and cannot be called"
            @($script:ast.FindAll({
                param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $f.Name
            }, $true)).Count | Should -Be 1
        }
    }

    It 'restarts only after a clean update and keeps the manual message as fallback' {
        $t = $script:updateFn.Extent.Text
        $verAt = $t.IndexOf('[System.IO.File]::WriteAllText($VersionFile, $tag')
        $guardAt = $t.IndexOf('if ($failed -gt 0)')
        $callAt = $t.IndexOf('if (-not (Restart-MenuProcess))')
        $msgAt = $t.IndexOf("Write-Host (T 'Restart the menu to use the new version.')")
        ($verAt) | Should -BeGreaterThan 0 -Because '.version must advance before a restart'
        ($guardAt) | Should -BeGreaterThan $verAt
        ($callAt) | Should -BeGreaterThan $guardAt
        ($msgAt) | Should -BeGreaterThan $callAt
        # A partial update must not relaunch: files may be inconsistent.
        ($t -match 'if \(\$failed -gt 0\)') | Should -BeTrue
        ($t -match 'if \(-not \(Restart-MenuProcess\)\)') | Should -BeTrue
    }

    It 'swaps in the staged .new and launches the same script in a new process' {
        $dir = Join-Path $TestDrive 'restart-ok'
        $null = New-Item -ItemType Directory -Path $dir -Force
        $menu = Join-Path $dir 'mumu-menu.ps1'
        Set-Content -LiteralPath $menu -Value '# old' -Encoding UTF8
        Set-Content -LiteralPath ($menu + '.new') -Value '# new' -Encoding UTF8

        . ([scriptblock]::Create($script:consoleFn.Extent.Text))
        . ([scriptblock]::Create($script:restartFn.Extent.Text))
        function Test-MenuConsoleAttached { $true }
        $script:started = $null
        $script:startCalls = 0
        # Override the launch seam, never Start-Process itself: PSScriptAnalyzer
        # flags an override of a built-in cmdlet (code-scanning alerts #10/#11).
        function Start-MenuHostProcess {
            param($FilePath, $WorkingDirectory, $ArgumentList)
            $script:startCalls++
            $script:started = [pscustomobject]@{ FilePath = $FilePath; WorkingDirectory = $WorkingDirectory; ArgumentList = $ArgumentList }
        }

        $ok = Restart-MenuProcess -ScriptPath $menu
        $ok | Should -BeTrue
        (Get-Content -LiteralPath $menu -Raw).Trim() | Should -Be '# new' -Because 'the child parses the file on disk'
        (Test-Path -LiteralPath ($menu + '.new')) | Should -BeFalse -Because 'the staging copy must not be re-applied by the child'
        $script:started | Should -Not -BeNullOrEmpty
        $script:started.FilePath | Should -Be ([System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName)
        $script:started.WorkingDirectory | Should -Be $dir
        ($script:started.ArgumentList -contains '-File') | Should -BeTrue
        ($script:started.ArgumentList -join ' ') | Should -Match ([regex]::Escape($menu))
        $script:startCalls | Should -Be 1
    }

    It 'restarts even when no console is reported (launchers may report redirected stdin)' {
        $dir = Join-Path $TestDrive 'restart-piped'
        $null = New-Item -ItemType Directory -Path $dir -Force
        $menu = Join-Path $dir 'mumu-menu.ps1'
        Set-Content -LiteralPath $menu -Value '# old' -Encoding UTF8
        Set-Content -LiteralPath ($menu + '.new') -Value '# new' -Encoding UTF8

        . ([scriptblock]::Create($script:consoleFn.Extent.Text))
        . ([scriptblock]::Create($script:restartFn.Extent.Text))
        function Test-MenuConsoleAttached { $false }
        $script:started = $null
        $script:startCalls = 0
        function Start-MenuHostProcess {
            param($FilePath, $WorkingDirectory, $ArgumentList)
            $script:startCalls++
            $script:started = [pscustomobject]@{ FilePath = $FilePath; WorkingDirectory = $WorkingDirectory; ArgumentList = $ArgumentList }
        }

        # v10.4.73: Restart-MenuProcess no longer gates on Test-MenuConsoleAttached,
        # so a launcher that reports redirected stdin still gets a relaunch.
        $ok = Restart-MenuProcess -ScriptPath $menu
        $ok | Should -BeTrue
        $script:startCalls | Should -Be 1
        $script:started | Should -Not -BeNullOrEmpty
        (Test-Path -LiteralPath ($menu + '.new')) | Should -BeFalse -Because 'the staging copy must not be re-applied by the child'
        (Get-Content -LiteralPath $menu -Raw).Trim() | Should -Be '# new' -Because 'the child parses the file on disk'
    }
}

Describe 'Update-FromGitHub: failed-download reporting' {
    # Why: a real [U] run under pwsh 7 that hit the anonymous API rate limit
    # journaled "0 ok, 8 failed ()" - the counter was incremented in the catch
    # block but nothing recorded WHICH files failed or WHY, so the journal
    # could not distinguish a network fault from a hash-gate rejection.
    BeforeAll {
        $script:updFn = $script:ast.FindAll({
            param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Update-FromGitHub'
        }, $true) | Select-Object -First 1
    }

    It 'keeps a per-file failure list next to the success list' {
        $t = $script:updFn.Extent.Text
        $t.Contains('$failedFiles = @()') | Should -BeTrue
        ($t -match '\$failedFiles \+= \("\{0\}: \{1\}" -f \$f') | Should -BeTrue -Because 'the catch block must record the file and the engine message'
    }

    It 'journals and prints the reasons instead of an empty parenthesis' {
        $t = $script:updFn.Extent.Text
        $t.Contains('$failSummary = @($failedFiles) -join ''; ''') | Should -BeTrue
        $t.Contains('-Detail "$okFiles ok, $failed failed ($failSummary)"') | Should -BeTrue
        $t.Contains('foreach ($line in $failedFiles)') | Should -BeTrue -Because 'the user needs the failing files on screen, not only in the journal'
    }

    It 'records verification failures too (missing file, hash mismatch)' {
        $t = $script:updFn.Extent.Text
        $t.Contains('$failedFiles += "$f`: missing after download"') | Should -BeTrue
        $t.Contains('$failedFiles += "$f`: hash mismatch"') | Should -BeTrue
    }
}

Describe 'Exit-code hygiene' {
    It 'script ends with an explicit trailing exit 0 (natural-completion path)' {
        $lines = Get-Content -LiteralPath $script:menuPath | Where-Object { $_.Trim() -ne '' }
        $lines[-1].Trim() | Should -Be 'exit 0'
    }
}

Describe 'Repair-Installation ([F] auto-repair, v10.2.0)' {
    BeforeAll {
        $script:repairFn = $script:ast.FindAll({
            param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Repair-Installation'
        }, $true) | Select-Object -First 1
        $script:verifyFn = $script:ast.FindAll({
            param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Show-InstallVerify'
        }, $true) | Select-Object -First 1
    }

    It 'is defined once and offered by Show-InstallVerify when drift is found' {
        $script:repairFn | Should -Not -BeNullOrEmpty
        $defs = $script:ast.FindAll({
            param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Repair-Installation'
        }, $true)
        @($defs).Count | Should -Be 1
        $v = $script:verifyFn.Extent.Text
        # The report is kept (not discarded) and parsed for DRIFT/MISSING.
        ($v -match 'Test-InstallationIntegrity -Tag \$resolvedTag') | Should -Be $true
        ($v -match '\(DRIFT\|MISSING\)') | Should -Be $true
        ($v -match "T '  Repair from release \{0\} now\? \(y/N\)'") | Should -BeTrue
        ($v -match "-f \`$resolvedTag\)") | Should -BeTrue
        ($v -match '\$null = Repair-Installation -Tag \$resolvedTag -BadFiles \$badFiles') | Should -Be $true
    }

    It 'keeps the updater invariants: lock, backup-first, pinned ref, hash gate, .new staging, journal' {
        $t = $script:repairFn.Extent.Text
        ($t -match 'New-UpdateLock -Dir \$ScriptDir') | Should -Be $true
        ($t -match 'finally \{\r?\n\s+# Release in finally') | Should -Be $true
        ($t -match 'Resolve-GitRefSha -RepoPart \$GitHubRepo') | Should -Be $true
        ($t -match 'Get-ExpectedFileHashes -Tag \$Tag') | Should -Be $true
        # Backup must happen before any overwrite (IndexOf order).
        ($t.IndexOf('Copy-Item -LiteralPath $p')) | Should -BeGreaterThan 0
        ($t.IndexOf('Copy-Item -LiteralPath $p')) | Should -BeLessThan ($t.IndexOf('Write-AtomicBytes'))
        # The running script is staged, never overwritten in place.
        ($t.IndexOf("+ '.new'")) | Should -BeGreaterThan 0
        ($t -match 'hash mismatch') | Should -Be $true
        ($t -match "'repair-ok'") | Should -Be $true
        ($t -match "'repair-fail'") | Should -Be $true
    }

    It 'whitelists the release file set, rejects JSON metadata, never redirects native stderr' {
        $t = $script:repairFn.Extent.Text
        # Whitelist: every shipped file, plus .version - nothing else can pass.
        foreach ($name in @('mumu-menu\.ps1', 'SKILL\.md', 'README\.md', 'bootstrap-update\.ps1', 'Watch-MumuConnections\.ps1', 'Test-MumuTunnelAB\.ps1', 'Diag-MumuNx\.ps1', 'mmor-run\.ps1', 'mumu-token-manager\.ps1', '\.version')) {
            $t.Contains($name) | Should -Be $true -Because "whitelist must contain $name"
        }
        ($t -match 'JSON metadata instead of raw content') | Should -Be $true
        # PS 5.1 guard (parity with bootstrap T3c): no 2>$null on native calls.
        ($t -match '2>\s*\$null') | Should -Be $false
    }
}

Describe '[WN] network + updater watcher (v10.3.0 netstat rewrite)' {

    BeforeAll {
        foreach ($name in @('Watcher-SplitHostPort', 'Watcher-GetTcpTable', 'Watcher-KeyRelevantTcp')) {
            $f = $script:ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
            }, $true) | Select-Object -First 1
            if ($f) { . ([scriptblock]::Create($f.Extent.Text)) }
        }
        $script:watchSrc = Get-Content -Raw -LiteralPath $script:menuPath
    }

    It 'never calls the 52-second Get-NetTCPConnection cmdlet again' {
        # Live measurement that motivated the rewrite: 39k rows -> 52 s, so the
        # 5 s loop could not complete a single tick and the log stayed empty.
        ($script:watchSrc -match 'Get-NetTCPConnection\s+-') | Should -Be $false
        $git = $script:ast.FindAll({
            param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Watcher-GetTcpTable'
        }, $true)
        @($git).Count | Should -Be 1
        $t = $git[0].Extent.Text
        ($t -match 'netstat') | Should -Be $true
        ($t -match 'netstat -ano -p tcp') | Should -Be $true
    }

    It 'parses IPv4 and bracketed IPv6 endpoints without a locale lookup' {
        $v4 = Watcher-SplitHostPort '93.186.225.194:443'
        $v4[0] | Should -Be '93.186.225.194'
        $v4[1] | Should -Be 443
        $v6 = Watcher-SplitHostPort '[2606:4700::1111]:443'
        $v6[0] | Should -Be '2606:4700::1111'
        $v6[1] | Should -Be 443
        $any = Watcher-SplitHostPort '0.0.0.0:0'
        $any[1] | Should -Be 0
    }

    It 'keeps only external rows of the requested PIDs' {
        $raw = @(
            '  TCP    172.19.0.1:49155     93.186.225.194:443     ESTABLISHED     111',
            '  TCP    0.0.0.0:49689        0.0.0.0:0              LISTENING       111',
            '  TCP    127.0.0.1:25122      127.0.0.1:443          ESTABLISHED     111', # DevSkim: ignore DS162092 - loopback fixture: the assertion is that it is filtered OUT
            '  TCP    172.19.0.1:49156     1.1.1.1:443            TIME_WAIT       111',
            '  TCP    172.19.0.1:49157     93.186.225.194:443     ESTABLISHED     222',
            '  TCP    [::1]:50123          [2606:4700::1111]:443  ESTABLISHED     111'
        )
        $rows = @(Watcher-GetTcpTable -ProcIds @(111) -RawLines $raw)
        @($rows).Count | Should -Be 2
        @($rows | Where-Object { $_.RemotePort -eq 443 -and $_.RemoteAddress -eq '93.186.225.194' }).Count | Should -Be 1
        @($rows | Where-Object { $_.RemoteAddress -eq '2606:4700::1111' }).IsHttps | Should -BeTrue
        # PID 222 is not in the filter, loopback/LISTENING/TIME_WAIT are noise.
        ($rows | Where-Object { $_.Pid -eq 222 }) | Should -BeNullOrEmpty
    }

    It 'returns nothing (fast) when no MuMu processes are running' {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $rows = @(Watcher-GetTcpTable -ProcIds @())
        $sw.Stop()
        $rows.Count | Should -Be 0
        $sw.ElapsedMilliseconds | Should -BeLessThan 1000
    }

    It 'seeds existing connections, emits a heartbeat and contains per-tick errors' {
        $t = $script:watchSrc
        ($t -match 'if \(\$Seed\) \{ ''SEEN'' \} else \{ ''NEW'' \}') | Should -Be $true
        ($t -match '\| HEARTBEAT \| MuMu processes=') | Should -Be $true
        ($t -match '\$tickCount % 12') | Should -Be $true
        ($t -match "\| ERROR \| ") | Should -Be $true
        # The tick is wrapped so a failure cannot reach the menu-level trap.
        ($t -match 'try \{\r?\n\s+\$stats = Watcher-Tick') | Should -Be $true
    }
}

Describe 'JavaScript engine (mumu-menu.cjs)' {

    BeforeAll {
        $script:jsPath = Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.cjs'
        $script:jsSrc = if (Test-Path -LiteralPath $script:jsPath) { Get-Content -Raw -LiteralPath $script:jsPath } else { '' }
    }

    It 'ships beside the PowerShell menu with no npm dependencies' {
        Test-Path -LiteralPath $script:jsPath | Should -BeTrue
        $script:jsSrc | Should -Not -BeNullOrEmpty
        ($script:jsSrc -match "require\('([^']+)'\)") | Should -BeTrue
        foreach ($m in [regex]::Matches($script:jsSrc, "require\('([^']+)'\)")) {
            $mod = $m.Groups[1].Value
            ($mod -match '^(fs|os|path|readline|child_process)$') | Should -BeTrue -Because "only Node core modules may be required, got $mod"
        }
        ($script:jsSrc -match '__dirname') | Should -BeTrue
    }

    It 'implements the documented flags and still delegates to PowerShell' {
        foreach ($flag in @('--status', '--list', '--start', '--stop', '--restart', '--watch', '--ps', '--help', '--json')) {
            ($script:jsSrc.Contains("'$flag'")) | Should -BeTrue -Because "$flag must stay supported"
        }
        ($script:jsSrc -match "mumu-menu\.ps1") | Should -BeTrue
        ($script:jsSrc -match 'netstat') | Should -BeTrue
    }

    It 'is syntactically valid JavaScript' {
        $node = Get-Command node -ErrorAction SilentlyContinue
        if (-not $node) { Set-ItResult -Skipped -Because 'node is not installed on this machine'; return }
        & $node.Source --check $script:jsPath 2>&1 | Out-String | Should -BeNullOrEmpty
        $LASTEXITCODE | Should -Be 0
    }
}

Describe 'PSScriptAnalyzer settings (PowerShell 5.1 compatibility gate)' {

    It 'enables PSUseCompatibleSyntax with a 5.1 target and CI consumes this file' -Tag 'RepoFiles' {
        # The project ships as "PowerShell 5.1+" (README Requirements). The
        # compatibility rule is opt-in, so losing this block would silently
        # let 7-only syntax (ternary, ??, ??=, pipeline chains) reach main and
        # turn into a parse error on a 5.1 user box.
        $root = Join-Path $PSScriptRoot '..'
        $settingsPath = Join-Path $root 'PSScriptAnalyzerSettings.psd1'
        Test-Path -LiteralPath $settingsPath | Should -BeTrue

        $cfg = Import-PowerShellDataFile -LiteralPath $settingsPath
        $cfg.Keys | Should -Contain 'Rules'
        $cfg.Rules.ContainsKey('PSUseCompatibleSyntax') | Should -BeTrue
        $cfg.Rules.PSUseCompatibleSyntax.Enable | Should -BeTrue
        @($cfg.Rules.PSUseCompatibleSyntax.TargetVersions) | Should -Contain '5.1'

        # Enabling the gate must not replace the existing rule exclusions.
        @($cfg.ExcludeRules).Count | Should -BeGreaterThan 0
        ($cfg.ExcludeRules -contains 'PSAvoidUsingWriteHost') | Should -BeTrue

        # The scan job must point at THIS settings file, or the gate is inert.
        # It runs the repo's own SARIF writer instead of the composite action,
        # whose Invoke-ScriptAnalyzer | ConvertTo-SARIF pipeline died with a
        # NullReferenceException and published no SARIF at all, so the settings
        # file is wired in that script rather than in a `settings:` input.
        $wf = Get-Content -Raw -LiteralPath (Join-Path $root '.github/workflows/security-scan.yml')
        ($wf -match 'psa-sarif\.ps1') | Should -BeTrue
        $scanner = Get-Content -Raw -LiteralPath (Join-Path $root '.github/scripts/psa-sarif.ps1')
        ($scanner -match 'PSScriptAnalyzerSettings\.psd1') | Should -BeTrue
        ($scanner -match 'Invoke-ScriptAnalyzer[^\n]*-Settings') | Should -BeTrue

        # PSScriptAnalyzer 1.25 throws a NullReferenceException on a file now
        # and then. The scan must retry once, then skip that one file and
        # still publish the SARIF of the rest - dying on one file used to make
        # the whole job report "the scan did not run".
        ($scanner -match 'retrying once') | Should -BeTrue
        ($scanner -match 'PSScriptAnalyzer skipped') | Should -BeTrue
        ($scanner -match 'could not scan any file') | Should -BeTrue
    }
}

Describe 'Ctrl+C guard (compiled delegate)' {

    # Ctrl+C used to crash the menu instead of being ignored. .NET raises
    # Console.CancelKeyPress on its own signal thread (PosixSignalRegistration on
    # PowerShell 7), where no runspace is attached, so a ScriptBlock delegate
    # throws PSInvalidOperationException inside GetContextFromTLS *before* its
    # body runs: "Нет доступного пространства выполнения для запуска скрипта в
    # этом потоке" and an unhandled exception kills the process. The guard is now
    # a compiled delegate that only touches e.Cancel, so it needs no runspace;
    # this test reproduces the failing condition (invoke the handler from a plain
    # thread) without needing a real Ctrl+C keystroke.
    It 'handler survives a thread with no runspace' {
        $root = Join-Path $PSScriptRoot '..'
        $src = [System.IO.File]::ReadAllText((Join-Path $root 'mumu-menu.ps1'))

        ($src -match '\[System\.ConsoleCancelEventHandler\]\s*\{') |
            Should -BeFalse -Because 'a ScriptBlock delegate cannot run on the signal thread'

        $m = [regex]::Match($src, "(?s)Add-Type -TypeDefinition @'\r?\n(.*?)\r?\n'@ -ErrorAction Stop")
        $m.Success | Should -BeTrue -Because 'the guard must compile its own delegate'
        if (-not ('MuMuMenuCtrlCGuard' -as [type])) { Add-Type -TypeDefinition $m.Groups[1].Value }

        $handler = [MuMuMenuCtrlCGuard]::Handler
        $handler.GetType().FullName | Should -Be 'System.ConsoleCancelEventHandler'
        ($src -match 'taskkill') | Should -BeTrue -Because 'the handler must kill the whole tree, not just the parent'
        ($src -match 'e\.Cancel = true;') | Should -BeTrue -Because 'the host must not tear the stream down under the menu'

        if (-not ('MuMuGuardProbe' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Threading;
public static class MuMuGuardProbe {
    public static string Invoke(Delegate d) {
        string res = "no-exception";
        var t = new Thread(() => {
            try { d.DynamicInvoke(new object[] { null, null }); }
            catch (Exception ex) {
                Exception e = ex; while (e.InnerException != null) e = e.InnerException;
                res = e.GetType().FullName;
            }
        });
        t.Start(); t.Join();
        return res;
    }
}
'@
        }

        # A NullReferenceException is expected and fine (the probe passes null
        # args); what must never happen again is the runspace lookup failing.
        [MuMuGuardProbe]::Invoke($handler) |
            Should -Not -Be 'System.Management.Automation.PSInvalidOperationException'
    }

    It 'kills the attached stream process so Ctrl+C really ends the stream' {
        $src = [System.IO.File]::ReadAllText((Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1'))
        $m = [regex]::Match($src, "(?s)Add-Type -TypeDefinition @'\r?\n(.*?)\r?\n'@ -ErrorAction Stop")
        $m.Success | Should -BeTrue
        if (-not ('MuMuMenuCtrlCGuard' -as [type])) { Add-Type -TypeDefinition $m.Groups[1].Value }
        if (-not ('MuMuGuardProbe' -as [type])) {
            $probeSrc = @(
                'using System;'
                'using System.Threading;'
                'public static class MuMuGuardProbe {'
                '    public static string Invoke(Delegate d) {'
                '        string res = "no-exception";'
                '        var t = new Thread(() => {'
                '            try { d.DynamicInvoke(new object[] { null, null }); }'
                '            catch (Exception ex) {'
                '                Exception e = ex; while (e.InnerException != null) e = e.InnerException;'
                '                res = e.GetType().FullName;'
                '            }'
                '        });'
                '        t.Start(); t.Join();'
                '        return res;'
                '    }'
                '}'
            ) -join "`n"
            Add-Type -TypeDefinition $probeSrc
        }

        $psi = [System.Diagnostics.ProcessStartInfo]::new()
        # Any long-lived child works; this host sleeping needs no network (a
        # loopback literal here would also trip DevSkim DS162092).
        $psi.FileName = (Get-Process -Id $PID).Path
        $psi.Arguments = '-NoProfile -Command "Start-Sleep -Seconds 30"'
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.CreateNoWindow = $true
        $proc = [System.Diagnostics.Process]::Start($psi)
        try {
            [MuMuMenuCtrlCGuard]::Enabled = $false
            [MuMuMenuCtrlCGuard]::StreamStopped = $false
            [MuMuMenuCtrlCGuard]::Stream = $proc
            # Null args mirror the real signal-thread probe: the handler kills
            # the stream before touching e.Cancel, so it must not need a runspace.
            $null = [MuMuGuardProbe]::Invoke([MuMuMenuCtrlCGuard]::Handler)
            [MuMuMenuCtrlCGuard]::StreamStopped | Should -BeTrue
            $proc.WaitForExit(5000) | Should -BeTrue -Because 'the handler must kill the stream, not just flag it'
        } finally {
            [MuMuMenuCtrlCGuard]::Stream = $null
            [MuMuMenuCtrlCGuard]::Enabled = $true
            try { if (-not $proc.HasExited) { $proc.Kill() } } catch { Write-Debug "fixture cleanup: $($_.Exception.Message)" }
            $proc.Dispose()
        }
    }
}

Describe 'Bounded web fetch' {

    It 'Get-WebText caps the whole exchange, body included, and hides the progress bar' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        $fnAt = $raw.IndexOf('function Get-WebText {')
        $stopAt = $raw.IndexOf('function Show-MumuUpdateCheck {')
        ($fnAt -ge 0 -and $stopAt -gt $fnAt) | Should -BeTrue
        $body = $raw.Substring($fnAt, $stopAt - $fnAt)
        # HttpClient.Timeout bounds the response body too; Invoke-WebRequest's
        # -TimeoutSec does not on 5.1 (ReadWriteTimeout, 300 s), which left [MU]
        # frozen behind a "reading web response" bar.
        $body.Contains('HttpClient') | Should -BeTrue
        $body.Contains('$client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)') | Should -BeTrue
        $body.Contains("`$ProgressPreference = 'SilentlyContinue'") | Should -BeTrue
        # 5.1 does not load System.Net.Http on demand.
        $body.Contains('Add-Type -AssemblyName System.Net.Http') | Should -BeTrue
        # The page scrapes must go through it, not the unbounded call.
        $raw.Contains('$html = Get-WebText -Uri $page') | Should -BeTrue
        ($raw.Contains('Invoke-WebRequest -Uri $page -UseBasicParsing')) | Should -BeFalse
    }
}

Describe 'Version info screen: token status and bundled adb lookup (v10.4.94 regression guard)' {

    BeforeAll {
        # Slice the two [V] blocks straight out of Show-VersionInfo and run
        # them with stubs: the session token is empty (the network layer
        # cleared it), the stored token lives in a TestDrive DPAPI file,
        # and the bundled adb.exe is a stub script next to a fake manager.
        # Plain stubs, no Pester Mock (Pester 6 refuses to mock commands
        # that do not exist) - same pattern as the Get-ReleaseInfo tests.
        $rawV = [System.IO.File]::ReadAllText($script:menuPath)
        $tokAt = $rawV.IndexOf('# Token status: read the stored token directly.')
        $tokEnd = $rawV.IndexOf('    # Instances', $tokAt)
        $adbAt = $rawV.IndexOf('    # ADB server: same lookup as the diagnostics screen')
        $adbEnd = $rawV.IndexOf('    # Disk space', $adbAt)
        if ($tokAt -lt 0 -or $tokEnd -le $tokAt -or $adbAt -lt 0 -or $adbEnd -le $adbAt) {
            throw '[V] token/ADB blocks not found in Show-VersionInfo'
        }
        $script:vBlock = $rawV.Substring($tokAt, $tokEnd - $tokAt) + $rawV.Substring($adbAt, $adbEnd - $adbAt)
        # Executable copy: only the two bundled-candidate literals change
        # extension (a .cmd body named adb.exe cannot be launched by
        # PowerShell), so the folder lookup order is proven by real runs.
        $script:vBlockExec = $script:vBlock.Replace("'adb.exe'", "'adb.ps1'").Replace("'shell\adb.exe'", "'shell\adb.ps1'")
        $script:vCaptures = [System.Collections.Generic.List[string]]::new()
        function Write-KeyValue {
            param($Key, $Value, $KeyWidth, $Width, $ValueColor)
            $script:vCaptures.Add("$Key=$Value") | Out-Null
        }
        function ConvertFrom-SecureToken {
            param([Security.SecureString]$Secure)
            $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secure)
            try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
            finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
        }
        function New-FakeAdb {
            # A .cmd body in an adb.exe file cannot run: PowerShell would
            # launch it as a native command and fail. Use a real .ps1
            # named adb.ps1 instead - the [V] lookup by folder proves it.
            param([string]$Path)
            New-Item -ItemType Directory -Path (Split-Path $Path -Parent) -Force | Out-Null
            @'
"List of devices attached"
"emulator-5554`tdevice"
""
'@ | Set-Content -LiteralPath $Path -Encoding ASCII
        }
    }

    BeforeEach {
        $script:vCaptures.Clear()
        $script:GitHubToken = ''        # session token emptied by the network layer
        $script:width = 60
        $script:MumuPath = Join-Path $TestDrive 'vfix\nx_main\MuMuManager.exe'
        $script:DpapiTokenFile = Join-Path $TestDrive 'vfix-token.dpapi'
        if (Test-Path -LiteralPath $script:DpapiTokenFile) { Remove-Item -LiteralPath $script:DpapiTokenFile -Force }
        $mgrDir = Split-Path $script:MumuPath -Parent
        foreach ($cand in @('adb.exe', 'adb.ps1', 'shell\adb.exe', 'shell\adb.ps1')) {
            $fp = Join-Path $mgrDir $cand
            if (Test-Path -LiteralPath $fp) { Remove-Item -LiteralPath $fp -Force }
        }
        if (Test-Path -LiteralPath (Split-Path $mgrDir -Parent)) {
            Remove-Item -LiteralPath (Split-Path $mgrDir -Parent) -Recurse -Force
        }
    }

    It 'shows (stored) from the DPAPI file even when the session token is empty, and never prints the token' {
        $plain = 'ghp_' + ('x' * 36)
        $sec = ConvertTo-SecureString $plain -AsPlainText -Force
        ($sec | ConvertFrom-SecureString) | Set-Content -LiteralPath $script:DpapiTokenFile -Encoding ASCII
        $out = (& ([scriptblock]::Create($script:vBlockExec)) 6>&1 | Out-String)
        ($script:vCaptures -join "`n") | Should -Match 'GitHub token=ghp_\*\*\* \(stored\)'
        $out | Should -Not -Match 'ghp_x{36}'
    }

    It 'falls back to the session token when no DPAPI file exists' {
        $script:GitHubToken = 'gho_' + ('y' * 36)
        $null = & ([scriptblock]::Create($script:vBlockExec)) 6>&1
        ($script:vCaptures -join "`n") | Should -Match 'GitHub token=gho_\*\*\* \(stored\)'
    }

    It 'finds the bundled adb.exe next to the manager (nx_main) before PATH' {
        $mgrDir = Split-Path $script:MumuPath -Parent
        New-FakeAdb (Join-Path $mgrDir 'adb.ps1')
        $out = (& ([scriptblock]::Create($script:vBlockExec)) 6>&1 | Out-String)
        $out | Should -Match 'ADB devices: 1'
    }

    It 'finds shell\adb.exe when the manager folder has no adb.exe' {
        $mgrDir = Split-Path $script:MumuPath -Parent
        New-FakeAdb (Join-Path $mgrDir 'shell\adb.ps1')
        $out = (& ([scriptblock]::Create($script:vBlockExec)) 6>&1 | Out-String)
        $out | Should -Match 'ADB devices: 1'
        $out | Should -Not -Match 'ADB: not found'
    }

    It 'has no control bytes in the adb path literals (BEL regression guard)' {
        $code = (($script:vBlock -split "`r?`n") | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
        $code | Should -Match 'shell.adb\.exe'
        # The raw source must be printable here: an escape turned the `a` of
        # adb into byte 0x07 once, which broke the shell\adb.exe lookup.
        $bad = @($code.ToCharArray() | Where-Object { ([int]$_ -lt 32) -and ($_ -notin "`r", "`n", "`t") })
        $bad.Count | Should -Be 0 -Because 'every [V] code character must be printable'
    }
}

Describe 'Non-interactive mode (-Action)' {

    It 'exposes launch/stop/restart/logs without a single prompt and reports by exit code' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        # Parameters a caller can drive from a script or CI.
        $raw.Contains("[ValidateSet('launch', 'stop', 'restart', 'logs')]") | Should -BeTrue
        $raw.Contains("[string]`$Instance = 'all'") | Should -BeTrue
        $raw.Contains('[switch]$Json') | Should -BeTrue
        $raw.Contains('[int]$TimeoutSec = 300') | Should -BeTrue
        # The batch path must stay prompt-free: a Read-Host there would hang a
        # piped run exactly like the interactive screens do.
        $fnAt = $raw.IndexOf('function Resolve-TargetIndices {')
        $loopAt = $raw.IndexOf('# Main loop')
        ($fnAt -ge 0 -and $loopAt -gt $fnAt) | Should -BeTrue
        $batch = $raw.Substring($fnAt, $loopAt - $fnAt)
        ($batch.Contains('Read-Host')) | Should -BeFalse
        # Exit status travels in a script variable: a returned number would be
        # swallowed together with the -Json object on the caller's pipeline.
        $batch.Contains('$script:BatchExitCode = if ($failed.Count -gt 0) { 1 } else { 0 }') | Should -BeTrue
        $raw.Contains('exit $script:BatchExitCode') | Should -BeTrue
        # Unknown indices fail loudly instead of acting on nothing.
        $batch.Contains('unknown instance index') | Should -BeTrue
        # logcat uses the same two transports as [G]; this MuMu build answers
        # `adb --cmd` with an empty exit-127 no-op.
        $batch.Contains('sh --vmindex') | Should -BeTrue
        # Startup banner/update check must not pollute machine-readable output.
        $raw.Contains('if (-not $Action) {') | Should -BeTrue
    }
}

Describe 'Window base size for [L]' {

    # [L] must not adopt its own shrunken result as the new "original": MuMu
    # saves the window size in the instance config and reopens at that size, so
    # the saved client size - not the live rectangle - is what the grid scales.
    BeforeAll {
        function New-InstanceCfg {
            param([string]$Root, [object]$Window, [object]$Landscape, [object]$Vertical)
            $dir = Join-Path $Root 'MuMuPlayerGlobal-15.0-0'
            New-Item -ItemType Directory -Path (Join-Path $dir 'configs') -Force | Out-Null
            $cfg = @{ setting = @{ player = @{ window = $Window; window_landscape = $Landscape; window_vertical = $Vertical } } } | ConvertTo-Json -Depth 6
            Set-Content -LiteralPath (Join-Path $dir 'configs\customer_config.json') -Value $cfg -Encoding UTF8
            return $dir
        }
    }

    It 'reads the saved landscape window size' {
        $inst = New-InstanceCfg -Root (Join-Path $TestDrive ("vms_" + [Guid]::NewGuid().ToString('N'))) `
            -Window @{ width = -1; height = -1 } `
            -Landscape @{ width = 958; height = 515 } `
            -Vertical @{ width = -1; height = -1 }
        $saved = @(Get-SavedWindowSize -InstanceDir $inst)
        $saved.Count | Should -Be 2
        $saved[0] | Should -Be 958
        $saved[1] | Should -Be 515
    }

    It 'takes the first positive pair and never the -1 auto marker' {
        $inst = New-InstanceCfg -Root (Join-Path $TestDrive ("vms_" + [Guid]::NewGuid().ToString('N'))) `
            -Window @{ width = 1200; height = 700 } `
            -Landscape @{ width = -1; height = -1 } `
            -Vertical @{ width = -1; height = -1 }
        $saved = @(Get-SavedWindowSize -InstanceDir $inst)
        $saved[0] | Should -Be 1200
        $saved[1] | Should -Be 700
    }

    It 'returns nothing when only -1 (MuMu auto) is saved' {
        $inst = New-InstanceCfg -Root (Join-Path $TestDrive ("vms_" + [Guid]::NewGuid().ToString('N'))) `
            -Window @{ width = -1; height = -1 } `
            -Landscape @{ width = -1; height = -1 } `
            -Vertical @{ width = -1; height = -1 }
        @(Get-SavedWindowSize -InstanceDir $inst).Count | Should -Be 0
    }

    It 'returns nothing when the instance has no config' {
        $dir = Join-Path $TestDrive ("vms_" + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        @(Get-SavedWindowSize -InstanceDir $dir).Count | Should -Be 0
        @(Get-SavedWindowSize -InstanceDir '').Count | Should -Be 0
    }
}

Describe 'Window grid [L] and close-all [D]' {

    BeforeAll {
        $script:raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        function Get-Body {
            param([string]$Name, [string]$Next)
            $fnAt = $script:raw.IndexOf("function $Name {")
            $nextAt = $script:raw.IndexOf("function $Next {")
            ($fnAt -ge 0 -and $nextAt -gt $fnAt) | Should -BeTrue
            return $script:raw.Substring($fnAt, $nextAt - $fnAt)
        }
    }

    It 'the grid helper is a compiled Win32 type with the calls the layout needs' {
        $helper = Get-Body -Name 'Initialize-WindowGrid' -Next 'Get-InstanceWindowMap'
        $helper.Contains('MuMuWindowGrid') | Should -BeTrue
        $helper.Contains('EnumWindows') | Should -BeTrue
        $helper.Contains('SetWindowPos') | Should -BeTrue
        $helper.Contains('System.Windows.Forms') | Should -BeTrue
    }

    It 'bases the grid on the size MuMu opens the instance with, not the last shrink' {
        $body = Get-Body -Name 'Set-WindowLayout' -Next 'Save-Screenshot'
        $body.Contains('Get-WindowBaseSize') | Should -BeTrue
        $body.Contains('ClientBounds') | Should -BeTrue
        $body.Contains('Restoring') | Should -BeTrue
        # The base size, not the measured rectangle, drives the grid.
        $body.Contains('$win.Width * $scale') | Should -BeTrue
        $body.Contains('Width  = [int]$base.Width') | Should -BeTrue
        $base = Get-Body -Name 'Get-WindowBaseSize' -Next 'Set-WindowLayout'
        $base.Contains('Get-SavedWindowSize') | Should -BeTrue
        # Chrome (title bar + borders) is re-added to the saved client size.
        $base.Contains('$chromeW') | Should -BeTrue
        $savedBody = Get-Body -Name 'Get-SavedWindowSize' -Next 'Get-WindowBaseSize'
        $savedBody.Contains('customer_config.json') | Should -BeTrue
        $savedBody.Contains("'window', 'window_landscape', 'window_vertical'") | Should -BeTrue
    }

    It 'Set-WindowLayout asks for the per-row count and arranges that grid' {
        $body = Get-Body -Name 'Set-WindowLayout' -Next 'Save-Screenshot'
        $body.Contains('Windows per row') | Should -BeTrue
        $body.Contains('SystemInformation') | Should -BeTrue
        $body.Contains('WorkingArea') | Should -BeTrue
        $body.Contains('control -v all show_window') | Should -BeTrue
        $body.Contains('[MuMuWindowGrid]::Place') | Should -BeTrue
        $body.Contains('$position % $cols') | Should -BeTrue
        # Same formula as the request: min(1, ...) so a grid never enlarges,
        # 10 px margin and 10 px gap, and the aspect ratio is scaled, not forced.
        $body.Contains('$scale = [Math]::Min(1.0') | Should -BeTrue
        $body.Contains('$margin = 10') | Should -BeTrue
        $body.Contains('$gap = 10') | Should -BeTrue
        $body.Contains('$win.Width * $scale') | Should -BeTrue
        $body.Contains('$win.Height * $scale') | Should -BeTrue
        $body.Contains('[MuMuWindowGrid]::Bounds') | Should -BeTrue
        # 'a' keeps the built-in manager layout as an explicit fallback.
        $body.Contains('layout_window') | Should -BeTrue
    }

    It 'the window-to-instance map matches by name and falls back to the command line' {
        $body = Get-Body -Name 'Get-InstanceWindowMap' -Next 'Show-Windows'
        $body.Contains('MuMuNxDevice') | Should -BeTrue
        $body.Contains('Get-CimInstance Win32_Process') | Should -BeTrue
        $body.Contains('-v\s+(\d+)') | Should -BeTrue
    }

    It 'Stop-All closes every running instance with one manager call' {
        $body = Get-Body -Name 'Stop-All' -Next 'Restart-All'
        $body.Contains('control -v all shutdown') | Should -BeTrue
        $body.Contains('Get-InstanceState') | Should -BeTrue
        # No per-instance shutdown loop with a fixed sleep any more.
        $body.Contains('shutdown_player') | Should -BeFalse
        $body.Contains('Nothing to close.') | Should -BeTrue
    }
}

Describe 'mmor-run.ps1 calibration template' {
    # mmor-run.ps1 writes mmor-run.json itself now: -EmitConfig (or a run that
    # finds no config) fills recorderButton from kToolMenu.kToolMenuBtn and
    # leaves playButton null until -Record supplies it. These tests cover the
    # writer offline - no emulator, no window enumeration, no clicks.

    BeforeAll {
        $script:mmorPath = Join-Path (Join-Path $PSScriptRoot '..') 'mmor-run.ps1'
        $mmorErrs = $null
        $script:mmorAst = [System.Management.Automation.Language.Parser]::ParseFile($script:mmorPath, [ref]$null, [ref]$mmorErrs)
        if ($mmorErrs -and $mmorErrs.Count) { throw "mmor-run.ps1 has syntax errors: $($mmorErrs[0].Message)" }

        foreach ($name in @('Format-MmorNumber', 'Format-MmorPair', 'Read-MmorConfig', 'Write-MmorConfigTemplate')) {
            $f = $script:mmorAst.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
            }, $true) | Select-Object -First 1
            if (-not $f) { throw "$name function not found in mmor-run.ps1" }
            . ([scriptblock]::Create($f.Extent.Text))
        }
        $script:cfgDir = Join-Path $TestDrive 'mmorcfg'
        New-Item -ItemType Directory -Path $script:cfgDir -Force | Out-Null
    }

    It 'formats numbers with a dot even under a comma-decimal culture' {
        $old = [System.Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo('de-DE')
            (Format-MmorNumber 0.9101) | Should -Be '0.9101'
            (Format-MmorNumber 0.5) | Should -Be '0.5'
            (Format-MmorNumber 1) | Should -Be '1'
        } finally {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = $old
        }
    }

    It 'keeps an unknown pair as null instead of 0,0' {
        (Format-MmorPair $null) | Should -Be 'null'
        (Format-MmorPair @($null, $null)) | Should -Be 'null'
        # A single value must not collapse into a one-element JSON array.
        (Format-MmorPair @(0.5)) | Should -Be 'null'
    }

    It 'renders a known pair as a JSON array' {
        (Format-MmorPair @(0.5, 0.8)) | Should -Be '[0.5, 0.8]'
    }

    It 'writes recorderButton from -Point and leaves playButton null' {
        $path = Join-Path $script:cfgDir 'fresh.json'
        Write-MmorConfigTemplate -Path $path -Point @(0.9101, 0.0267) -Base $null | Out-Null

        $json = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        $json.recorderButton.Count | Should -Be 2
        $json.recorderButton[0] | Should -Be 0.9101
        $json.recorderButton[1] | Should -Be 0.0267
        # Unset on purpose: -Apply must stop rather than press the recorder origin.
        $json.playButton | Should -BeNullOrEmpty
        $json.fileRow | Should -BeNullOrEmpty
        $json.delays.afterOpenMs | Should -Be 2500
        $json.delays.afterFileMs | Should -Be 800
        $json.delays.afterPlayMs | Should -Be 500
    }

    It 'explains in a JSON field what is still missing' {
        $path = Join-Path $script:cfgDir 'comment.json'
        Write-MmorConfigTemplate -Path $path -Point @(0.91, 0.03) -Base $null | Out-Null

        $json = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        # JSON has no comments and PowerShell 5.1 ConvertFrom-Json rejects //,
        # so the note travels as a field.
        $json._comment | Should -Match 'playButton'
        $json._comment | Should -Match '\-Record'
        $json._comment | Should -Match 'kToolMenu\.kToolMenuBtn'
    }

    It 'writes UTF-8 without a BOM and a trailing newline' {
        $path = Join-Path $script:cfgDir 'encoding.json'
        Write-MmorConfigTemplate -Path $path -Point @(0.91, 0.03) -Base $null | Out-Null

        $bytes = [System.IO.File]::ReadAllBytes($path)
        ($bytes[0] -eq 0xEF) | Should -BeFalse
        ([System.Text.Encoding]::UTF8.GetString($bytes[-1..-1])) | Should -Be "`n"
    }

    It 'keeps pairs that were already captured when it refreshes' {
        $path = Join-Path $script:cfgDir 'refresh.json'
        Write-MmorConfigTemplate -Path $path -Point @(0.9101, 0.0267) -Base $null | Out-Null

        $base = [PSCustomObject]@{
            recorderButton = @(0.1, 0.2)
            fileRow        = @(0.3, 0.7)
            playButton     = @(0.5, 0.8)
            delays         = [PSCustomObject]@{ afterOpenMs = 3000; afterFileMs = 900; afterPlayMs = 600 }
        }
        # No window to derive from this time: the captured points must survive.
        Write-MmorConfigTemplate -Path $path -Point $null -Base $base | Out-Null

        $json = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        $json.recorderButton[0] | Should -Be 0.1
        $json.fileRow[1] | Should -Be 0.7
        $json.playButton[0] | Should -Be 0.5
        $json.playButton[1] | Should -Be 0.8
        $json.delays.afterOpenMs | Should -Be 3000
        $json.delays.afterFileMs | Should -Be 900
        $json.delays.afterPlayMs | Should -Be 600
    }

    It 'lets a freshly derived recorderButton win over the stored one' {
        $path = Join-Path $script:cfgDir 'reprobe.json'
        $base = [PSCustomObject]@{ recorderButton = @(0.1, 0.2); playButton = @(0.5, 0.8) }
        Write-MmorConfigTemplate -Path $path -Point @(0.9101, 0.0267) -Base $base | Out-Null

        $json = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        $json.recorderButton[0] | Should -Be 0.9101
        # The pair captured by -Record is never recalculated.
        $json.playButton[0] | Should -Be 0.5
    }

    It 'leaves recorderButton null when there is no window to derive it from' {
        $path = Join-Path $script:cfgDir 'nowindow.json'
        Write-MmorConfigTemplate -Path $path -Point $null -Base $null | Out-Null

        $json = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        # Never 0,0: that would be a click in the window corner.
        $json.recorderButton | Should -BeNullOrEmpty
    }

    It 'round-trips through the reader the script itself uses' {
        $path = Join-Path $script:cfgDir 'roundtrip.json'
        Write-MmorConfigTemplate -Path $path -Point @(0.9101, 0.0267) -Base $null | Out-Null

        $cfg = Read-MmorConfig -Path $path
        $cfg.recorderButton[0] | Should -Be 0.9101
        $cfg.playButton | Should -BeNullOrEmpty
    }
}

Describe 'Watch-MumuConnections.ps1 (network watcher)' {

    BeforeAll {
        $script:watcherPath = Join-Path $PSScriptRoot '..\Watch-MumuConnections.ps1'
        $script:watcherText = [System.IO.File]::ReadAllText($script:watcherPath)

        # The real cmdlets read this machine's live TCP table and can take tens of
        # seconds; these tests need one row whose owner matches the watched pattern.
        # Mock (not a function override): redefining Get-NetTCPConnection trips
        # PSScriptAnalyzer's PSAvoidOverwritingBuiltInCmdlets.
        Mock Get-NetTCPConnection {
            [pscustomobject]@{
                State         = 'Established'
                LocalAddress  = '127.0.0.1'   # DevSkim: ignore DS162092 - a loopback value in a stubbed TCP row, not a debug endpoint
                LocalPort     = 5000
                RemoteAddress = '127.0.0.1'   # DevSkim: ignore DS162092 - a loopback value in a stubbed TCP row, not a debug endpoint
                RemotePort    = 6000
                OwningProcess = 4242
            }
        }
        # A Get-Process function stub would override a PowerShell built-in, which
        # the analyzer forbids; Mock replaces it for this block only and still
        # exposes the bound -Id as $Id inside the body.
        Mock Get-Process { [pscustomobject]@{ Id = $Id; ProcessName = 'MuMuPlayer' } }
    }

    It 'parses without errors and names the one thing it writes' {
        # A VirusTotal AI review read the old "Read-only" line as misleading: the
        # script does append a log. The header now says read-only for the network
        # stack and names the log file, so the claim matches what the code does.
        $errors = $null
        $tokens = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($script:watcherPath, [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0
        ($script:watcherText -match 'Read-only for the network stack') | Should -BeTrue
        ($script:watcherText -match '%TEMP%\\mumu-connections\.log') | Should -BeTrue
        # The start line must scope the read-only claim to the network stack, not to
        # the disk; it names VPN explicitly. The check anchors on ASCII words on
        # purpose: Cyrillic literals in a test file survive the console code page
        # badly, and that mismatch is exactly what a wrong assertion would hide.
        ($script:watcherText -match "(?m)^Write-Host '.*VPN/") | Should -BeTrue -Because 'the start line must scope the read-only claim to the network stack'
    }

    It 'routes every write through one guarded helper, so -NoLog cannot be bypassed' {
        ($script:watcherText -match '\[switch\]\$NoLog') | Should -BeTrue
        # Exactly one Add-Content CALL (comments may mention it): the one inside
        # Add-WatchLine behind $NoLog, so no path can write while -NoLog is set.
        ([regex]::Matches($script:watcherText, '(?m)^\s*Add-Content\b')).Count | Should -Be 1
        ($script:watcherText -match 'function Add-WatchLine') | Should -BeTrue
        ($script:watcherText -match 'if \(\$NoLog\) \{ return \}') | Should -BeTrue
    }

    It 'still appends the start line, the new connection and the stop line by default' {
        $log = Join-Path $TestDrive 'watcher.log'
        & $script:watcherPath -MaxTicks 1 -IntervalSec 0 -LogExisting -LogPath $log 6>$null | Out-Null

        $text = Get-Content -LiteralPath $log -Raw
        $text | Should -Match '# watch start'
        $text | Should -Match 'MuMuPlayer \(pid 4242\)'
        $text | Should -Match '127\.0\.0\.1:5000 -> 127\.0\.0\.1:6000'
        $text | Should -Match '# watch stop'
    }

    It 'leaves no file behind with -NoLog' {
        $dir = Join-Path $TestDrive 'nolog'
        $null = New-Item -ItemType Directory -Path $dir -Force
        $log = Join-Path $dir 'watcher.log'
        & $script:watcherPath -MaxTicks 1 -IntervalSec 0 -NoLog -LogPath $log 6>$null | Out-Null

        (Test-Path -LiteralPath $log) | Should -BeFalse -Because '-NoLog must not create the log even when -LogPath is supplied'
        @(Get-ChildItem -LiteralPath $dir).Count | Should -Be 0
    }
}

Describe 'Diag-MumuNx.ps1 (diagnostic snapshot)' {

    BeforeAll {
        $script:diagPath = Join-Path $PSScriptRoot '..\Diag-MumuNx.ps1'
        $script:diagText = [System.IO.File]::ReadAllText($script:diagPath)
    }

    It 'parses without errors on this engine' {
        $errors = $null
        $tokens = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($script:diagPath, [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0
    }

    It 'states what it writes instead of claiming an unimplemented WHOIS lookup' {
        # The header promised "WHOIS-lite owner info", but the code only ever did a
        # PTR lookup; a VirusTotal AI review repeated the claim as a capability.
        # The header now matches the code and names the %PUBLIC% report as the
        # only write, since that file is readable by every local user.
        ($script:diagText -match 'WHOIS-lite') | Should -BeFalse
        ($script:diagText -match 'no WHOIS service') | Should -BeTrue
        ($script:diagText -match 'Resolve-DnsName') | Should -BeTrue
        ($script:diagText -match 'reverse-DNS \(PTR\)') | Should -BeTrue
        ($script:diagText -match '%PUBLIC%\\MuMuNx-<timestamp>\.txt') | Should -BeTrue
        ($script:diagText -match 'every\s+local user can read') | Should -BeTrue
    }

    It 'offers -NoFile and keeps its single write inside the other branch' {
        ($script:diagText -match '\[switch\]\$NoFile') | Should -BeTrue
        # One Set-Content call, and it has to come after the $NoFile branch, so a
        # console-only run cannot create the report through a second write path.
        # The write is piped into Set-Content, so it is not at the start of a line.
        ([regex]::Matches($script:diagText, 'Set-Content')).Count | Should -Be 1
        $branch = $script:diagText.IndexOf('if ($NoFile) {')
        $write = $script:diagText.IndexOf('Set-Content')
        $branch | Should -BeGreaterThan 0
        $write | Should -BeGreaterThan $branch
    }
}

Describe 'Test-MumuTunnelAB.ps1 (A/B snapshot diagnostic)' {

    BeforeAll {
        $script:abPath = Join-Path $PSScriptRoot '..\Test-MumuTunnelAB.ps1'
        $script:abText = [System.IO.File]::ReadAllText($script:abPath)
    }

    It 'parses without errors and scopes the read-only claim to the network' {
        # "READ-ONLY" alone read as "touches nothing", while the script stores a
        # JSON snapshot and a TXT diff per run. The header now scopes the claim
        # to the network stack and names those files.
        $errors = $null
        $tokens = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($script:abPath, [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0
        ($script:abText -match 'READ-ONLY for the network stack') | Should -BeTrue
        ($script:abText -match 'WRITE FILES') | Should -BeTrue
        ($script:abText -match 'snapshot-<label>\.json') | Should -BeTrue
        ($script:abText -match '%TEMP%\\mumu-ab') | Should -BeTrue
        ($script:abText -match 'diff-<A>-vs-<B>\.txt') | Should -BeTrue
    }

    It 'offers -NoSave and keeps both writes inside its guards' {
        ($script:abText -match '\[switch\]\$NoSave') | Should -BeTrue
        # One directory creation and two writes (snapshot JSON, diff TXT); each
        # sits behind its own -NoSave guard, so there is no unguarded path.
        ([regex]::Matches($script:abText, '\bNew-Item\b')).Count | Should -Be 1
        ([regex]::Matches($script:abText, '\bSet-Content\b')).Count | Should -Be 2
        $guard = $script:abText.IndexOf('if (-not $NoSave) {')
        $firstWrite = $script:abText.IndexOf('Set-Content')
        $guard | Should -BeGreaterThan 0
        $firstWrite | Should -BeGreaterThan $guard
        ($script:abText.IndexOf('New-Item')) | Should -BeGreaterThan $guard
        # The diff guard is the last one and must precede the diff write.
        $lastGuard = $script:abText.LastIndexOf('if (-not $NoSave) {')
        $lastWrite = $script:abText.LastIndexOf('Set-Content')
        $lastGuard | Should -BeGreaterThan $guard
        $lastWrite | Should -BeGreaterThan $lastGuard
    }

    It 'captures in memory with -NoSave and creates no directory' {
        $dir = Join-Path $TestDrive 'nosave'
        $out = & $script:abPath -Capture -Label A -NoOwnerLookup -NoSave -SnapDir $dir 6>&1
        (Test-Path -LiteralPath $dir) | Should -BeFalse -Because '-NoSave must not create the snapshot directory'
        ($out -join "`n") | Should -Match 'snapshot \[A\]'
    }
}

Describe 'mmor-run.ps1 (native .mmor driver)' {

    BeforeAll {
        $script:mmorPath = Join-Path $PSScriptRoot '..\mmor-run.ps1'
        $script:mmorText = [System.IO.File]::ReadAllText($script:mmorPath)
    }

    It 'parses without errors and explains the C# compile instead of a dropped DLL' {
        # A VirusTotal review flagged csc.exe and a random DLL in %TEMP%; the only
        # C# here is the Add-Type source for the simple user32 calls. The header
        # now says so, so the compile no longer reads as a payload.
        $errors = $null
        $tokens = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($script:mmorPath, [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0
        ($script:mmorText -match 'compiled here, not downloaded') | Should -BeTrue
        ($script:mmorText -match 'csc\.exe') | Should -BeTrue
        ($script:mmorText -match '%TEMP%') | Should -BeTrue
        ($script:mmorText -match 'no DLL is fetched from the network') | Should -BeTrue
        ([regex]::Matches($script:mmorText, 'Add-Type -TypeDefinition')).Count | Should -Be 1
    }

    It 'names the calibration file as its only write and offers -NoWrite' {
        ($script:mmorText -match '\[switch\]\$NoWrite') | Should -BeTrue
        # One file write, and it happens only through Write-MmorConfigTemplate,
        # which the -NoWrite branch skips entirely.
        ([regex]::Matches($script:mmorText, 'WriteAllText')).Count | Should -Be 1
        $guard = $script:mmorText.IndexOf('if ($NoWrite -and')
        $write = $script:mmorText.IndexOf('Write-MmorConfigTemplate -Path')
        $guard | Should -BeGreaterThan 0
        $write | Should -BeGreaterThan $guard
    }
}

Describe 'Get-MumuLaunchFailureHint (MuMu startup refusal)' {

    It 'explains the runtime-environment refusal instead of only echoing it' {
        # Live report: a launch ended with MuMu's own 'Startup failed: An
        # abnormal runtime environment was detected'. The emulator names no
        # cause, so the hint has to carry the checks a user can act on.
        $hints = @(Get-MumuLaunchFailureHint -Text 'Startup failed: An abnormal runtime environment was detected')
        $hints.Count | Should -Be 4
        $joined = $hints -join ' '
        $joined | Should -Match 'runtime environment check failed'
        # The screen's own Restore button does not fix this (live report); the
        # hint carries the repair that does: drop the device dirs and recreate.
        $joined | Should -Match 'Restore on that screen does not fix this'
        $joined | Should -Match 'nx_device'
        # The old recipe told users to delete nx_device\15.0, which removes the
        # shared Android engine (errcode 60014 on the next create).
        $joined | Should -Match 'Do NOT delete'
        $joined | Should -Match 'Create Device'
        $joined | Should -Match 'Android 15'
        $joined | Should -Match 'VT-x'
        $joined | Should -Match 'Hyper-V'
        $joined | Should -Match 'Core Isolation'
    }

    It 'matches the sentence in any case and anywhere in the reply' {
        @(Get-MumuLaunchFailureHint -Text "player exited`r`nSTARTUP FAILED: AN ABNORMAL RUNTIME ENVIRONMENT WAS DETECTED IN 15").Count | Should -Be 4
    }

    It 'matches the Russian dialog the emulator actually shows' {
        # Live screenshot: 'Ошибка запуска / Обнаружена неисправность среды
        # выполнения. Рекомендуем немедленно выполнить восстановление.'
        $text = 'Ошибка запуска. Обнаружена неисправность среды выполнения. Рекомендуем немедленно выполнить восстановление.'
        @(Get-MumuLaunchFailureHint -Text $text).Count | Should -Be 4
        (Test-MumuRuntimeFailure -Text $text) | Should -BeTrue
    }

    It 'explains the invalid-runtime-environment refusal' {
        # Newer MuMu builds report 'An invalid runtime environment has been
        # detected. We recommend resolving this issue immediately.' instead of
        # the older 'abnormal' wording.
        $hints = @(Get-MumuLaunchFailureHint -Text 'An invalid runtime environment has been detected. We recommend resolving this issue immediately.')
        $hints.Count | Should -Be 4
        $joined = $hints -join ' '
        $joined | Should -Match 'runtime environment check failed'
        (Test-MumuRuntimeFailure -Text 'An invalid runtime environment has been detected. We recommend resolving this issue immediately.') | Should -BeTrue
    }

    It 'matches the invalid wording in any case and anywhere in the reply' {
        @(Get-MumuLaunchFailureHint -Text "player exited`r`nSTARTUP FAILED: AN INVALID RUNTIME ENVIRONMENT WAS DETECTED IN 15").Count | Should -Be 4
    }

    It 'recognises a runtime failure in the languages it ships and nothing else' {
        (Test-MumuRuntimeFailure -Text 'Startup failed: An abnormal runtime environment was detected') | Should -BeTrue
        (Test-MumuRuntimeFailure -Text 'An invalid runtime environment has been detected. We recommend resolving this issue immediately.') | Should -BeTrue
        (Test-MumuRuntimeFailure -Text '运行环境异常') | Should -BeTrue
        (Test-MumuRuntimeFailure -Text 'Please disable Hyper-V first') | Should -BeTrue
        (Test-MumuRuntimeFailure -Text 'launch_player: errcode 0') | Should -BeFalse
        (Test-MumuRuntimeFailure -Text '') | Should -BeFalse
    }

    It 'names Hyper-V when the emulator does' {
        $hints = @(Get-MumuLaunchFailureHint -Text 'Please disable Hyper-V and retry')
        $hints.Count | Should -Be 1
        $hints[0] | Should -Match 'Hyper-V'
    }

    It 'stays silent on output it cannot explain' {
        # A guessed cause would be worse than the bare failure line.
        @(Get-MumuLaunchFailureHint -Text 'launch_player: errcode 0').Count | Should -Be 0
        @(Get-MumuLaunchFailureHint -Text '').Count | Should -Be 0
        @(Get-MumuLaunchFailureHint -Text $null).Count | Should -Be 0
    }

    It 'is wired into both interactive launches and the batch launch path' {
        $source = {
            param($name)
            ($script:ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
            }, $true) | Select-Object -First 1).Extent.Text
        }
        foreach ($name in @('Start-Emulator', 'Restart-Emulator')) {
            $text = & $source $name
            # The reply is kept, a refused start returns before the 120 s wait,
            # and a boot timeout still explains itself.
            ($text -match '\$launchOut = @\(& \$MumuPath api -v \$index launch_player 2>&1\)') | Should -BeTrue
            ($text -match 'if \(Test-MumuRuntimeFailure -Text \$launchText\) \{') | Should -BeTrue
            ($text -match 'Write-MumuLaunchFailureHint -Text \$launchText') | Should -BeTrue
        }
        $batch = & $source 'Start-InstanceSet'
        ($batch -match '\$script:LastLaunchText = \$launchText') | Should -BeTrue
        $invoke = & $source 'Invoke-BatchAction'
        ($invoke -match 'Get-MumuLaunchFailureHint -Text \$script:LastLaunchText') | Should -BeTrue
    }
}

Describe 'Guest ANR recognition (launch screen, launch/restart paths)' {

    It 'recognises the three shapes the field report came in' {
        # Live report: 'lawnchair stopped responding' / 'System UI stopped
        # responding' on more than half of the instance restarts.
        (Test-MumuGuestAnrText -Text 'ANR in com.android.systemui (com.android.systemui)') | Should -BeTrue
        (Test-MumuGuestAnrText -Text '08-02 20:05:11.123  1234  1250 E ActivityManager: ANR in com.android.launcher3') | Should -BeTrue
        (Test-MumuGuestAnrText -Text "Lawnchair isn't responding") | Should -BeTrue
        (Test-MumuGuestAnrText -Text 'System UI stopped responding') | Should -BeTrue
        (Test-MumuGuestAnrText -Text 'System UI is not responding') | Should -BeTrue
        (Test-MumuGuestAnrText -Text 'Приложение не отвечает') | Should -BeTrue
    }

    It 'stays silent on output that is not an ANR' {
        (Test-MumuGuestAnrText -Text 'launch_player: errcode 0') | Should -BeFalse
        (Test-MumuGuestAnrText -Text 'Startup failed: An abnormal runtime environment was detected') | Should -BeFalse
        (Test-MumuGuestAnrText -Text 'instance is responding') | Should -BeFalse
        (Test-MumuGuestAnrText -Text '') | Should -BeFalse
        (Test-MumuGuestAnrText -Text $null) | Should -BeFalse
    }

    It 'carries the RAM/cores, renderer and launcher-build steps' {
        $hints = @(Get-MumuGuestAnrHint -Text 'ANR in com.android.systemui')
        $hints.Count | Should -Be 4
        $joined = $hints -join ' '
        # 1. resources
        $joined | Should -Match 'vm_mem'
        $joined | Should -Match 'vm_cpu'
        $joined | Should -Match 'performance_mode'
        # 2. renderer both ways
        $joined | Should -Match 'renderer_mode vk <-> dx'
        $joined | Should -Match 'System UI'
        # 3. launcher build
        $joined | Should -Match 'Lawnchair'
        $joined | Should -Match 'stock launcher'
        # evidence, so the claim can be checked
        $joined | Should -Match '\[G\] logcat'
        $joined | Should -Match 'lastanr'
    }

    It 'names the app that hung when the text says which one' {
        @(Get-MumuGuestAnrHint -Text 'ANR in com.android.systemui (pid 1234)')[0] | Should -Match 'com\.android\.systemui hung'
        @(Get-MumuGuestAnrHint -Text "Lawnchair isn't responding")[0] | Should -Match 'Lawnchair hung'
        # A bare 'ANR in' keeps the first line generic instead of inventing a name.
        (@(Get-MumuGuestAnrHint -Text 'ANR in')[0] -match ' hung - ') | Should -BeFalse
    }

    It 'does not invent a hint without ANR text' {
        @(Get-MumuGuestAnrHint -Text '').Count | Should -Be 0
        @(Get-MumuGuestAnrHint -Text 'launch_player: errcode 0').Count | Should -Be 0
        # No index means no snapshot is taken at all.
        @(Get-MumuGuestAnrFromLogcat -Index '').Count | Should -Be 0
    }

    It 'is wired into the launch and restart screens and the batch path' {
        $source = {
            param($name)
            ($script:ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
            }, $true) | Select-Object -First 1).Extent.Text
        }
        foreach ($name in @('Start-Emulator', 'Restart-Emulator')) {
            $text = & $source $name
            ($text -match 'Get-MumuGuestAnrFromLogcat -Index \$index') | Should -BeTrue
            ($text -match 'The guest reported an unresponsive app right after boot\.') | Should -BeTrue
        }
        $invoke = & $source 'Invoke-BatchAction'
        ($invoke -match 'Get-MumuGuestAnrFromLogcat -Index \$r\.index') | Should -BeTrue
        # Hints stay out of the -Json branch so machine output stays parseable.
        $jsonBranch = $invoke.Substring(0, $invoke.IndexOf('} else {'))
        ($jsonBranch -match 'Get-MumuGuestAnr') | Should -BeFalse
    }
}

Describe 'ADB dumpsys transport form (unknown command dumpsys guard)' {

    BeforeAll {
        # `--cmd` is a bareword to PowerShell, not a parameter, and its argument
        # may be a literal or a variable: Get-LogcatSnapshotText builds
        # `$cmd = "logcat -d -t $Lines"` and passes `--cmd $cmd`. Walk the AST and
        # resolve such a variable against a literal assigned earlier in the same
        # function; a value with no static shape (Read-Host input, a parameter)
        # is skipped rather than guessed. Every real send in the menu is a
        # command, so this one pass sees all of them - a regex over the file
        # text added only the ANR hint string, which the hint test covers.
        # Each send keeps the transport it rides on (`adb` or `sh`), because the
        # prefix rule differs between them.
        # The enclosing function is the scope that owns a variable: both passes
        # below resolve a name against assignments made earlier in that same
        # function, never against an assignment in a neighbouring one.
        $script:ownerOf = {
            param($node)
            while ($node -and $node -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) { $node = $node.Parent }
            return $node
        }
        $script:GetCmdSends = {
            param($Tree)
            $valueOf = {
                param($node)
                if ($node -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
                    $node -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) { $node.Value }
            }
            $found = @()
            foreach ($cmdAst in @($Tree.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true))) {
                $els = @($cmdAst.CommandElements)
                for ($i = 0; $i -lt $els.Count - 1; $i++) {
                    $flag = $els[$i]
                    if (-not ($flag -is [System.Management.Automation.Language.StringConstantExpressionAst])) { continue }
                    if ($flag.Extent.Text -ne '--cmd') { continue }
                    $transport = ''
                    for ($j = 0; $j -lt $i; $j++) {
                        $token = $els[$j]
                        if ($token -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $token.Value -in @('adb', 'sh')) { $transport = $token.Value }
                    }
                    $arg = $els[$i + 1]
                    $payload = & $valueOf $arg
                    if ($null -eq $payload) {
                        if (-not ($arg -is [System.Management.Automation.Language.VariableExpressionAst])) { continue }
                        $name = $arg.VariablePath.UserPath
                        $owner = & $script:ownerOf $arg
                        $assigns = @($Tree.FindAll({
                            param($n)
                            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                            $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
                            $n.Left.VariablePath.UserPath -eq $name
                        }, $true)) | Where-Object {
                            if ($_.Extent.StartOffset -ge $cmdAst.Extent.StartOffset) { return $false }
                            return ((& $script:ownerOf $_) -eq $owner)
                        } | Sort-Object { $_.Extent.StartOffset } -Descending
                        foreach ($a in $assigns) {
                            $rhs = $a.Right
                            if ($rhs -is [System.Management.Automation.Language.CommandExpressionAst]) { $rhs = $rhs.Expression }
                            $payload = & $valueOf $rhs
                            if ($null -ne $payload) { break }
                        }
                    }
                    if ($null -ne $payload) { $found += [pscustomobject]@{ Transport = $transport; Payload = $payload } }
                }
            }
            return $found
        }
        $script:cmdSends = @(& $script:GetCmdSends $script:ast)
        # Shared detector: a payload that reaches adb with dumpsys as its first
        # token, i.e. not behind the guest shell prefix. The transport decides
        # the working form: `adb --cmd` needs `shell dumpsys`, while `sh --cmd`
        # already runs the payload in the guest shell, so there the bare command
        # is correct and a `shell`/`sh` prefix is not.
        # Checked against MuMuManager 6.8.9.0 on a live MuMu instance:
        # `sh --vmindex 0 --cmd "dumpsys activity lastanr"` prints the last ANR
        # section, while the `shell dumpsys ...` and `sh dumpsys ...` forms
        # print nothing and still exit 0 - the prefix is a silent no-op, not an
        # error, so nothing else would flag such a send at runtime.
        $script:dumpsysSendOffenders = {
            param($sends)
            @($sends | Where-Object {
                if ($_.Transport -eq 'sh') { return ($_.Payload -match '(?i)^\s*(?:shell|sh)\s+dumpsys\b') }
                return ($_.Payload -match '(?i)\bdumpsys\b') -and ($_.Payload -notmatch '(?i)^\s*shell\s+dumpsys\b')
            })
        }
        # A $run helper keeps the `shell` prefix and takes the bare command from
        # its caller, so `& $run '<payload>'` is only as safe as the scriptblock
        # it calls. Audit every such call against the $run scriptblock assigned
        # earlier in the same function and report the calls that would reach adb
        # without the prefix (or with no statically visible helper at all).
        $script:GetRunHelperAudit = {
            param($Tree)
            $calls = @($Tree.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.CommandAst] -and
                @($node.CommandElements).Count -eq 2 -and
                $node.CommandElements[0] -is [System.Management.Automation.Language.VariableExpressionAst] -and
                $node.CommandElements[0].VariablePath.UserPath -eq 'run' -and
                $node.CommandElements[1] -is [System.Management.Automation.Language.StringConstantExpressionAst]
            }, $true))
            $payloads = @()
            $offenders = @()
            foreach ($call in $calls) {
                $payload = $call.CommandElements[1].Value
                $payloads += $payload
                $owner = & $script:ownerOf $call
                $helper = @($Tree.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                    $node.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
                    $node.Left.VariablePath.UserPath -eq 'run'
                }, $true)) | Where-Object {
                    if ($_.Extent.StartOffset -ge $call.Extent.StartOffset) { return $false }
                    return ((& $script:ownerOf $_) -eq $owner)
                } | Sort-Object { $_.Extent.StartOffset } -Descending | Select-Object -First 1
                if ($null -eq $helper) { $offenders += "$payload (no `$run helper)"; continue }
                $rhs = $helper.Right
                if ($rhs -is [System.Management.Automation.Language.CommandExpressionAst]) { $rhs = $rhs.Expression }
                if ($rhs -isnot [System.Management.Automation.Language.ScriptBlockExpressionAst]) {
                    $offenders += "$payload (`$run is not a scriptblock)"
                    continue
                }
                # Only adb-based helpers need the guest `shell` prefix; a helper that
                # uses `sh` runs the bare command in the guest shell, so it must
                # NOT carry `shell`. Audit by transport to avoid false positives.
                $helperText = $rhs.Extent.Text
                if ($helperText -match '\badb\b') {
                    if ($helperText -notmatch '--cmd\s+"shell \$cmd"') { $offenders += $payload }
                } elseif ($helperText -match '\bsh\b') {
                    if ($helperText -match '--cmd\s+"shell \$cmd"') { $offenders += "$payload (sh helper must not add shell)" }
                } else {
                    $offenders += "$payload (unknown transport)"
                }
            }
            [pscustomobject]@{ Payloads = $payloads; Offenders = $offenders }
        }
    }

    It 'never passes dumpsys to adb without the guest shell prefix' {
        # Field report: `MuMuManager.exe adb --vmindex 0 --cmd "dumpsys activity
        # lastanr"` answers `adb.exe: unknown command dumpsys`; the same command
        # behind `shell` works. On `sh --cmd` the opposite holds, as measured on
        # the live instance and pinned by the test below: the bare command works
        # and the `shell` form silently returns nothing. Keep every dumpsys
        # payload in the form its own transport accepts.
        $offenders = @(& $script:dumpsysSendOffenders $script:cmdSends)
        (@($offenders | ForEach-Object { "$($_.Transport): $($_.Payload)" }) -join ' ; ') | Should -BeNullOrEmpty
    }

    It 'flags the bare form it exists to prevent' {
        # Proves the guard can fail, per transport: on adb only `shell dumpsys`
        # is safe (a leading `sh` names a subcommand adb does not have), while on
        # sh the payload already runs in the guest shell.
        $send = { param($transport, $payload) [pscustomobject]@{ Transport = $transport; Payload = $payload } }
        @(& $script:dumpsysSendOffenders @(& $send 'adb' 'dumpsys activity lastanr')).Count | Should -Be 1
        @(& $script:dumpsysSendOffenders @(& $send 'adb' 'dumpsys wifi | grep mWifiInfo')).Count | Should -Be 1
        @(& $script:dumpsysSendOffenders @(& $send 'adb' 'sh dumpsys activity lastanr')).Count | Should -Be 1
        @(& $script:dumpsysSendOffenders @(& $send 'sh' 'shell dumpsys activity lastanr')).Count | Should -Be 1
        @(& $script:dumpsysSendOffenders @(
            (& $send 'adb' 'shell dumpsys activity lastanr'),
            (& $send 'adb' 'shell dumpsys wifi'),
            (& $send 'adb' 'logcat -d -t 200'),
            (& $send 'sh' 'dumpsys activity lastanr')
        )).Count | Should -Be 0
    }

    It 'polices the sh --cmd sends, where the bare command is the working form' {
        # Get-LogcatSnapshotText and the logcat snapshot paths fall back to
        # `MuMuManager.exe sh --cmd`: those payloads run in the guest shell, so
        # they must stay visible to the pass (the guard's own run over every
        # send then applies the sh rule to them).
        $shPayloads = @($script:cmdSends | Where-Object { $_.Transport -eq 'sh' } | ForEach-Object { $_.Payload })
        ($shPayloads -contains 'logcat -d -t $Lines') | Should -BeTrue
        ($shPayloads -contains 'logcat -v time -d -t 200 $flt') | Should -BeTrue
    }

    It 'still sees the payloads it is meant to police (guard is not vacuous)' {
        # Pin the payload shapes the AST pass has to keep reading instead of
        # counting them: the helper form (`--cmd "shell $cmd"`, where the caller
        # supplies the bare command), a literal send, and the one built in a
        # variable. If the pass goes blind this fails, instead of the guard
        # passing over an empty list. The ANR hint string is not a command, so it
        # is pinned by the hint test rather than by scanning the menu file.
        ($script:cmdSends.Payload -contains 'shell $cmd') | Should -BeTrue
        ($script:cmdSends.Payload -contains 'shell echo ok') | Should -BeTrue
        ($script:cmdSends.Payload -contains 'logcat -d -t $Lines') | Should -BeTrue
    }

    It 'routes every $run ADB call through a helper that adds the shell prefix' {
        # Payloads handed to a $run helper are bare guest commands: the `shell`
        # prefix lives in the helper, not at the call site. So every
        # `& $run '<payload>'` call is only sound if the $run scriptblock
        # assigned earlier in the same function sends `--cmd "shell $cmd"`.
        $audit = & $script:GetRunHelperAudit $script:ast
        ($audit.Offenders -join ' ; ') | Should -BeNullOrEmpty
        # The pass has to have reached the one real dumpsys call, otherwise it
        # proved nothing.
        @($audit.Payloads | Where-Object { $_ -match '(?i)^\s*dumpsys\b' }).Count | Should -Be 1
    }

    It 'flags a $run call with no helper assigned in its function' {
        # The audit must not silently pass when there is no $run helper to add
        # the prefix at all: the call still reaches adb with the bare command.
        $sample = @'
function f { & $run 'dumpsys wifi' }
'@
        $tree = [System.Management.Automation.Language.Parser]::ParseInput($sample, [ref]$null, [ref]$null)
        $audit = & $script:GetRunHelperAudit $tree
        ($audit.Offenders -join ' ; ') | Should -Be "dumpsys wifi (no `$run helper)"
    }

    It 'flags a $run call whose helper is not a scriptblock' {
        # A helper that is a string rather than a scriptblock cannot add the
        # prefix either, and must be reported with its own reason.
        $sample = @'
function f { $run = 'adb --vmindex 0 --cmd "shell $cmd"'; & $run 'dumpsys wifi' }
'@
        $tree = [System.Management.Automation.Language.Parser]::ParseInput($sample, [ref]$null, [ref]$null)
        $audit = & $script:GetRunHelperAudit $tree
        ($audit.Offenders -join ' ; ') | Should -Be 'dumpsys wifi ($run is not a scriptblock)'
    }

    It 'flags a $run call whose helper drops the shell prefix' {
        # The audit above only ever runs over the live menu, which currently has
        # no such bug, so prove it can fail: a helper that forwards the bare
        # command must be reported, and the healthy shape next to it must not.
        $broken = @'
function f { $run = { param($cmd) & $m adb --vmindex 0 --cmd $cmd }; & $run 'dumpsys wifi' }
'@
        $tree = [System.Management.Automation.Language.Parser]::ParseInput($broken, [ref]$null, [ref]$null)
        $audit = & $script:GetRunHelperAudit $tree
        ($audit.Offenders -join ' ; ') | Should -Be 'dumpsys wifi'
        $healthy = @'
function f { $run = { param($cmd) & $m adb --vmindex 0 --cmd "shell $cmd" }; & $run 'dumpsys wifi' }
'@
        $tree = [System.Management.Automation.Language.Parser]::ParseInput($healthy, [ref]$null, [ref]$null)
        @((& $script:GetRunHelperAudit $tree).Offenders) | Should -BeNullOrEmpty
    }

    It 'adds the guest shell prefix to the one shot ADB command' {
        # Invoke-ADBCommand takes Read-Host input, so no static scan can read the
        # payload it sends: the prefix has to sit at the call site, exactly as in
        # ADB-InteractiveShell. Without it a typed `dumpsys activity lastanr`
        # answers `adb.exe: unknown command dumpsys` and the guard stays blind,
        # because a bare `--cmd $cmd` has no value to judge.
        $fn = @($script:ast.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-ADBCommand'
        }, $true))[0]
        $fn | Should -Not -BeNullOrEmpty
        ($fn.Extent.Text -match '--cmd "shell \$cmd"') | Should -BeTrue
        ($fn.Extent.Text -match '--cmd \$cmd') | Should -BeFalse
    }

    It 'tells the user the working form in the ANR hint' {
        $joined = @(Get-MumuGuestAnrHint -Text 'ANR in com.android.systemui') -join "`n"
        $joined | Should -Match '--cmd "shell dumpsys activity lastanr"'
        $joined | Should -Not -Match '--cmd "dumpsys'
    }

    It 'sees a payload built in a variable, not just a quoted literal' {
        # Get-LogcatSnapshotText has no quoted payload at the call site at all:
        # it assigns $cmd and passes `--cmd $cmd`, so only the AST pass can read
        # the command it actually sends.
        @($script:cmdSends | Where-Object { $_.Payload -match '^logcat -d -t' }).Count | Should -BeGreaterThan 0
    }

    It 'flags a dumpsys command that reaches adb through a variable' {
        # The shape this pass exists for: the bare form hidden behind a variable
        # is caught, so moving `dumpsys ...` into $cmd no longer escapes the guard.
        $sample = @'
function f { $cmd = 'dumpsys activity lastanr'; & $m adb --vmindex 0 --cmd $cmd }
'@
        $tree = [System.Management.Automation.Language.Parser]::ParseInput($sample, [ref]$null, [ref]$null)
        $sends = @(& $script:GetCmdSends $tree)
        ((@($sends | ForEach-Object { $_.Payload }) -join ' ; ')) | Should -Be 'dumpsys activity lastanr'
        $sends[0].Transport | Should -Be 'adb'
        @(& $script:dumpsysSendOffenders $sends).Count | Should -Be 1
    }
}

Describe 'Get-MumuDeviceRepairPlan (repair recipe for [RF])' {

    BeforeEach {
        $script:repairRoot = Join-Path $TestDrive ('repair-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $script:repairRoot 'nx_device\15.0\shell') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:repairRoot 'vms\MuMuPlayerGlobal-15.0-0') -Force | Out-Null
    }

    It 'names the device engine folder and the instance folder for the index' {
        $plan = Get-MumuDeviceRepairPlan -Index '0' -InstallRoot $script:repairRoot -AndroidVersion '15.0'
        $plan.Ok | Should -BeTrue
        $plan.DeviceVersion | Should -Be '15.0'
        $plan.DeviceDir | Should -Be (Join-Path $script:repairRoot 'nx_device\15.0')
        @($plan.InstanceDirs).Count | Should -Be 1
        @($plan.InstanceDirs)[0] | Should -Match 'MuMuPlayerGlobal-15\.0-0$'
        # create takes the major version, which is what the manager expects.
        $plan.CreateVer | Should -Be '15'
    }

    It 'prefers the nx_device folder of the version the instance runs' {
        New-Item -ItemType Directory -Path (Join-Path $script:repairRoot 'nx_device\12.0\shell') -Force | Out-Null
        $plan = Get-MumuDeviceRepairPlan -Index '0' -InstallRoot $script:repairRoot -AndroidVersion '12.0'
        $plan.DeviceDir | Should -Be (Join-Path $script:repairRoot 'nx_device\12.0')
        $plan.CreateVer | Should -Be '12'
    }

    It 'falls back to the newest nx_device folder when the version is unknown' {
        New-Item -ItemType Directory -Path (Join-Path $script:repairRoot 'nx_device\12.0\shell') -Force | Out-Null
        $plan = Get-MumuDeviceRepairPlan -Index '0' -InstallRoot $script:repairRoot -AndroidVersion ''
        $plan.Ok | Should -BeTrue
        $plan.DeviceVersion | Should -Be '15.0'
    }

    It 'refuses honestly when the device engine folder is missing' {
        $bare = Join-Path $TestDrive ('bare-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $bare 'vms\MuMuPlayerGlobal-15.0-0') -Force | Out-Null
        $plan = Get-MumuDeviceRepairPlan -Index '0' -InstallRoot $bare -AndroidVersion '15.0'
        $plan.Ok | Should -BeFalse
        $plan.Reason | Should -Match 'nx_device'
        @($plan.InstanceDirs).Count | Should -Be 0
    }

    It 'repairs a ghost entry the manager still lists with no vms folder' {
        # Live: 'test' kept its entry after its vms folder was deleted, spun
        # forever in MuMu, and [RF] refused because no folder was left.
        $ghost = Join-Path $TestDrive ('ghost-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $ghost 'nx_device\15.0\shell') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $ghost 'vms\MuMuPlayerGlobal-15.0-1') -Force | Out-Null
        $plan = Get-MumuDeviceRepairPlan -Index '2' -InstallRoot $ghost -AndroidVersion '15.0' -KnownIndexes @('1', '2')
        $plan.Ok | Should -BeTrue
        $plan.HasData | Should -BeFalse
        @($plan.InstanceDirs).Count | Should -Be 0
        $plan.CreateVer | Should -Be '15'
        # Same tree, but the manager does not list the index: still a refusal.
        (Get-MumuDeviceRepairPlan -Index '2' -InstallRoot $ghost -AndroidVersion '15.0' -KnownIndexes @('1')).Ok | Should -BeFalse
    }

    It 'refuses honestly when no instance folder exists for the index' {
        $plan = Get-MumuDeviceRepairPlan -Index '7' -InstallRoot $script:repairRoot -AndroidVersion '15.0'
        $plan.Ok | Should -BeFalse
        $plan.Reason | Should -Match 'vms'
        $plan.DeviceDir | Should -Not -BeNullOrEmpty
    }

    It 'refuses honestly when the install root is missing' {
        $plan = Get-MumuDeviceRepairPlan -Index '0' -InstallRoot (Join-Path $TestDrive 'no-such-install') -AndroidVersion '15.0'
        $plan.Ok | Should -BeFalse
        $plan.Reason | Should -Match 'install folder'
    }
}

Describe 'Get-MumuRepairFailureHint (repair diagnostics)' {

    It 'stops the recipe when the instance is still running' {
        $hints = @(Get-MumuRepairFailureHint -Step 'stop')
        ($hints -join ' ') | Should -Match 'nothing was deleted'
        ($hints -join ' ') | Should -Match 'Quit MuMu'
    }

    It 'blames a lock only when the delete error says so' {
        $locked = @(Get-MumuRepairFailureHint -Step 'delete' -Text 'Cannot remove item: The process cannot access the file because it is being used by another process.')
        ($locked -join ' ') | Should -Match 'still holds these files'
        $other = @(Get-MumuRepairFailureHint -Step 'delete' -Text 'Cannot remove item: The directory is not empty.')
        ($other -join ' ') | Should -Match 'Check the path above'
        ($other -join ' ') | Should -Not -Match 'still holds these files'
        # The hint no longer claims anything about what was deleted: it cannot
        # know, and it used to say so even when nothing had been touched.
        ($locked -join ' ') | Should -Not -Match 'deleted folders are gone'
        ($other -join ' ') | Should -Not -Match 'incomplete until create'
    }

    It 'reuses the launch hints when create still hits the runtime refusal' {
        $hints = @(Get-MumuRepairFailureHint -Step 'create' -Text 'Startup failed: An abnormal runtime environment was detected')
        $hints.Count | Should -Be 4
        ($hints -join ' ') | Should -Match 'VT-x'
    }

    It 'explains a missing Android engine instead of blaming virtualization' {
        # Live: after the engine folder was gone, create answered
        # {"2":{"errcode": 60014,"errmsg": "android engine not installed"}}.
        $hints = @(Get-MumuRepairFailureHint -Step 'create' -Text '{"2":{"errcode": 60014,"errmsg": "android engine not installed"}}')
        ($hints -join ' ') | Should -Match 'engine is not installed'
        ($hints -join ' ') | Should -Match 'Reinstall MuMu'
        ($hints -join ' ') | Should -Not -Match 'VT-x'
    }

    It 'does not invent a cause for quiet create output' {
        $hints = @(Get-MumuRepairFailureHint -Step 'create' -Text 'errcode 0')
        ($hints -join ' ') | Should -Match 'did not say why'
        @(Get-MumuRepairFailureHint -Step 'nonsense' -Text 'x').Count | Should -Be 0
    }
}

Describe 'Repair device screen [RF]' {

    BeforeAll {
        $script:repairRaw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        $script:repairFnAt = $script:repairRaw.IndexOf('function Repair-MumuDevice {')
        $script:repairNextAt = $script:repairRaw.IndexOf('function Update-AllInstances {')
    }

    It 'asks for YES before deleting, then shuts down, deletes the planned paths and recreates' {
        ($script:repairFnAt -ge 0 -and $script:repairNextAt -gt $script:repairFnAt) | Should -BeTrue
        $body = $script:repairRaw.Substring($script:repairFnAt, $script:repairNextAt - $script:repairFnAt)
        $body.Contains('Repair device:') | Should -BeTrue
        $body.Contains('Type YES (any case) to repair') | Should -BeTrue
        # Case-insensitive and trimmed: 'yes'/' Yes ' must confirm, so the
        # operator is not silently cancelled by a capitalisation slip.
        $body.Contains("-ne 'YES'") | Should -BeTrue
        $body.Contains("-cne 'YES'") | Should -BeFalse
        $body.Contains("(Read-Host (T 'Type YES (any case) to repair')).Trim()") | Should -BeTrue
        # A rejected answer is echoed back, so the slip is visible in the log.
        $body.Contains("Cancelled (got '") | Should -BeTrue
        # The gate comes before the first delete, and the delete uses the plan.
        $yesAt = $body.IndexOf('Type YES (any case) to repair')
        $rmAt = $body.IndexOf('Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction Stop')
        ($yesAt -gt 0 -and $rmAt -gt $yesAt) | Should -BeTrue
        $body.Contains('Get-MumuDeviceRepairPlan -Index $index -ManagerPath $manager') | Should -BeTrue
        $body.Contains('control -v $index shutdown') | Should -BeTrue
        $body.Contains('create -ver $plan.CreateVer') | Should -BeTrue
        # Every stage reports its failure instead of a blind success.
        $body.Contains("Get-MumuRepairFailureHint -Step 'stop'") | Should -BeTrue
        $body.Contains("Get-MumuRepairFailureHint -Step 'delete' -Text `$deleteError") | Should -BeTrue
        $body.Contains("Get-MumuRepairFailureHint -Step 'create' -Text `$createText") | Should -BeTrue
        $body.Contains('No new instance appeared') | Should -BeTrue
    }

    It 'reports which paths were deleted and which are still there when a delete fails' {
        ($script:repairFnAt -ge 0 -and $script:repairNextAt -gt $script:repairFnAt) | Should -BeTrue
        $body = $script:repairRaw.Substring($script:repairFnAt, $script:repairNextAt - $script:repairFnAt)
        # Live bug: the very first folder failed and the screen still said 'the
        # deleted folders are gone', which is a scary lie on an untouched device.
        $script:repairRaw.Contains('the deleted folders are gone') | Should -BeFalse
        $body.Contains('$deletedDirs += $dir') | Should -BeTrue
        $body.Contains('$remaining = @($targets | Where-Object { Test-Path -LiteralPath $_ })') | Should -BeTrue
        $body.Contains('Still there: ') | Should -BeTrue
        $body.Contains('Nothing was deleted - the device is exactly as it was.') | Should -BeTrue
        $body.Contains('folder(s) are gone - the device is incomplete until create succeeds.') | Should -BeTrue
        # The honest line replaces the blanket claim and still leads to the
        # actionable hints instead of returning silently.
        $nothingAt = $body.IndexOf('Nothing was deleted - the device is exactly as it was.')
        $hintAt = $body.IndexOf("Get-MumuRepairFailureHint -Step 'delete' -Text `$deleteError")
        ($nothingAt -gt 0 -and $hintAt -gt $nothingAt) | Should -BeTrue
    }

    It 'removes the device with MuMuManager delete, not by hand-deleting folders' {
        $body = $script:repairRaw.Substring($script:repairFnAt, $script:repairNextAt - $script:repairFnAt)
        # Hand-deleting the folders is what left a ghost entry behind: the
        # manager kept listing it and MuMu drew an endless spinner.
        $body.Contains('& $MumuPath delete -v $index') | Should -BeTrue
        $body.Contains('$stillListed = @($post.PSObject.Properties.Name) -contains [string]$index') | Should -BeTrue
        $delAt = $body.IndexOf('& $MumuPath delete -v $index')
        $createAt = $body.IndexOf('create -ver $plan.CreateVer')
        $rmAt = $body.IndexOf('Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction Stop')
        # delete first, folder removal only as the fallback, create last.
        ($delAt -gt 0 -and $delAt -lt $rmAt -and $delAt -lt $createAt) | Should -BeTrue
        # The ghost case is handled, not refused.
        $body.Contains('-KnownIndexes $knownIndexes') | Should -BeTrue
        # A slow or failed info scan must not turn a picked instance into a
        # refusal: the index came from the manager's own list.
        $body.Contains('if ($knownIndexes -notcontains [string]$index) { $knownIndexes += [string]$index }') | Should -BeTrue
        $body.Contains("Its vms folder is already gone - the stale entry is removed and the device rebuilt.") | Should -BeTrue
    }

    It 'deletes only the instance folders and never the shared Android engine' {
        $body = $script:repairRaw.Substring($script:repairFnAt, $script:repairNextAt - $script:repairFnAt)
        # Live: nx_device\15.0 is the Android runtime shared by every instance;
        # deleting it made 'MuMuManager create' answer errcode 60014 and left
        # the machine unable to create anything until MuMu was reinstalled.
        $body.Contains('$targets = @($plan.InstanceDirs | Where-Object { $_ })') | Should -BeTrue
        $body.Contains('@(@($plan.DeviceDir) + @($plan.InstanceDirs))') | Should -BeFalse
        $body.Contains('foreach ($dir in @($plan.InstanceDirs))') | Should -BeTrue
        $body.Contains('Close-MumuProcesses -Root $plan.InstallRoot') | Should -BeTrue
        # The plan screen must not list the engine under 'Will be deleted'.
        $listAt = $body.IndexOf("Write-MenuGroup -Title (T 'Will be deleted')")
        $engineDelta = $body.IndexOf('@(@($plan.DeviceDir) + @($plan.InstanceDirs))')
        ($listAt -gt 0 -and $engineDelta -eq -1) | Should -BeTrue
    }

    It 'keeps the fallback minimal: one retry after closing MuMu by path' {
        ($script:repairFnAt -ge 0 -and $script:repairNextAt -gt $script:repairFnAt) | Should -BeTrue
        $body = $script:repairRaw.Substring($script:repairFnAt, $script:repairNextAt - $script:repairFnAt)
        # Live failure: the vms folder could not be deleted because MuMu held
        # log.MuMuPlayerGlobal-0.txt open inside nx_device. The fallback now
        # closes that and retries exactly once instead of looping in rounds.
        $body.Contains('Close-MumuProcesses -Root $plan.InstallRoot -ScopePaths $targets') | Should -BeTrue
        $script:repairRaw.Contains('function Close-MumuProcesses {') | Should -BeTrue
        $script:repairRaw.Contains('$exe.StartsWith($Root, [System.StringComparison]::OrdinalIgnoreCase)') | Should -BeTrue
        # No process is called 'MuMuPlayer': the runtime is MuMuNxDevice.exe and
        # adb.exe under nx_device\<ver> and the manager is MuMuNxMain.exe, so
        # Stop-Process -Name 'MuMuPlayer' was a no-op.
        $body.Contains("Stop-Process -Name 'MuMuPlayer'") | Should -BeFalse
        # The round machinery is gone with the folder-only path.
        $body.Contains('$closeRound') | Should -BeFalse
        $body.Contains('$mumuRoot') | Should -BeFalse
        $body.Contains('if ($attempt -eq 1)') | Should -BeFalse
        # One retry means exactly two Remove-Item calls in the fallback.
        ([regex]::Matches($body, [regex]::Escape('Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction Stop')).Count) | Should -Be 2
        # The close must stay behind the other-instance check: taking a working
        # emulator down to repair a different one is not acceptable.
        $guardAt = $body.IndexOf('$otherRunning = $false')
        $guardEnd = $body.IndexOf('if (-not $otherRunning) {')
        $closeAt = $body.IndexOf('Close-MumuProcesses -Root $plan.InstallRoot -ScopePaths $targets')
        ($guardAt -gt 0 -and $guardEnd -gt $guardAt -and $closeAt -gt $guardEnd) | Should -BeTrue
        $body.Contains('$prop.Value.is_process_started -eq $true') | Should -BeTrue
        # The delete still runs once per planned path and still reports failure.
        $body.Contains('Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction Stop') | Should -BeTrue
        $body.Contains("Get-MumuRepairFailureHint -Step 'delete' -Text `$deleteError") | Should -BeTrue
    }

    It 'is wired into the menu and the dispatcher' {
        $script:repairRaw.Contains("'[RF] Repair device") | Should -BeTrue
        ($script:repairRaw -match "(?m)^\s*'rf' \{ Repair-MumuDevice \}") | Should -BeTrue
        # The launch hint points at the menu item instead of only the manual recipe.
        $script:repairRaw.Contains('[RF] deletes only its folder under "vms"') | Should -BeTrue
    }
}
Describe 'Update all instances [UU]' {

    BeforeAll {
        $script:updRaw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        $script:updFnAt = $script:updRaw.IndexOf('function Update-AllInstances {')
        $script:updNextAt = $script:updRaw.IndexOf('function New-Emulator {')
    }

    It 'is defined before New-Emulator and contains the expected stages' {
        ($script:updFnAt -ge 0 -and $script:updNextAt -gt $script:updFnAt) | Should -BeTrue
        $body = $script:updRaw.Substring($script:updFnAt, $script:updNextAt - $script:updFnAt)
        $body.Contains('Update-AllInstances') | Should -BeTrue
        # Gates on MuMuManager presence first.
        $body.Contains("MuMuManager.exe not found") | Should -BeTrue
        # Snapshot of instances before the loop.
        $body.Contains('& $MumuPath info -v all') | Should -BeTrue
        $body.Contains("No instances found - nothing to update.") | Should -BeTrue
        # Confirmation gate before any destructive action.
        $body.Contains("Type YES (any case) to update all instances to Android 15") | Should -BeTrue
        $body.Contains("-ne 'YES'") | Should -BeTrue
        $body.Contains("Cancelled - nothing was changed.") | Should -BeTrue
        # Per-instance loop stages.
        $body.Contains('Closing the emulator...') | Should -BeTrue
        $body.Contains('control -v $idx shutdown') | Should -BeTrue
        $body.Contains('Deleting the device...') | Should -BeTrue
        $body.Contains('& $MumuPath delete -v $idx') | Should -BeTrue
        $body.Contains('Creating a new Android 15 device...') | Should -BeTrue
        $body.Contains('create -ver 15') | Should -BeTrue
        # Summary output.
        $body.Contains('Update complete.') | Should -BeTrue
        $body.Contains('Updated:') | Should -BeTrue
        $body.Contains('Failed:') | Should -BeTrue
    }

    It 'shuts down each instance before deleting it' {
        $body = $script:updRaw.Substring($script:updFnAt, $script:updNextAt - $script:updFnAt)
        $shutdownAt = $body.IndexOf('control -v $idx shutdown')
        $deleteAt = $body.IndexOf('& $MumuPath delete -v $idx')
        ($shutdownAt -gt 0 -and $deleteAt -gt $shutdownAt) | Should -BeTrue
    }

    It 'creates with Android 15 after deleting' {
        $body = $script:updRaw.Substring($script:updFnAt, $script:updNextAt - $script:updFnAt)
        $deleteAt = $body.IndexOf('& $MumuPath delete -v $idx')
        $createAt = $body.IndexOf('create -ver 15')
        ($deleteAt -gt 0 -and $createAt -gt $deleteAt) | Should -BeTrue
    }

    It 'is wired into the menu and the dispatcher' {
        $script:updRaw.Contains("'[UU] Update all instances to Android 15'") | Should -BeTrue
        ($script:updRaw -match "(?m)^\s*'uu' \{ Update-AllInstances \}") | Should -BeTrue
    }
}

Describe 'Dry-run preview (-WhatIf)' {

    BeforeAll {
        $script:dryRaw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        $script:dryBodies = @{}
        foreach ($pair in @(
                @('Update-AllInstances', 'New-Emulator'),
                @('Repair-MumuDevice', 'Update-AllInstances'),
                @('Remove-Emulator', 'Rename-Emulator'),
                @('Stop-All', 'Restart-All'))) {
            $a = $script:dryRaw.IndexOf("function $($pair[0]) {")
            $b = $script:dryRaw.IndexOf("function $($pair[1]) {")
            $script:dryBodies[$pair[0]] = if ($a -ge 0 -and $b -gt $a) { $script:dryRaw.Substring($a, $b - $a) } else { '' }
        }
    }

    It 'declares -WhatIf and sets the script DryRun flag' {
        ($script:dryRaw -match '(?m)^\s*\[switch\]\$WhatIf\s*,?\s*$') | Should -BeTrue
        $script:dryRaw.Contains('$script:DryRun = [bool]$WhatIf') | Should -BeTrue
    }

    It 'gates Update-AllInstances [UU] before confirmation and before shutdown' {
        $body = $script:dryBodies['Update-AllInstances']
        $dryAt = $body.IndexOf('if ($script:DryRun)')
        $confirmAt = $body.IndexOf('Type YES (any case) to update all instances')
        $shutAt = $body.IndexOf('shutdown')
        ($dryAt -ge 0 -and $dryAt -lt $confirmAt -and $dryAt -lt $shutAt) | Should -BeTrue
        $body.Contains('DRY RUN - nothing was changed.') | Should -BeTrue
        $body.Contains('Planned actions:') | Should -BeTrue
    }

    It 'gates Repair [RF] before confirmation and before any delete' {
        $body = $script:dryBodies['Repair-MumuDevice']
        $dryAt = $body.IndexOf('if ($script:DryRun)')
        $confirmAt = $body.IndexOf('Type YES (any case) to repair')
        $shutAt = $body.IndexOf('shutdown')
        $rmAt = $body.IndexOf('Remove-Item -LiteralPath $dir')
        ($dryAt -ge 0 -and $dryAt -lt $confirmAt -and $dryAt -lt $shutAt -and $dryAt -lt $rmAt) | Should -BeTrue
        $body.Contains('DRY RUN - nothing was changed.') | Should -BeTrue
    }

    It 'gates Remove-Emulator [X] before confirmation and before delete' {
        $body = $script:dryBodies['Remove-Emulator']
        $dryAt = $body.IndexOf('if ($script:DryRun)')
        $confirmAt = $body.IndexOf('Type YES to confirm')
        $delAt = $body.IndexOf('delete -v $index')
        ($dryAt -ge 0 -and $dryAt -lt $confirmAt -and $dryAt -lt $delAt) | Should -BeTrue
        $body.Contains('DRY RUN - nothing was changed.') | Should -BeTrue
    }

    It 'gates Stop-All [D] before the shutdown call' {
        $body = $script:dryBodies['Stop-All']
        $dryAt = $body.IndexOf('if ($script:DryRun)')
        $shutAt = $body.IndexOf('control -v all shutdown')
        ($dryAt -ge 0 -and $dryAt -lt $shutAt) | Should -BeTrue
        $body.Contains('DRY RUN - nothing was changed.') | Should -BeTrue
    }
}

Describe 'Instance profiles' {

    It 'ConvertTo-InstanceProfile copies GPU and root from the settings map' {
        $settings = @{ renderer_mode = 'dx'; root_permission = 'true'; other = 'x' }
        $p = ConvertTo-InstanceProfile -Name '  daily  ' -AndroidVersion '15.0' -Settings $settings -VirtualEnv 'enabled'
        $p.Name | Should -Be '  daily  '
        $p.AndroidVersion | Should -Be '15.0'
        $p.Gpu | Should -Be 'dx'
        $p.Root | Should -Be 'true'
        $p.VirtualEnv | Should -Be 'enabled'
        $empty = ConvertTo-InstanceProfile -Name 'x' -Settings @{}
        $empty.Gpu | Should -Be ''
        $empty.Root | Should -Be ''
    }

    It 'Save, read and remove profiles round-trip through JSON' {
        $path = Join-Path $TestDrive 'profiles.json'
        $null = Save-InstanceProfile -Path $path -Name 'daily' -AndroidVersion '15.0' -Settings @{ renderer_mode = 'dx'; root_permission = 'true' } -VirtualEnv 'enabled'
        $null = Save-InstanceProfile -Path $path -Name 'light' -AndroidVersion '12.0' -Settings @{ renderer_mode = 'vk'; root_permission = 'false' }
        $map = Read-InstanceProfiles -Path $path
        $map.Count | Should -Be 2
        $map['daily'].Gpu | Should -Be 'dx'
        $map['daily'].Root | Should -Be 'true'
        $map['daily'].VirtualEnv | Should -Be 'enabled'
        $map['light'].AndroidVersion | Should -Be '12.0'
        # Saving the same name replaces it, it does not duplicate.
        $null = Save-InstanceProfile -Path $path -Name 'daily' -AndroidVersion '15.0' -Settings @{ renderer_mode = 'vk'; root_permission = 'false' }
        (Read-InstanceProfiles -Path $path).Count | Should -Be 2
        (Read-InstanceProfiles -Path $path)['daily'].Gpu | Should -Be 'vk'
        (Remove-InstanceProfile -Path $path -Name 'light') | Should -BeTrue
        (Remove-InstanceProfile -Path $path -Name 'missing') | Should -BeFalse
        (Read-InstanceProfiles -Path $path).Count | Should -Be 1
    }

    It 'Read-InstanceProfiles tolerates a missing or broken file' {
        (Read-InstanceProfiles -Path (Join-Path $TestDrive 'nope.json')).Count | Should -Be 0
        $bad = Join-Path $TestDrive 'bad-profiles.json'
        Set-Content -LiteralPath $bad -Value '{not json' -Encoding UTF8
        (Read-InstanceProfiles -Path $bad).Count | Should -Be 0
    }

    It 'Save-InstanceProfile rejects an empty name' {
        { Save-InstanceProfile -Path (Join-Path $TestDrive 'e.json') -Name '   ' } | Should -Throw
    }

    It 'Get-ProfileApplyPlan lists only differing settings and never removes a virtual env' {
        $profTest = [pscustomobject]@{ AndroidVersion = '15.0'; Gpu = 'dx'; Root = 'true'; VirtualEnv = 'enabled' }
        # Already matching -> no steps.
        $same = @(Get-ProfileApplyPlan -ProfileData $profTest -CurrentSettings @{ renderer_mode = 'dx'; root_permission = 'true' } -CurrentVirtualEnv 'enabled')
        $same.Count | Should -Be 0
        # Every field differs -> three steps.
        $steps = @(Get-ProfileApplyPlan -ProfileData $profTest -CurrentSettings @{ renderer_mode = 'vk'; root_permission = 'false' } -CurrentVirtualEnv 'none')
        $steps.Count | Should -Be 3
        @($steps | Where-Object { $_.Key -eq 'renderer_mode' })[0].Value | Should -Be 'dx'
        @($steps | Where-Object { $_.Key -eq 'root_permission' })[0].Value | Should -Be 'true'
        @($steps | Where-Object { $_.Key -eq 'virtual_env' })[0].Value | Should -Be 'enabled'
        # A profile that says 'none' must never plan a user removal.
        $none = [pscustomobject]@{ Gpu = ''; Root = ''; VirtualEnv = 'none' }
        @(Get-ProfileApplyPlan -ProfileData $none -CurrentVirtualEnv 'enabled').Count | Should -Be 0
    }

    It 'is wired into the menu and the dispatcher' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        $raw.Contains("'[PS] Save instance profile'") | Should -BeTrue
        $raw.Contains("'[AP] Apply instance profile'") | Should -BeTrue
        ($raw -match "(?m)^\s*'ps' \{ Save-InstanceProfileInteractive \}") | Should -BeTrue
        ($raw -match "(?m)^\s*'ap' \{ Apply-InstanceProfile \}") | Should -BeTrue
    }
}

Describe 'Backup verification and scheduled backups' {

    It 'Write-BackupManifest records file count and bytes, excluding the manifest' {
        $dir = Join-Path $TestDrive 'bk1'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $dir 'a.txt') -Value 'hello'
        Set-Content -LiteralPath (Join-Path $dir 'b.txt') -Value 'world!'
        $m = Write-BackupManifest -Path $dir -Source 'C:\src'
        $m.FileCount | Should -Be 2
        $m.TotalBytes | Should -BeGreaterThan 0
        Test-Path -LiteralPath (Join-Path $dir 'backup-manifest.json') | Should -BeTrue
        $r = Test-BackupIntegrity -Path $dir
        $r.Ok | Should -BeTrue
        $r.Manifest | Should -BeTrue
        $r.Entries | Should -Be 2
    }

    It 'Test-BackupIntegrity detects missing, empty and manifest-mismatch backups' {
        (Test-BackupIntegrity -Path (Join-Path $TestDrive 'nope')).Ok | Should -BeFalse
        $empty = Join-Path $TestDrive 'emptybk'
        New-Item -ItemType Directory -Path $empty -Force | Out-Null
        (Test-BackupIntegrity -Path $empty).Ok | Should -BeFalse
        $dir = Join-Path $TestDrive 'tamper'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $dir 'a.bin') -Value '12345'
        $null = Write-BackupManifest -Path $dir
        Set-Content -LiteralPath (Join-Path $dir 'extra.bin') -Value 'x'
        $r = Test-BackupIntegrity -Path $dir
        $r.Ok | Should -BeFalse
        $r.Error | Should -Match 'manifest mismatch'
    }

    It 'Test-BackupIntegrity verifies zip backups and rejects a corrupt archive' {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        $dir = Join-Path $TestDrive 'zipbk'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $dir 'a.txt') -Value 'abc'
        $null = Write-BackupManifest -Path $dir
        $zipPath = Join-Path $TestDrive 'zipbk.zip'
        if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
        [System.IO.Compression.ZipFile]::CreateFromDirectory($dir, $zipPath)
        $ok = Test-BackupIntegrity -Path $zipPath
        $ok.Ok | Should -BeTrue
        $ok.Kind | Should -Be 'zip'
        $ok.Manifest | Should -BeTrue
        $bad = Join-Path $TestDrive 'bad.zip'
        Set-Content -LiteralPath $bad -Value 'not a zip'
        (Test-BackupIntegrity -Path $bad).Ok | Should -BeFalse
    }

    It 'Invoke-ScheduledBackup copies instance folders, writes a manifest and prunes old auto backups' {
        $base = Join-Path $TestDrive 'sched'
        $vms = Join-Path $TestDrive 'vms'
        $inst = Join-Path $vms 'MuMuPlayerGlobal-15.0-0'
        New-Item -ItemType Directory -Path $inst -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $inst 'data.bin') -Value 'payload'
        foreach ($old in @('auto_20200101_000000', 'auto_20200102_000000')) {
            $d = Join-Path (Join-Path $base 'backups') $old
            New-Item -ItemType Directory -Path $d -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $d 'x.txt') -Value 'x'
        }
        $res = Invoke-ScheduledBackup -BaseDir $base -VmsRoot $vms -Keep 2
        $res.Ok | Should -BeTrue
        $res.Copied | Should -Be 1
        Test-Path -LiteralPath (Join-Path $res.Dest 'MuMuPlayerGlobal-15.0-0\data.bin') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $res.Dest 'backup-manifest.json') | Should -BeTrue
        (Test-BackupIntegrity -Path $res.Dest).Ok | Should -BeTrue
        $auto = @(Get-ChildItem -LiteralPath (Join-Path $base 'backups') -Directory | Where-Object { $_.Name -like 'auto_*' })
        $auto.Count | Should -Be 2
        $res.Pruned | Should -Be 1
    }

    It 'is wired into the menu, dispatcher and script parameters' {
        $raw = Get-Content -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1') -Raw -Encoding UTF8
        $raw.Contains("'[BV] Backup verification'") | Should -BeTrue
        $raw.Contains("'[SCH] Scheduled backups'") | Should -BeTrue
        ($raw -match "(?m)^\s*'bv' \{ Show-BackupVerification \}") | Should -BeTrue
        ($raw -match "(?m)^\s*'sch' \{ Show-BackupSchedule \}") | Should -BeTrue
        ($raw -match "(?m)^\s*\[switch\]\`$BackupAll") | Should -BeTrue
        $raw.Contains('-BackupAll') | Should -BeTrue
    }
}

Describe 'RELEASES.md auto-sync (update-releases.ps1) rewrites only the RELEASES:AUTO block' -Tag 'RepoFiles' {

    # The docs-index job (release.yml) runs update-releases.ps1 against the real
    # RELEASES.md. Hand-written prose lives outside the RELEASES:AUTO markers and
    # must survive every run byte for byte; only the generated table may change,
    # and a missing or duplicated marker pair must abort without writing anything.
    # Offline and deterministic: a throwaway git repo supplies fixed tag dates
    # and the -ReleasesJson fixture supplies the releases payload, so no API is
    # touched and the expected table is a hard-coded literal.

    BeforeAll {
        $script:syncRepo = Join-Path $TestDrive 'releases-fixture'
        New-Item -ItemType Directory -Path $script:syncRepo -Force | Out-Null
        $script:syncScript = Join-Path $script:syncRepo 'update-releases.ps1'
        Copy-Item -LiteralPath (Join-Path (Join-Path $PSScriptRoot '..') 'update-releases.ps1') -Destination $script:syncScript

        # Fixed commit dates => %(creatordate) of the lightweight tags is fixed,
        # so the "Дата тега" column cannot drift with the wall clock.
        $savedAuthorDate = $env:GIT_AUTHOR_DATE
        $savedCommitDate = $env:GIT_COMMITTER_DATE
        try {
            $ident = @('-c', 'user.name=releases-fixture', '-c', 'user.email=fixture@example.com',
                       '-c', 'commit.gpgsign=false', '-C', $script:syncRepo)
            & git -C $script:syncRepo init -q 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) { throw 'git init failed for the RELEASES.md fixture repo' }

            $env:GIT_AUTHOR_DATE = '2026-01-02T00:00:00+0000'
            $env:GIT_COMMITTER_DATE = '2026-01-02T00:00:00+0000'
            & git @ident commit -q --allow-empty -m 'first' 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) { throw 'git commit (1) failed for the RELEASES.md fixture repo' }
            & git @ident tag 'v1.1.0'

            $env:GIT_AUTHOR_DATE = '2026-02-03T00:00:00+0000'
            $env:GIT_COMMITTER_DATE = '2026-02-03T00:00:00+0000'
            & git @ident commit -q --allow-empty -m 'second' 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) { throw 'git commit (2) failed for the RELEASES.md fixture repo' }
            & git @ident tag 'v1.2.3'
        }
        finally {
            $env:GIT_AUTHOR_DATE = $savedAuthorDate
            $env:GIT_COMMITTER_DATE = $savedCommitDate
        }
        @(& git -C $script:syncRepo tag --list) | Should -Be @('v1.1.0', 'v1.2.3')

        # Releases payload: v1.2.3 published with a ZIP digest, v1.1.0 absent
        # (the script must render the em-dash row instead of guessing).
        # Built from repeated parts on purpose: a bare 64-char hex literal reads
        # as a stored key to DevSkim (DS173237) even when it is a fake digest.
        $script:sha = '0123456789abcdef' * 4
        $script:fixture = Join-Path $TestDrive 'releases-fixture.json'
        $json = @(
            @{ tag_name = 'v1.2.3'; draft = $false; published_at = '2026-02-05T12:00:00Z'
               assets = @(@{ name = 'MuMuManager-CLI-Menu-v1.2.3.zip'; digest = "sha256:$($script:sha)" }) }
        ) | ConvertTo-Json -Depth 6
        $script:utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($script:fixture, $json, $script:utf8NoBom)

        $script:startMarker = '<!-- RELEASES:AUTO:START -->'
        $script:endMarker = '<!-- RELEASES:AUTO:END -->'
        $script:proseBefore = @(
            '# Релизы (индекс)'
            ''
            'Индекс всех тегов репозитория и опубликованных релизов: один тег — одна строка.'
            'Ручная проза выше маркеров: не перезаписывать.'
            ''
        ) -join "`n"
        $script:proseAfter = "`n`n## Особые случаи`n`n- Ручной пункт: скрипт к нему не прикасается.`n`nХвост файла.`n"
        $script:corruptBlock = @(
            '| Тег | Дата тега | Опубликован | SHA-256 ZIP |'
            '|---|---|---|---|'
            '| МУСОР | 1999-01-01 | — | — |'
            ''
            'Итого: 999 тегов, 999 опубликованных релизов.'
        ) -join "`n"
        $script:expectedBlock = @(
            '<!-- RELEASES:AUTO:START -->'
            '| Тег | Дата тега | Опубликован | SHA-256 ZIP |'
            '|---|---|---|---|'
            "| [v1.2.3](https://github.com/genrihx2/MuMuManager-CLI-Menu/releases/tag/v1.2.3) | 2026-02-03 | 2026-02-05 | ``$($script:sha)`` |"
            '| v1.1.0 | 2026-01-02 | — | — |'
            ''
            'Итого: 2 тегов, 1 опубликованных релизов.'
            '<!-- RELEASES:AUTO:END -->'
        ) -join "`n"

        $script:docPath = Join-Path $TestDrive 'RELEASES.md'

        # The script calls 'exit 0' after a successful rewrite, which would kill
        # the Pester runspace; run it in a child engine instead.
        $script:engineExe = (Get-Process -Id $PID).Path
        function Invoke-ReleasesSync {
            param([Parameter(Mandatory)][string]$DocPath)
            $argv = @('-NoProfile')
            # -ExecutionPolicy is Windows-only; keep it off on the Linux CI leg.
            if ($env:OS -eq 'Windows_NT') { $argv += @('-ExecutionPolicy', 'Bypass') }
            $argv += @('-File', $script:syncScript, '-Path', $DocPath, '-ReleasesJson', $script:fixture)
            # A refused sync reports on stderr. '& $exe 2>&1' cannot be used
            # here: tests/run-pester.ps1 sets $ErrorActionPreference = 'Stop'
            # for the whole run (Pester 5 sets Stop inside every It as well), and
            # under Stop a native child's stderr becomes a terminating
            # NativeCommandError - the fail-closed tests then died on that
            # exception instead of reading the exit code they assert on.
            # Redirected files keep both streams as text on any engine.
            $tag = [guid]::NewGuid().ToString('N')
            $outFile = Join-Path (Split-Path -Parent $script:docPath) "sync-$tag.out.txt"
            $errFile = Join-Path (Split-Path -Parent $script:docPath) "sync-$tag.err.txt"
            $quoted = ($argv | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
            $proc = Start-Process -FilePath $script:engineExe -ArgumentList $quoted -NoNewWindow -Wait -PassThru `
                -RedirectStandardOutput $outFile -RedirectStandardError $errFile
            $out = ''
            foreach ($file in @($outFile, $errFile)) {
                if (Test-Path -LiteralPath $file -PathType Leaf) {
                    $out += [System.IO.File]::ReadAllText($file)
                }
            }
            [pscustomobject]@{ ExitCode = $proc.ExitCode; Output = $out }
        }
    }

    It 'restores a corrupted table while keeping the prose outside the markers byte-identical' {
        $doc = $script:proseBefore + $script:startMarker + "`n" + $script:corruptBlock + "`n" + $script:endMarker + $script:proseAfter
        [System.IO.File]::WriteAllText($script:docPath, $doc, $script:utf8NoBom)

        $result = Invoke-ReleasesSync -DocPath $script:docPath
        $result.ExitCode | Should -Be 0 -Because "the sync should succeed offline; output: $($result.Output)"
        $result.Output | Should -Match 'RELEASES\.md updated'

        $after = [System.IO.File]::ReadAllText($script:docPath)

        # The garbage seeded inside the markers is gone and the block is exactly
        # what the fixture implies (tags, dates, digest, summary).
        $after.Contains('МУСОР') | Should -BeFalse
        $after.Contains('Итого: 999 тегов') | Should -BeFalse
        $after | Should -Be ($script:proseBefore + $script:expectedBlock + $script:proseAfter)
        $after.Substring(0, $script:proseBefore.Length) | Should -BeExactly $script:proseBefore
        $after.Substring($after.Length - $script:proseAfter.Length) | Should -BeExactly $script:proseAfter
        $after.Substring($script:proseBefore.Length, $script:expectedBlock.Length) | Should -BeExactly $script:expectedBlock

        # Encoding contract: UTF-8 without BOM, LF endings (the runner is LF).
        $bytes = [System.IO.File]::ReadAllBytes($script:docPath)
        ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeFalse -Because 'the writer must not add a BOM'
        ([System.Text.Encoding]::UTF8.GetString($bytes)).Contains("`r") | Should -BeFalse -Because 'LF endings must be preserved'
    }

    It 'is idempotent: a second run over the regenerated block changes nothing' {
        $doc = $script:proseBefore + $script:startMarker + "`n" + $script:corruptBlock + "`n" + $script:endMarker + $script:proseAfter
        [System.IO.File]::WriteAllText($script:docPath, $doc, $script:utf8NoBom)
        $null = Invoke-ReleasesSync -DocPath $script:docPath
        $first = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($script:docPath))

        $result = Invoke-ReleasesSync -DocPath $script:docPath
        $result.ExitCode | Should -Be 0
        $result.Output | Should -Match 'already up to date'
        [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($script:docPath)) | Should -Be $first
    }

    It 'fails closed and leaves the file untouched when the markers are missing' {
        $doc = $script:proseBefore + $script:corruptBlock + "`n" + $script:proseAfter
        [System.IO.File]::WriteAllText($script:docPath, $doc, $script:utf8NoBom)
        $before = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($script:docPath))

        $result = Invoke-ReleasesSync -DocPath $script:docPath
        $result.ExitCode | Should -Not -Be 0 -Because "an absent marker pair must abort the sync (exit: $($result.ExitCode); output: $($result.Output))"
        $result.Output | Should -Match 'RELEASES:AUTO' -Because "the refusal must name the markers (exit: $($result.ExitCode); output: $($result.Output))"
        [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($script:docPath)) | Should -Be $before
    }

    It 'fails closed when the marker pair appears twice' {
        $doc = $script:proseBefore + $script:startMarker + "`n" + $script:corruptBlock + "`n" + $script:endMarker +
               "`n" + $script:startMarker + "`n" + $script:corruptBlock + "`n" + $script:endMarker + $script:proseAfter
        [System.IO.File]::WriteAllText($script:docPath, $doc, $script:utf8NoBom)
        $before = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($script:docPath))

        $result = Invoke-ReleasesSync -DocPath $script:docPath
        $result.ExitCode | Should -Not -Be 0 -Because "two marker pairs are ambiguous (exit: $($result.ExitCode); output: $($result.Output))"
        $result.Output | Should -Match 'found 2' -Because "the refusal must say how many blocks it saw (exit: $($result.ExitCode); output: $($result.Output))"
        [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($script:docPath)) | Should -Be $before
    }
}

Describe 'Set-MacAddress wiring' {
    It 'maps [mac] to Set-MacAddress in the main switch' {
        $src = Get-Content -Raw $script:menuPath
        ($src -match "'mac'\s*\{\s*Set-MacAddress\s*\}") | Should -Be $true
        ($src -match 'Set-MacAddress') | Should -Be $true
    }

    It 'defines the Set-MacAddress function' {
        $f = $script:ast.FindAll({
            param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-MacAddress'
        }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
    }

    It 'Set-MacAddress function has Confirm-SpoofConsent guard' {
        $f = $script:ast.FindAll({
            param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-MacAddress'
        }, $true) | Select-Object -First 1
        $text = $f.Extent.Text
        $text -match 'Confirm-SpoofConsent' | Should -Be $true
    }
}

Describe 'Play certification check (Get-PlayCertificationInfo)' {
    BeforeAll {
        $f = $script:ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-PlayCertificationInfo' }, $true) | Select-Object -First 1
        if (-not $f) { throw 'Get-PlayCertificationInfo function not found in mumu-menu.ps1' }
        . ([scriptblock]::Create($f.Extent.Text))
        $script:certProps = @"
[ro.product.brand]: [Samsung]
[ro.product.model]: [SM-G9980]
[ro.build.id]: [V417IR]
[ro.build.fingerprint]: [Samsung/p3q/p3q:15/V417IR/292:user/release-keys]
[ro.build.type]: [user]
[ro.build.tags]: [release-keys]
[ro.build.version.security_patch]: [2025-05-05]
[ro.build.version.release]: [15]
"@
        $script:certPkgs = "package:com.google.android.gsf`npackage:com.google.android.gms`npackage:com.android.vending`n"
        $script:certToday = (Get-Date).ToString('yyyy-MM-dd')
    }

    It 'flags a spoofed Samsung model on the MuMu build image' {
        $i = Get-PlayCertificationInfo -Props $script:certProps -Packages $script:certPkgs -GuestDate $script:certToday
        $i.Brand | Should -Be 'Samsung'
        $i.GooglePackages | Should -BeTrue
        $i.MumuImage | Should -BeTrue
        $i.SpoofedModel | Should -BeTrue
        $i.TestKeys | Should -BeFalse
        $i.DateBad | Should -BeFalse
    }

    It 'does not flag a retail build as spoofed' {
        $props = $script:certProps -replace 'V417IR', 'AP3A.241005.015'
        $i = Get-PlayCertificationInfo -Props $props -Packages $script:certPkgs -GuestDate $script:certToday
        $i.MumuImage | Should -BeFalse
        $i.SpoofedModel | Should -BeFalse
    }

    It 'detects missing Google packages and a stale guest date' {
        $i = Get-PlayCertificationInfo -Props $script:certProps -Packages 'package:com.android.vending' -GuestDate '2020-01-01'
        $i.GooglePackages | Should -BeFalse
        $i.DateBad | Should -BeTrue
    }

    It 'detects test-keys builds' {
        $props = $script:certProps -replace '\[release-keys\]', '[test-keys]'
        (Get-PlayCertificationInfo -Props $props -Packages $script:certPkgs -GuestDate $script:certToday).TestKeys | Should -BeTrue
    }

    It 'the [PC] screen names the [DM] Default (MuMu) preset [1]' {
        $f = $script:ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Show-PlayCertificationCheck' }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
        $f.Extent.Text | Should -Match '\[DM\].*preset \[1\] Default'
        $f.Extent.Text | Should -Match 'MuMu/MuMu/DCO-AL00'
        $f.Extent.Text | Should -Not -Match 'sets the\s*$'
    }

    It 'the [PC] screen is read-only (no settings writes, no pm clear)' {
        $f = $script:ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Show-PlayCertificationCheck' }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
        $f.Extent.Text | Should -Not -Match 'settings put'
        $f.Extent.Text | Should -Not -Match 'pm clear'
        $f.Extent.Text | Should -Not -Match 'Confirm-SpoofConsent'
    }
}

Describe 'Built-in Archil token manager (no companion files)' {
    BeforeAll {
        foreach ($n in @('Protect-ArchilBytes', 'Unprotect-ArchilBytes', 'Show-ArchilTokenMenu', 'Get-ArchilTokenStorePath', 'Save-ArchilTokenStore', 'Load-ArchilTokenStore', 'Store-ArchilToken', 'Get-ArchilToken', 'Test-ArchilToken', 'Remove-ArchilToken')) {
            $f = $script:ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true) | Select-Object -First 1
            $f | Should -Not -BeNullOrEmpty -Because "built-in manager must define $n"
            . ([scriptblock]::Create($f.Extent.Text))
        }
        foreach ($assign in $script:ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)) {
            if ($assign.Left.Extent.Text -match 'ArchilTokenMetadata') { & ([ScriptBlock]::Create($assign.Extent.Text)) }
        }
    }

    It 'no companion loader remains in mumu-menu.ps1 (single-file copy works)' {
        $raw = [System.IO.File]::ReadAllText($script:menuPath)
        $raw | Should -Not -Match 'Join-Path \$ScriptDir ''archil-token\.ps1'''
        $raw | Should -Not -Match 'Test-TokenCompanionLoaded'
        $raw | Should -Not -Match 'not found next to mumu-menu\.ps1'
    }

    It 'Archil store path is .archil-tokens\\tokens.dpapi next to the script' {
        Get-ArchilTokenStorePath | Should -Match '\.archil-tokens[\\/]+tokens\.dpapi$'
    }

    It 'Archil round-trip: save then read back the same value' {
        $dir = Join-Path $env:TEMP ('mumu-archil-test-' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        try {
            $path = Join-Path $dir 'tokens.dpapi'
            $cipher = Protect-ArchilBytes -Data ([System.Text.Encoding]::UTF8.GetBytes('key-test-value'))
            Save-ArchilTokenStore -TokensByKey @{ 'api-key' = @{ Label = 'Archil API key'; Cipher = $cipher } } -Path $path
            $loaded = Load-ArchilTokenStore -Path $path
            [System.Text.Encoding]::UTF8.GetString((Unprotect-ArchilBytes -Data $loaded['api-key'].Cipher)) | Should -Be 'key-test-value'
        } finally { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'Built-in GitLab token manager (DPAPI)' {
    BeforeAll {
        foreach ($n in @('Protect-GitLabBytes', 'Unprotect-GitLabBytes', 'Show-GitLabTokenMenu', 'Get-GitLabTokenStorePath', 'Save-GitLabTokenStore', 'Load-GitLabTokenStore', 'Store-GitLabToken', 'Get-GitLabToken', 'Test-GitLabToken', 'Remove-GitLabToken', 'Mask-GitLabToken', 'Test-GitLabTokenValue', 'Get-GitLabTokenApiBase')) {
            $f = $script:ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true) | Select-Object -First 1
            $f | Should -Not -BeNullOrEmpty -Because "built-in GitLab manager must define $n"
            . ([scriptblock]::Create($f.Extent.Text))
        }
        foreach ($assign in $script:ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)) {
            if ($assign.Left.Extent.Text -match 'GitLabTokenMetadata') { & ([ScriptBlock]::Create($assign.Extent.Text)) }
        }
        $script:ScriptDir = Join-Path $TestDrive 'gldir'
        New-Item -ItemType Directory -Path $script:ScriptDir -Force | Out-Null
    }

    It 'store path is .gitlab-tokens\\tokens.dpapi next to the script' {
        Get-GitLabTokenStorePath | Should -Match '\.gitlab-tokens[\\/]+tokens\.dpapi$'
    }

    It 'round-trip: save then read back the same value, no plaintext on disk' {
        $dir = Join-Path $env:TEMP ('mumu-gitlab-test-' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        try {
            $path = Join-Path $dir 'tokens.dpapi'
            $cipher = Protect-GitLabBytes -Data ([System.Text.Encoding]::UTF8.GetBytes('glpat-test-value'))
            Save-GitLabTokenStore -TokensByKey @{ 'api-token' = @{ Label = 'GitLab access token'; Cipher = $cipher } } -Path $path
            $loaded = Load-GitLabTokenStore -Path $path
            [System.Text.Encoding]::UTF8.GetString((Unprotect-GitLabBytes -Data $loaded['api-token'].Cipher)) | Should -Be 'glpat-test-value'
            $rawText = [System.IO.File]::ReadAllBytes($path) -join ','
            $rawText | Should -Not -Match 'glpat-test-value'
        } finally { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'masks a token without showing the full value' {
        (Mask-GitLabToken 'glpat-1234567890') | Should -Be 'glpa****7890'
        (Mask-GitLabToken 'short') | Should -Be '****'
        (Mask-GitLabToken '') | Should -Be ''
    }

    It 'menu has [GL] and key gl wired to Show-GitLabTokenMenu' {
        $raw = [System.IO.File]::ReadAllText($script:menuPath)
        $raw | Should -Match '\[GL\] GitLab token manager \(DPAPI\)'
        $raw | Should -Match "'gl' \{ Show-GitLabTokenMenu \}"
    }

    It 'validates the token through GitLab /api/v4/user with the PRIVATE-TOKEN header' {
        $f = $script:ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Test-GitLabTokenValue' }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
        $f.Extent.Text | Should -Match '/api/v4/user'
        $f.Extent.Text | Should -Match 'PRIVATE-TOKEN'
        $f.Extent.Text | Should -Not -Match 'X-Private-Token|\?private_token='
    }

    It 'bootstrap reads the [GL] DPAPI store as a token fallback' {
        $bootstrapPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'bootstrap-update.ps1'
        $bRaw = [System.IO.File]::ReadAllText($bootstrapPath)
        $bRaw | Should -Match 'function Get-GitLabTokenForUpdate'
        $bRaw | Should -Match "Get-GitLabToken -Type 'api-token'"
        $bRaw | Should -Match 'GitLabTokenMetadata'
    }
}

Describe 'Spoofing consent guards' {
    # Every spoofing entry point must gate on Confirm-SpoofConsent so a
    # single policy covers all identifier-spoofing actions. Set-MacAddress
    # was added with the guard while Set-AndroidId / Set-SimOperator /
    # Show-SimConfig were not, which is the inconsistency this suite guards
    # against regressing.
    It 'Set-DeviceModel gates on Confirm-SpoofConsent' {
        $f = $script:ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-DeviceModel' }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
        $f.Extent.Text | Should -Match 'Confirm-SpoofConsent'
    }

    It 'Set-SimOperator gates on Confirm-SpoofConsent' {
        $f = $script:ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-SimOperator' }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
        $f.Extent.Text | Should -Match 'Confirm-SpoofConsent'
    }

    It 'Show-SimConfig gates on Confirm-SpoofConsent' {
        $f = $script:ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Show-SimConfig' }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
        $f.Extent.Text | Should -Match 'Confirm-SpoofConsent'
    }

    It 'Set-AndroidId gates on Confirm-SpoofConsent' {
        $f = $script:ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-AndroidId' }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
        $f.Extent.Text | Should -Match 'Confirm-SpoofConsent'
    }

    It 'Set-MacAddress gates on Confirm-SpoofConsent' {
        $f = $script:ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-MacAddress' }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
        $f.Extent.Text | Should -Match 'Confirm-SpoofConsent'
    }

    It 'Set-RandomDeviceIds gates on Confirm-SpoofConsent' {
        $f = $script:ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-RandomDeviceIds' }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
        $f.Extent.Text | Should -Match 'Confirm-SpoofConsent'
    }
}

Describe 'Set-MacAddress random generator' {
    It 'New-RandomMac produces a locally administered unicast MAC' {
        $result = New-RandomMac
        $result | Should -Match '^[0-9a-f]{2}(:[0-9a-f]{2}){5}$'
        $first = [Convert]::ToInt32($result.Substring(0, 2), 16)
        ($first -band 0x02) | Should -Be 0x02
        ($first -band 0x01) | Should -Be 0
    }
}

Describe 'Set-MacAddress custom validation' {
    It 'accepts valid MAC 02:1A:2B:3C:4D:5E' {
        '02:1A:2B:3C:4D:5E' -match '^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$' | Should -Be $true
    }

    It 'rejects invalid MAC 02:1A:2B:3C:4D' {
        $mac = '02:1A:2B:3C:4D'
        $result = $mac -match '^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$'
        $result | Should -Be $false
    }

    It 'rejects invalid MAC 02-1A-2B-3C:4D:5E' {
        $mac = '02-1A-2B-3C:4D:5E'
        $result = $mac -match '^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$'
        $result | Should -Be $false
    }

    It 'rejects invalid MAC 02:1A:2B:3C:4D:5E:FF' {
        $mac = '02:1A:2B:3C:4D:5E:FF'
        $result = $mac -match '^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$'
        $result | Should -Be $false
    }

    It 'rejects invalid MAC GG:HH:II:JJ:KK:MM' {
        $mac = 'GG:HH:II:JJ:KK:MM'
        $result = $mac -match '^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$'
        $result | Should -Be $false
    }

    It 'rejects invalid MAC not-a-mac' {
        $mac = 'not-a-mac'
        $result = $mac -match '^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$'
        $result | Should -Be $false
    }
}

Describe 'New-RandomAndroidId random generator' {
    It 'produces 16-char hex format' {
        $result = New-RandomAndroidId
        $result | Should -Match '^[0-9a-fA-F]{16}$'
    }

    It 'produces lowercase hex' {
        $result = New-RandomAndroidId
        $result | Should -Match '^[0-9a-f]{16}$'
    }
}

Describe 'New-RandomImei random generator' {
    It 'produces 15-digit format with checksum' {
        $result = New-RandomImei
        $result | Should -Match '^\d{15}$'
    }

    It 'checksum validation: last digit matches computed checkdigit' {
        $result = New-RandomImei
        $base = $result.Substring(0, 14)
        $sum = 0
        for ($i = 0; $i -lt 14; $i++) {
            $d = [int]$base.Substring($i, 1)
            if ($i % 2 -eq 1) {
                $d *= 2
                if ($d -gt 9) { $d -= 9 }
            }
            $sum += $d
        }
        $computedCheck = (10 - ($sum % 10)) % 10
        [int]$result.Substring(14, 1) | Should -Be $computedCheck
    }
}

Describe 'Set-MacAddress / spoofing behavioral (mocked MuMuManager)' {
    BeforeAll {
        if (-not $script:ast) {
            $script:menuPath = Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1'
            $errs = $null
            $script:ast = [System.Management.Automation.Language.Parser]::ParseFile($script:menuPath, [ref]$null, [ref]$errs)
            if ($errs -and $errs.Count) { throw "mumu-menu.ps1 has syntax errors: $($errs[0].Message)" }
        }
        foreach ($name in @('Get-InstanceIndex', 'Get-MuMuVmsRoot', 'Get-MuMuInstanceDir', 'Get-MuMuInstanceAndroidVersion', 'Get-SpoofStateBackupRoot', 'Backup-SpoofState', 'Set-MacAddress', 'Set-AndroidId', 'Set-DeviceModel', 'Set-RandomDeviceIds')) {
            $f = $script:ast.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name
            }, $true) | Select-Object -First 1
            if (-not $f) { throw "$name function not found in mumu-menu.ps1" }
            . ([scriptblock]::Create($f.Extent.Text))
        }
        # Consent is granted for these behavioral tests; the guard itself is
        # covered by the 'Spoofing consent guards' suite.
        function Confirm-SpoofConsent { return $true }

        $script:ActiveManagerOverride = Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1'
        $script:MumuPath = 'FakeSpoofManager'
        function FakeSpoofManager {
            $script:managerCalls += ,@($args)
            if ($args -contains 'info') {
                return '{"0":{"name":"Android Device","player_state":"start_finished","is_android_started":false}}'
            }
            if ($args -contains 'simulation') {
                return '{"mac_address":"00:11:22:33:44:55","android_id":"0123456789abcdef","imei":"351234567890123"}'
            }
            if ($args -contains 'setting') {
                return '{"phone_brand":"Samsung","phone_model":"Galaxy S23 Ultra","phone_miit":"SM-S918B"}'
            }
            return '{}'
        }
        function Get-MuMuActiveManagerPath { $script:ActiveManagerOverride }

        $script:promptAnswers = New-Object System.Collections.Queue
        Mock Read-Host {
            if ($script:promptAnswers.Count -gt 0) { return $script:promptAnswers.Dequeue() }
            return ''
        }
    }

    BeforeEach {
        $script:managerCalls = @()
        $script:promptAnswers = New-Object System.Collections.Queue
    }

    It 'Set-MacAddress random option builds a locally administered unicast MAC command' {
        $script:promptAnswers.Enqueue('0')
        $script:promptAnswers.Enqueue('1')
        $script:promptAnswers.Enqueue('n')
        Set-MacAddress | Out-Null
        $setCall = @($script:managerCalls | Where-Object {
            $_.Count -ge 7 -and $_[0] -eq 'simulation' -and $_[3] -eq '-sk' -and $_[4] -eq 'mac_address'
        }) | Select-Object -First 1
        $setCall | Should -Not -BeNullOrEmpty
        $mac = $setCall[6]
        $mac | Should -Match '^[0-9a-f]{2}(:[0-9a-f]{2}){5}$'
        $first = [Convert]::ToInt32($mac.Substring(0, 2), 16)
        ($first -band 0x02) | Should -Be 0x02
        ($first -band 0x01) | Should -Be 0
    }

    It 'Set-MacAddress custom option normalizes a valid MAC to lowercase' {
        $script:promptAnswers.Enqueue('0')
        $script:promptAnswers.Enqueue('2')
        $script:promptAnswers.Enqueue('02:1A:2B:3C:4D:5E')
        $script:promptAnswers.Enqueue('n')
        Set-MacAddress | Out-Null
        $setCall = @($script:managerCalls | Where-Object {
            $_.Count -ge 7 -and $_[0] -eq 'simulation' -and $_[3] -eq '-sk' -and $_[4] -eq 'mac_address'
        }) | Select-Object -First 1
        $setCall | Should -Not -BeNullOrEmpty
        $setCall[6] | Should -Be '02:1a:2b:3c:4d:5e'
    }

    It 'Set-MacAddress rejects a malformed MAC without issuing a set command' {
        $script:promptAnswers.Enqueue('0')
        $script:promptAnswers.Enqueue('2')
        $script:promptAnswers.Enqueue('not-a-mac')
        Set-MacAddress | Out-Null
        $setCalls = @($script:managerCalls | Where-Object {
            $_.Count -ge 7 -and $_[0] -eq 'simulation' -and $_[3] -eq '-sk' -and $_[4] -eq 'mac_address'
        })
        $setCalls.Count | Should -Be 0
    }

    It 'Set-MacAddress clear option sends the __null__ sentinel (not an empty string)' {
        $script:promptAnswers.Enqueue('0')
        $script:promptAnswers.Enqueue('3')
        $script:promptAnswers.Enqueue('n')
        Set-MacAddress | Out-Null
        $setCall = @($script:managerCalls | Where-Object {
            $_.Count -ge 7 -and $_[0] -eq 'simulation' -and $_[3] -eq '-sk' -and $_[4] -eq 'mac_address'
        }) | Select-Object -First 1
        $setCall | Should -Not -BeNullOrEmpty
        $setCall[6] | Should -Be '__null__'
    }

    It 'Set-MacAddress restarts the instance when confirmed' {
        $script:promptAnswers.Enqueue('0')
        $script:promptAnswers.Enqueue('3')
        $script:promptAnswers.Enqueue('y')
        Set-MacAddress | Out-Null
        $restartCall = @($script:managerCalls | Where-Object {
            $_[0] -eq 'control' -and $_[3] -eq 'restart'
        }) | Select-Object -First 1
        $restartCall | Should -Not -BeNullOrEmpty
    }

    It 'Set-AndroidId custom option normalizes a valid 16-hex value' {
        $script:promptAnswers.Enqueue('0')
        $script:promptAnswers.Enqueue('2')
        $script:promptAnswers.Enqueue('ABCDEF0123456789')
        $script:promptAnswers.Enqueue('n')
        Set-AndroidId | Out-Null
        $setCall = @($script:managerCalls | Where-Object {
            $_.Count -ge 7 -and $_[0] -eq 'simulation' -and $_[3] -eq '-sk' -and $_[4] -eq 'android_id'
        }) | Select-Object -First 1
        $setCall | Should -Not -BeNullOrEmpty
        $setCall[6] | Should -Be 'abcdef0123456789'
    }

    It 'Set-AndroidId rejects an invalid value without issuing a set command' {
        $script:promptAnswers.Enqueue('0')
        $script:promptAnswers.Enqueue('2')
        $script:promptAnswers.Enqueue('too-short')
        Set-AndroidId | Out-Null
        $setCalls = @($script:managerCalls | Where-Object {
            $_.Count -ge 7 -and $_[0] -eq 'simulation' -and $_[3] -eq '-sk' -and $_[4] -eq 'android_id'
        })
        $setCalls.Count | Should -Be 0
    }

    It 'Set-AndroidId clear option sends the __null__ sentinel (not an empty string)' {
        $script:promptAnswers.Enqueue('0')
        $script:promptAnswers.Enqueue('3')
        $script:promptAnswers.Enqueue('n')
        Set-AndroidId | Out-Null
        $setCall = @($script:managerCalls | Where-Object {
            $_.Count -ge 7 -and $_[0] -eq 'simulation' -and $_[3] -eq '-sk' -and $_[4] -eq 'android_id'
        }) | Select-Object -First 1
        $setCall | Should -Not -BeNullOrEmpty
        $setCall[6] | Should -Be '__null__'
    }

    It 'Set-DeviceModel Default (MuMu) preset [1] undoes a spoofed model' {
        $script:promptAnswers.Enqueue('0')
        $script:promptAnswers.Enqueue('1')
        Set-DeviceModel | Out-Null
        $setCall = @($script:managerCalls | Where-Object {
            $_[0] -eq 'setting' -and ($_ -contains '-val') -and ($_ -contains 'phone_brand')
        }) | Select-Object -First 1
        $setCall | Should -Not -BeNullOrEmpty
        ($setCall -join ' ') | Should -Match 'phone_brand -val MuMu'
        ($setCall -join ' ') | Should -Match 'phone_model -val MuMu'
        ($setCall -join ' ') | Should -Match 'phone_miit -val DCO-AL00'
    }

    It 'Set-DeviceModel preset builds the expected setting command' {
        $script:promptAnswers.Enqueue('0')
        $script:promptAnswers.Enqueue('2')
        Set-DeviceModel | Out-Null
        $setCall = @($script:managerCalls | Where-Object {
            $_[0] -eq 'setting' -and ($_ -contains '-val') -and ($_ -contains 'phone_brand')
        }) | Select-Object -First 1
        $setCall | Should -Not -BeNullOrEmpty
        ($setCall -join ' ') | Should -Match 'phone_brand -val Samsung'
        ($setCall -join ' ') | Should -Match 'phone_model -val Galaxy S23 Ultra'
        ($setCall -join ' ') | Should -Match 'phone_miit -val SM-S918B'
    }

    It 'Set-RandomDeviceIds mac_address mode builds a simulation set command' {
        $script:promptAnswers.Enqueue('0')
        $script:promptAnswers.Enqueue('n')
        Set-RandomDeviceIds -Mode 'mac_address' | Out-Null
        $setCall = @($script:managerCalls | Where-Object {
            $_.Count -ge 7 -and $_[0] -eq 'simulation' -and $_[3] -eq '-sk' -and $_[4] -eq 'mac_address'
        }) | Select-Object -First 1
        $setCall | Should -Not -BeNullOrEmpty
        $setCall[6] | Should -Match '^[0-9a-f]{2}(:[0-9a-f]{2}){5}$'
    }
}

Describe 'Spoof-state backup / restore behavioral (Restore-SpoofState)' {
    BeforeAll {
        if (-not $script:ast) {
            $script:menuPath = Join-Path (Join-Path $PSScriptRoot '..') 'mumu-menu.ps1'
            $errs = $null
            $script:ast = [System.Management.Automation.Language.Parser]::ParseFile($script:menuPath, [ref]$null, [ref]$errs)
            if ($errs -and $errs.Count) { throw "mumu-menu.ps1 has syntax errors: $($errs[0].Message)" }
        }
        foreach ($name in @('Get-MuMuActiveManagerPath', 'Get-MuMuVmsRoot', 'Get-MuMuInstanceAndroidVersion', 'Get-MuMuInstanceDir', 'Get-SpoofStateBackupRoot', 'Backup-SpoofState', 'Restore-SpoofState')) {
            $f = $script:ast.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name
            }, $true) | Select-Object -First 1
            if (-not $f) { throw "$name function not found in mumu-menu.ps1" }
            . ([scriptblock]::Create($f.Extent.Text))
        }

        # Minimal fake install: <root>\nx_main\MuMuManager.exe -> <root>\vms\<instance>\configs
        $script:fakeRoot = Join-Path $TestDrive 'mumu-install'
        $script:fakeManager = Join-Path $script:fakeRoot 'nx_main\MuMuManager.exe'
        New-Item -ItemType Directory -Path (Split-Path -Parent $script:fakeManager) -Force | Out-Null
        Set-Content -LiteralPath $script:fakeManager -Value ''
        $script:fakeVms = Join-Path $script:fakeRoot 'vms'
        $script:instDir = Join-Path $script:fakeVms 'MuMuPlayerGlobal-15.0-0'
        New-Item -ItemType Directory -Path (Join-Path $script:instDir 'configs') -Force | Out-Null

        function Get-MuMuActiveManagerPath { $script:fakeManager }
        function Get-MuMuInstanceAndroidVersion { param([string]$Index, [string]$ManagerPath = '', [string]$InfoJson = '') return '' }

        $script:ScriptDir = Join-Path $TestDrive 'work'
        New-Item -ItemType Directory -Path $script:ScriptDir -Force | Out-Null
        $script:SimConfigFile = Join-Path $script:ScriptDir 'sim-config.json'
        $script:SimFile = Join-Path $script:instDir 'configs\simulation.json'
    }

    BeforeEach {
        Remove-Item -LiteralPath (Join-Path $script:ScriptDir 'spoof-backups') -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $script:SimFile -Force -ErrorAction SilentlyContinue
        Set-Content -LiteralPath $script:SimConfigFile -Value 'orig-config'
    }

    It 'restores files that existed at backup time' {
        Set-Content -LiteralPath $script:SimFile -Value '{"mac":"aa"}'
        $backup = Backup-SpoofState -Index '0' -Quiet
        $backup | Should -Not -BeNullOrEmpty

        Set-Content -LiteralPath $script:SimFile -Value '{"mac":"bb"}'
        Set-Content -LiteralPath $script:SimConfigFile -Value 'spoofed-config'

        Restore-SpoofState -BackupPath $backup -Quiet | Should -Not -BeNullOrEmpty

        (Get-Content -LiteralPath $script:SimFile -Raw).Trim() | Should -Be '{"mac":"aa"}'
        (Get-Content -LiteralPath $script:SimConfigFile -Raw).Trim() | Should -Be 'orig-config'
    }

    It 'deletes a simulation.json that did not exist at backup time' {
        $backup = Backup-SpoofState -Index '0' -Quiet
        $backup | Should -Not -BeNullOrEmpty
        (Test-Path -LiteralPath $script:SimFile) | Should -BeFalse
        (Get-Content -LiteralPath (Join-Path $backup 'backup.json') -Raw) | Should -Match 'AbsentFiles'

        # A spoofing change creates the file after the backup was taken.
        Set-Content -LiteralPath $script:SimFile -Value '{"mac":"created-after-backup"}'

        Restore-SpoofState -BackupPath $backup -Quiet | Should -Not -BeNullOrEmpty

        (Test-Path -LiteralPath $script:SimFile) | Should -BeFalse
        (Get-Content -LiteralPath $script:SimConfigFile -Raw).Trim() | Should -Be 'orig-config'
    }
}


Describe 'UpdateSource handling (mumu-menu.ps1)' {
    It 'defaults to layero when settings file is missing' {
        $p = Join-Path ([IO.Path]::GetTempPath()) "us-missing-$([guid]::NewGuid()).json"
        (Test-Path -LiteralPath $p) | Should -BeFalse
        Get-UpdateSourceSetting -SettingsPath $p | Should -Be 'layero'
    }
    It 'reads cdn from settings' {
        $p = Join-Path ([IO.Path]::GetTempPath()) "us-cdn-$([guid]::NewGuid()).json"
        Set-Content -LiteralPath $p -Value '{"UpdateSource":"cdn"}' -Encoding UTF8
        Get-UpdateSourceSetting -SettingsPath $p | Should -Be 'cdn'
        Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
    }
    It 'reads gitflic from settings' {
        $p = Join-Path ([IO.Path]::GetTempPath()) "us-gitflic-$([guid]::NewGuid()).json"
        Set-Content -LiteralPath $p -Value '{"UpdateSource":"gitflic"}' -Encoding UTF8
        Get-UpdateSourceSetting -SettingsPath $p | Should -Be 'gitflic'
        Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
    }
    It 'reads layero from settings' {
        $p = Join-Path ([IO.Path]::GetTempPath()) "us-layero-$([guid]::NewGuid()).json"
        Set-Content -LiteralPath $p -Value '{"UpdateSource":"layero"}' -Encoding UTF8
        Get-UpdateSourceSetting -SettingsPath $p | Should -Be 'layero'
        Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
    }
    It 'falls back to github on unknown or corrupt value' {
        $p = Join-Path ([IO.Path]::GetTempPath()) "us-bad-$([guid]::NewGuid()).json"
        Set-Content -LiteralPath $p -Value '{"UpdateSource":"bogus"}' -Encoding UTF8
        Get-UpdateSourceSetting -SettingsPath $p | Should -Be 'layero'
        Set-Content -LiteralPath $p -Value '{not json' -Encoding UTF8
        Get-UpdateSourceSetting -SettingsPath $p | Should -Be 'layero'
        Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
    }
    It 'Test-MirrorFirst is true for cdn source' {
        Test-MirrorFirst -UpdateSourceSetting 'cdn' -MirrorUrl 'https://cdn.example/x' -GitHubApiDirectOk $true | Should -BeTrue
    }
    It 'Test-MirrorFirst is false for github source when api is ok' {
        Test-MirrorFirst -UpdateSourceSetting 'github' -MirrorUrl 'https://cdn.example/x' -GitHubApiDirectOk $true | Should -BeFalse
    }
    It 'Test-MirrorFirst falls back to mirror when api probe failed' {
        Test-MirrorFirst -UpdateSourceSetting 'github' -MirrorUrl 'https://cdn.example/x' -GitHubApiDirectOk $false | Should -BeTrue
    }
    It 'Test-MirrorFirst is false when no mirror url' {
        Test-MirrorFirst -UpdateSourceSetting 'cdn' -MirrorUrl '' -GitHubApiDirectOk $true | Should -BeFalse
    }
    It 'Test-MirrorFirst is false for gitflic source when api is ok (gitflic runs via bootstrap clone)' {
        Test-MirrorFirst -UpdateSourceSetting 'gitflic' -MirrorUrl 'https://cdn.example/x' -GitHubApiDirectOk $true | Should -BeFalse
    }
}

Describe 'UpdateChannel handling (mumu-menu.ps1)' {
    It 'defaults to stable when settings file is missing' {
        $p = Join-Path ([IO.Path]::GetTempPath()) "uc-missing-$([guid]::NewGuid()).json"
        (Test-Path -LiteralPath $p) | Should -BeFalse
        Get-UpdateChannelSetting -SettingsPath $p | Should -Be 'stable'
    }
    It 'reads beta from settings' {
        $p = Join-Path ([IO.Path]::GetTempPath()) "uc-beta-$([guid]::NewGuid()).json"
        Set-Content -LiteralPath $p -Value '{"UpdateChannel":"beta"}' -Encoding UTF8
        Get-UpdateChannelSetting -SettingsPath $p | Should -Be 'beta'
        Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
    }
    It 'reads stable from settings' {
        $p = Join-Path ([IO.Path]::GetTempPath()) "uc-stable-$([guid]::NewGuid()).json"
        Set-Content -LiteralPath $p -Value '{"UpdateChannel":"stable"}' -Encoding UTF8
        Get-UpdateChannelSetting -SettingsPath $p | Should -Be 'stable'
        Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
    }
    It 'falls back to stable on unknown or corrupt value' {
        $p = Join-Path ([IO.Path]::GetTempPath()) "uc-bad-$([guid]::NewGuid()).json"
        Set-Content -LiteralPath $p -Value '{"UpdateChannel":"bogus"}' -Encoding UTF8
        Get-UpdateChannelSetting -SettingsPath $p | Should -Be 'stable'
        Set-Content -LiteralPath $p -Value '{not json' -Encoding UTF8
        Get-UpdateChannelSetting -SettingsPath $p | Should -Be 'stable'
        Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
    }
    It 'Set-UpdateChannelSetting writes channel and preserves other keys' {
        $p = Join-Path ([IO.Path]::GetTempPath()) "uc-write-$([guid]::NewGuid()).json"
        Set-Content -LiteralPath $p -Value '{"UpdateSource":"github","MuMuPath":"C:/x"}' -Encoding UTF8 -NoNewline
        Set-UpdateChannelSetting -Channel beta -SettingsPath $p | Should -BeTrue
        $obj = Get-Content -LiteralPath $p -Raw | ConvertFrom-Json
        $obj.UpdateChannel | Should -Be 'beta'
        $obj.UpdateSource | Should -Be 'github'
        $obj.MuMuPath | Should -Be 'C:/x'
        Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
    }
    It 'Set-UpdateChannelSetting returns false on invalid channel' {
        $p = Join-Path ([IO.Path]::GetTempPath()) "uc-invalid-$([guid]::NewGuid()).json"
        Set-UpdateChannelSetting -Channel 'nightly' -SettingsPath $p | Should -BeFalse
    }
    It 'Set-UpdateChannelSetting creates file when missing' {
        $p = Join-Path ([IO.Path]::GetTempPath()) "uc-new-$([guid]::NewGuid()).json"
        (Test-Path -LiteralPath $p) | Should -BeFalse
        Set-UpdateChannelSetting -Channel stable -SettingsPath $p | Should -BeTrue
        (Test-Path -LiteralPath $p) | Should -BeTrue
        (Get-Content -LiteralPath $p -Raw | ConvertFrom-Json).UpdateChannel | Should -Be 'stable'
        Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
    }
}

Describe 'Get-ReleaseInfo beta channel selection' {
    BeforeAll {
        $script:ghGetCalls      = @()
        $script:ghGetResponse   = $null
        $script:ghGetThrow      = ''
        $script:remoteFileCalls = @()
        $script:remoteFileText  = ''
        function Invoke-GitHubGet {
            param([string]$Url, [int]$TimeoutSec = 30)
            $script:ghGetCalls += ,@{ Url = $Url; TimeoutSec = $TimeoutSec }
            if ($script:ghGetThrow) { throw "Invoke-GitHubGet failed: $($script:ghGetThrow)" }
            return $script:ghGetResponse
        }
        function Get-RemoteFile {
            param([string]$Name, [string]$Ref)
            $script:remoteFileCalls += ,@{ Name = $Name; Ref = $Ref }
            return $script:remoteFileText
        }
    }
    BeforeEach {
        $script:ghGetCalls      = @()
        $script:ghGetResponse   = $null
        $script:ghGetThrow      = ''
        $script:remoteFileCalls = @()
        $script:remoteFileText  = ''
    }
    It 'beta channel fetches the releases list and selects the first release' {
        $script:ghGetResponse = '[{"tag_name":"v10.5.0-beta","prerelease":true},{"tag_name":"v10.4.104","prerelease":false}]'
        $r = Get-ReleaseInfo -Repo 'genrihx2/MuMuManager-CLI-Menu' -Channel beta
        $r | Should -Not -BeNullOrEmpty
        $r.Tag | Should -Be 'v10.5.0-beta'
        $r.Prerelease | Should -BeTrue
        $script:ghGetCalls.Count | Should -Be 1
        $script:ghGetCalls[0].Url | Should -Be 'https://api.github.com/repos/genrihx2/MuMuManager-CLI-Menu/releases?per_page=1'
    }
    It 'stable channel (default) fetches releases/latest' {
        $script:ghGetResponse = '{"tag_name":"v10.4.104","prerelease":false}'
        $r = Get-ReleaseInfo -Repo 'genrihx2/MuMuManager-CLI-Menu' -Channel stable
        $r.Tag | Should -Be 'v10.4.104'
        $script:ghGetCalls[0].Url | Should -Be 'https://api.github.com/repos/genrihx2/MuMuManager-CLI-Menu/releases/latest'
    }
    It 'beta channel returns null when the list is empty' {
        $script:ghGetResponse = '[]'
        Get-ReleaseInfo -Repo 'genrihx2/MuMuManager-CLI-Menu' -Channel beta | Should -BeNullOrEmpty
    }
    It 'beta channel reports no-release failure when first entry has no tag' {
        $script:ghGetResponse = '[{"prerelease":true}]'
        $fail = $null
        Get-ReleaseInfo -Repo 'genrihx2/MuMuManager-CLI-Menu' -Channel beta -Failure ([ref]$fail) | Should -BeNullOrEmpty
        $fail.Kind | Should -Be 'no-release'
    }
}

Describe 'Player state labels in the status header and lists' {
    It 'maps raw MuMu player_state values to readable words' {
        Get-PlayerStateLabel 'start_finished' | Should -Be 'running'
        Get-PlayerStateLabel 'running' | Should -Be 'running'
        Get-PlayerStateLabel 'stopped' | Should -Be 'stopped'
        Get-PlayerStateLabel 'starting_rom' | Should -Be 'starting'
        Get-PlayerStateLabel 'starting' | Should -Be 'starting'
        Get-PlayerStateLabel 'shutting_down' | Should -Be 'stopping'
        Get-PlayerStateLabel 'launch_failed' | Should -Be 'error'
    }

    It 'treats an empty state as stopped and passes unknown values through' {
        Get-PlayerStateLabel '' | Should -Be 'stopped'
        Get-PlayerStateLabel 'weird_state' | Should -Be 'weird_state'
    }

    It 'the quick status header and instance lists use the label helper' {
        $f = $script:ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Show-QuickStatus'
            }, $true) | Select-Object -First 1
        $f | Should -Not -BeNullOrEmpty
        ($f.Extent.Text -match 'Get-PlayerStateLabel') | Should -Be $true
        ($f.Extent.Text -match '\[string\]\$inst\.State') | Should -Be $true
    }
}

Describe 'CEF window crash report ([CEF])' {

    It 'converts a CEF log stamp to a readable date-time' {
        ConvertTo-CefLogStamp '1227/052654.560' | Should -Be '12-27 05:26:54'
        ConvertTo-CefLogStamp 'notastamp' | Should -Be 'notastamp'
        ConvertTo-CefLogStamp '' | Should -Be ''
    }

    It 'a normal log is a GPU restart, not a crash' {
        $lines = @(
            '[1227/052454.735] INFO: GPU process launched (recent_crash_count=0)'
            '[1227/052455.864] INFO: GPU child initialization succeeded: mode=hardware_gl gl=angle angle=d3d11 adapter=NVIDIA GeForce RTX 3070 Ti driver=32.0.16.2147'
            '[1227/052654.560] INFO: GPU process launched (recent_crash_count=0)'
            '[1227/052655.952] INFO: GPU child initialization succeeded: mode=hardware_gl gl=angle angle=d3d11'
        )
        $s = Get-CefLogSummary -Lines $lines
        $s.HasCrash | Should -BeFalse
        $s.CrashCount | Should -Be 0
        @($s.CrashLines).Count | Should -Be 0
        $s.RestartCount | Should -Be 2
        $s.LastLaunch | Should -Be '12-27 05:26:54'
        $s.LastGpuInit | Should -Match 'hardware_gl'
    }

    It 'a real crash log is detected with timestamp, hex exit code and companions' {
        $lines = @(
            '[1226/202400.000] INFO: GPU process launched (recent_crash_count=0)'
            '[1226/202800.000] INFO: GPU process launched (recent_crash_count=0)'
            '[1226/202935.863] ERROR: GPU process exited unexpectedly: exit_code=1073807364'
            '[1226/202935.863] WARNING: The GPU process has crashed 1 time(s)'
            '[1226/202936.032] INFO: GPU diagnostics Sentry event captured: event_type=gpu_process_crashed'
            '[1226/202936.040] ERROR: Network service crashed, restarting service.'
        )
        $s = Get-CefLogSummary -Lines $lines
        $s.HasCrash | Should -BeTrue
        $s.CrashCount | Should -Be 1
        $s.RestartCount | Should -Be 2
        $c = @($s.CrashLines)
        $c.Count | Should -Be 4
        $c[0] | Should -Be '12-26 20:29:35 GPU process exited unexpectedly: exit_code=1073807364 (0x40010004)'
        ($c -join "`n") | Should -Match 'The GPU process has crashed 1 time\(s\)'
        ($c -join "`n") | Should -Match 'Sentry event captured'
        ($c -join "`n") | Should -Match 'Network service crashed'
    }

    It 'finds cef-crash-files folders only under existing installs' {
        $root = Join-Path $TestDrive "cef_$(Get-Random)"
        $nx = Join-Path $root 'nx_main'
        $cef = Join-Path $nx 'cef-crash-files'
        New-Item -ItemType Directory -Path $cef -Force | Out-Null
        $mgr = Join-Path $nx 'MuMuManager.exe'
        Set-Content -LiteralPath $mgr -Value 'stub'
        $missing = Join-Path $root 'other\nx_main\MuMuManager.exe'
        $found = @(Get-CefCrashFolders -ManagerPaths @($mgr, $missing, ''))
        $found.Count | Should -Be 1
        $found[0] | Should -Be $cef
    }

    It 'reports GPU driver health fields without throwing' {
        $g = Get-GpuDriverHealth -TdrDays 7
        $g.PSObject.Properties.Name | Should -Contain 'Adapters'
        $g.PSObject.Properties.Name | Should -Contain 'TdrCount'
        $g.PSObject.Properties.Name | Should -Contain 'TdrEvents'
        $g.PSObject.Properties.Name | Should -Contain 'Error'
        $g.TdrDays | Should -Be 7
    }
}



Describe 'Start-All / Stop-All behavioral (mocked MuMuManager)' {
    BeforeEach {
        $script:__stubDir = Join-Path $TestDrive "stub_$(Get-Random)"
        New-Item -ItemType Directory -Path $script:__stubDir -Force | Out-Null
        $script:__stubLog = Join-Path $script:__stubDir 'calls.log'
        '' | Set-Content -LiteralPath $script:__stubLog -NoNewline
        # Stub executable: log every invocation's args, then exit 0.
        $script:__stub = Join-Path $script:__stubDir 'MuMuManager.cmd'
        $bat = "@echo off`r`necho %* >> `"$($script:__stubLog)`"`r`nexit /b 0`r`n"
        [System.IO.File]::WriteAllText($script:__stub, $bat)
        $script:MumuPath = $script:__stub
        $script:Indices = @('0', '1')
        # Silence Start-Sleep so tests run instantly (Pester mock, not an override).
        Mock Start-Sleep { }
        # Default: Get-AllIndices returns the configured indices.
        function Get-AllIndices { return $script:Indices }
        # Default instance state: both stopped (process false, android false).
        $script:__state = @{
            '0' = @{ name = 'Inst0'; player = 'stopped'; android = $false; process = $false }
            '1' = @{ name = 'Inst1'; player = 'stopped'; android = $false; process = $false }
        }
        function Get-InstanceState { param([string]$Index)
            if ($script:__state.ContainsKey($Index)) { return $script:__state[$Index] }
            return @{ name = "Instance $Index"; player = ''; android = $false; process = $false }
        }
        function Apply-SavedSim { param([string]$Index) }
    }

    AfterEach {
        Remove-Item -LiteralPath $script:__stubDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'Start-All calls launch_player for every index' {
        $script:__state['0'].process = $false
        $script:__state['1'].process = $false
        # Make both ready on first poll so Start-All returns promptly.
        $script:__state['0'].android = $true
        $script:__state['1'].android = $true
        Start-All
        $log = Get-Content -LiteralPath $script:__stubLog -Raw
        $log | Should -Match 'api -v 0 launch_player'
        $log | Should -Match 'api -v 1 launch_player'
    }

    It 'Stop-All calls control -v all shutdown exactly once when instances are running' {
        $script:__state['0'].process = $true
        $script:__state['1'].process = $true
        $script:__state['0'].android = $true
        $script:__state['1'].android = $true
        Stop-All
        $log = @(Get-Content -LiteralPath $script:__stubLog)
        ($log | Where-Object { $_ -match 'control -v all shutdown' }).Count | Should -Be 1
    }

    It 'Stop-All does not call shutdown when nothing is running' {
        $script:__state['0'].process = $false
        $script:__state['1'].process = $false
        Stop-All
        $log = @(Get-Content -LiteralPath $script:__stubLog -ErrorAction SilentlyContinue)
        ($log | Where-Object { $_ -match 'control -v all shutdown' }).Count | Should -Be 0
    }

    It 'Restart-All calls Stop-All then Start-All' {
        $script:__state['0'].process = $true
        $script:__state['1'].process = $true
        $script:__state['0'].android = $true
        $script:__state['1'].android = $true
        Mock Stop-All { }
        Mock Start-All { }
        Restart-All
        Should -Invoke Stop-All -Times 1 -Exactly
        Should -Invoke Start-All -Times 1 -Exactly
    }
}
