#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    Pester tests for the one-shot modes of mumu-ui.ps1
    (-FixGithubHosts, -FixEnvironment, -ComRegister).

    Regression guard: the one-shot dispatch blocks once ran before L and
    $script:LangStrings were defined. When Start-Process failed, or after the
    elevated action finished, the console showed:
        L is not recognized as the name of a cmdlet ...
    These tests check the definition order and run each switch in a child
    process. The run is made safe: a temp copy forces the non-elevated
    Start-Process branch and stubs Start-Process to throw, so no hosts,
    service or registry change happens and no UAC prompt appears.

    Run locally:
      pwsh -NoProfile -File tests/run-pester.ps1
#>
$ErrorActionPreference = 'Stop'

Describe 'mumu-ui.ps1 one-shot modes' {

    BeforeAll {
        $candidates = @()
        if ($PSScriptRoot) { $candidates += (Join-Path (Split-Path -Parent $PSScriptRoot) 'mumu-ui.ps1') }
        $candidates += (Join-Path (Get-Location).Path 'mumu-ui.ps1')

        $script:uiPath = $null
        foreach ($cand in $candidates) {
            if ($cand -and (Test-Path -LiteralPath $cand)) {
                $script:uiPath = (Resolve-Path -LiteralPath $cand).Path
                break
            }
        }
        if (-not $script:uiPath) { throw 'mumu-ui.ps1 not found' }

        $script:raw = [System.IO.File]::ReadAllText($script:uiPath)

        # Child engine: the same PowerShell engine that runs this test.
        if (Test-Path -LiteralPath (Join-Path $PSHOME 'pwsh.exe') -PathType Leaf) { $script:engineExe = Join-Path $PSHOME 'pwsh.exe' }
        elseif (Test-Path -LiteralPath (Join-Path $PSHOME 'pwsh') -PathType Leaf) { $script:engineExe = Join-Path $PSHOME 'pwsh' }
        elseif (Test-Path -LiteralPath (Join-Path $PSHOME 'powershell.exe') -PathType Leaf) { $script:engineExe = Join-Path $PSHOME 'powershell.exe' }
        else { $script:engineExe = 'pwsh' }

        $script:tmpRoot = Join-Path ([IO.Path]::GetTempPath()) ("mumu-ui-oneshot-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:tmpRoot -Force | Out-Null
    }

    AfterAll {
        Remove-Item -LiteralPath $script:tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'defines $script:LangStrings and L before the one-shot dispatch blocks' {
        $langPos = $script:raw.IndexOf('$script:LangStrings = @{')
        $lPos = $script:raw.IndexOf('function global:L {')
        if ($lPos -lt 0) { $lPos = $script:raw.IndexOf('function L {') }

        $langPos | Should -BeGreaterThan -1
        $lPos | Should -BeGreaterThan -1

        foreach ($sw in @('$ComRegister', '$FixEnvironment', '$FixGithubHosts')) {
            $dispatchPos = $script:raw.IndexOf("if ($sw) {")
            $dispatchPos | Should -BeGreaterThan -1 -Because "the $sw dispatch block must exist"
            $dispatchPos | Should -BeGreaterThan $langPos -Because "the $sw block must run after LangStrings is defined"
            $dispatchPos | Should -BeGreaterThan $lPos -Because "the $sw block must run after L is defined"
        }
    }

    It 'runs <Switch> without a missing command and exits 0' -ForEach @(
        @{ Label = 'FixGithubHosts'; Switch = '-FixGithubHosts' },
        @{ Label = 'FixEnvironment'; Switch = '-FixEnvironment' },
        @{ Label = 'ComRegister'; Switch = '-ComRegister' }
    ) {
        # Patch only a COPY: force the non-elevated branch so the script
        # never calls the destructive elevated helpers.
        $original = 'if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {'
        $forced = 'if ($true) {  # test: force non-elevated branch'
        $src = $script:raw.Replace($original, $forced)
        # Fail loudly if the admin check was not found or not fully replaced,
        # so this test can never fall through to the real elevated path.
        $src | Should -Not -Be $script:raw -Because 'the admin-check pattern must be found in mumu-ui.ps1'
        $src | Should -Not -Match ([regex]::Escape($original)) -Because 'every admin-check branch must be forced non-elevated'
        $src | Should -Match ([regex]::Escape($forced)) -Because 'the non-elevated branch must be present in the test copy'
        $patched = Join-Path $script:tmpRoot ("mumu-ui-$Label.ps1")
        [IO.File]::WriteAllText($patched, $src, (New-Object System.Text.UTF8Encoding($false)))

        $wrapper = Join-Path $script:tmpRoot ("run-$Label.ps1")
        $escaped = $patched.Replace("'", "''")
        $wrapperText = @"
function global:Start-Process { throw 'test: Start-Process blocked' }
function global:Read-Host { return '' }
& '$escaped' $Switch
exit 0
"@
        [IO.File]::WriteAllText($wrapper, $wrapperText, (New-Object System.Text.UTF8Encoding($false)))

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:engineExe
        $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$wrapper`""
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $proc = [System.Diagnostics.Process]::Start($psi)
        $stdout = $proc.StandardOutput.ReadToEnd()
        $stderr = $proc.StandardError.ReadToEnd()
        $proc.WaitForExit()
        $all = "$stdout`n$stderr"

        $all | Should -Not -Match 'CommandNotFoundException|not recognized'
        $proc.ExitCode | Should -Be 0
    }
}
