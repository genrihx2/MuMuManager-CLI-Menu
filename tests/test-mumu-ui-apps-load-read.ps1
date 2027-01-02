#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

<#
    Regression test for Read-AppsLoadLog (mumu-ui.ps1).

    The apps-load read path must tolerate a transient lock on the log file
    (MuMuManager.exe may still hold the handle right after exit). This test
    opens an exclusive handle on the log, releases it after a short delay, and
    asserts that Read-AppsLoadLog retries and returns the file content.
#>
$ErrorActionPreference = 'Stop'

Describe 'Read-AppsLoadLog retry on locked file (mumu-ui.ps1)' {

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
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Read-AppsLoadLog'
        }, $true) | Select-Object -First 1
        if (-not $fn) { throw 'Read-AppsLoadLog function not found' }
        . ([scriptblock]::Create($fn.Extent.Text))

        $script:tmpRoot = Join-Path ([IO.Path]::GetTempPath()) ('apps-load-read-' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:tmpRoot -Force | Out-Null
    }

    AfterAll {
        if ($script:tmpRoot -and (Test-Path -LiteralPath $script:tmpRoot)) {
            Remove-Item -LiteralPath $script:tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'returns the log content when the file is not locked' {
        $log = Join-Path $script:tmpRoot 'a.log'
        [System.IO.File]::WriteAllText($log, 'hello', [System.Text.Encoding]::UTF8)
        $r = Read-AppsLoadLog -Log $log -ErrLog $null
        $r | Should -Be 'hello'
    }

    It 'retries and succeeds when the log is locked at first' {
        $log = Join-Path $script:tmpRoot 'b.log'
        [System.IO.File]::WriteAllText($log, 'locked-content', [System.Text.Encoding]::UTF8)

        $job = Start-Job -ScriptBlock {
            param($p)
            $fs = [System.IO.File]::Open($p, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::None)
            Start-Sleep -Milliseconds 150
            $fs.Dispose()
        } -ArgumentList $log
        try {
            $r = Read-AppsLoadLog -Log $log -ErrLog $null
            $r | Should -Be 'locked-content'
        } finally {
            Wait-Job $job -Timeout 10 | Out-Null
            Remove-Job $job -Force -ErrorAction SilentlyContinue
        }
    }

    It 'appends err-log content when present' {
        $log = Join-Path $script:tmpRoot 'c.log'
        $err = Join-Path $script:tmpRoot 'c.err'
        [System.IO.File]::WriteAllText($log, 'main', [System.Text.Encoding]::UTF8)
        [System.IO.File]::WriteAllText($err, 'err', [System.Text.Encoding]::UTF8)
        $r = Read-AppsLoadLog -Log $log -ErrLog $err
        $r | Should -Be "main`r`nerr"
    }

    It 'returns empty string when neither file exists' {
        $r = Read-AppsLoadLog -Log (Join-Path $script:tmpRoot 'nope.log') -ErrLog $null
        $r | Should -Be ''
    }
}
