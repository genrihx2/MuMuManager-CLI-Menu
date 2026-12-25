#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

<#
    Regression test for Invoke-Mgr (mumu-ui.ps1).

    MuMuManager.exe exits with a null ExitCode when its stdout is redirected,
    even on a successful command (errcode 0). Invoke-Mgr must therefore treat
    Ok as true based on errcode alone, not on ExitCode. These tests point
    $script:Mgr at a fake manager that prints a chosen errcode and exits with
    a non-zero code, and assert that Ok follows errcode, not the exit code.

    Run alone:
      pwsh -NoProfile -STA -Command "Invoke-Pester -Path './tests/test-mumu-ui-invoke-mgr.ps1' -Output Normal"
#>
$ErrorActionPreference = 'Stop'

Describe 'Invoke-Mgr Ok computation (mumu-ui.ps1)' {

    BeforeAll {
        $candidates = @()
        if ($PSScriptRoot) { $candidates += (Join-Path (Split-Path -Parent $PSScriptRoot) 'mumu-ui.ps1') }
        $candidates += (Join-Path (Get-Location).Path 'mumu-ui.ps1')
        $script:uiPath = $null
        foreach ($cand in $candidates) {
            if ($cand -and (Test-Path -LiteralPath $cand)) { $script:uiPath = (Resolve-Path -LiteralPath $cand).Path; break }
        }
        if (-not $script:uiPath) { throw 'mumu-ui.ps1 not found' }

        $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:uiPath, [ref]$null, [ref]$errs)
        if ($errs -and $errs.Count) { throw "mumu-ui.ps1 has syntax errors: $($errs[0].Message)" }

        $fn = $ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Invoke-Mgr'
        }, $true) | Select-Object -First 1
        if (-not $fn) { throw 'Invoke-Mgr function not found' }
        . ([scriptblock]::Create($fn.Extent.Text))

        # Stub helpers that Invoke-Mgr's non-happy paths may touch.
        function Write-UiError { param($m) }

        # Fake manager: prints the requested JSON and exits with a non-zero code,
        # reproducing the null/non-zero ExitCode that MuMuManager.exe yields
        # when stdout is redirected.
        $script:tmpRoot = Join-Path ([IO.Path]::GetTempPath()) ('invoke-mgr-' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:tmpRoot -Force | Out-Null
        $script:fakeMgr = Join-Path $script:tmpRoot 'fake-mgr.cmd'
        $script:window = $null

        $script:makeFake = {
            param([int]$ErrCode)
            $body = "@echo {`"errcode`":$ErrCode,`"errmsg`":`"`"}" + "`r`n" + "exit /b 1"
            Set-Content -LiteralPath $script:fakeMgr -Value $body -Encoding ASCII
        }
    }

    AfterAll {
        if ($script:tmpRoot -and (Test-Path -LiteralPath $script:tmpRoot)) {
            Remove-Item -LiteralPath $script:tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'returns Ok=$true when errcode is 0 even though ExitCode is non-zero' {
        & $script:makeFake 0
        $script:Mgr = $script:fakeMgr
        $r = Invoke-Mgr -Arguments @('control', '-v', '0', 'launch') -Quiet -TimeoutSec 30
        $r.Ok | Should -BeTrue
        $r.TimedOut | Should -BeFalse
        $r.Text | Should -Match '"errcode"\s*:\s*0'
    }

    It 'returns Ok=$false when errcode is non-zero' {
        & $script:makeFake 5
        $script:Mgr = $script:fakeMgr
        $r = Invoke-Mgr -Arguments @('control', '-v', '0', 'launch') -Quiet -TimeoutSec 30
        $r.Ok | Should -BeFalse
        $r.Text | Should -Match '"errcode"\s*:\s*5'
    }

    It 'returns Ok=$false when the process times out' {
        # A fake manager that never exits.
        $neverPath = Join-Path $script:tmpRoot 'never-exit.cmd'
        Set-Content -LiteralPath $neverPath -Value "@echo {`"errcode`":0}`r`n:loop`r`ngoto loop" -Encoding ASCII
        $script:Mgr = $neverPath
        $r = Invoke-Mgr -Arguments @('control', '-v', '0', 'launch') -Quiet -TimeoutSec 1
        $r.Ok | Should -BeFalse
        $r.Text | Should -Match 'timeout'
    }
}