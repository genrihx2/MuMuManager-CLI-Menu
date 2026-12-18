#requires -Version 5.1
<#
.SYNOPSIS
    Runs the same PSScriptAnalyzer and Pester checks as CI, before a push.

.DESCRIPTION
    CI has two gates that catch most local mistakes:

      1. PSScriptAnalyzer (.github/workflows/powershell.yml and
         security-scan.yml): .github/scripts/psa-sarif.ps1 writes
         results.sarif and the check FAILS when that file has any finding.
      2. Pester (.github/workflows/tests.yml): tests/run-pester.ps1 runs
         the unit suite (CI pins Pester 5.7.1, use -PesterVersion 5.7.1).

    This script runs both gates against the current working tree and prints
    one summary. It stops with exit code 1 when either gate fails. The SARIF
    file goes to the temp folder, so nothing is left in the repo.

    Run it from the repo root with either engine:

        pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/check-local.ps1
        powershell -NoProfile -ExecutionPolicy Bypass -File scripts/check-local.ps1

    CI runs the analyzer on pwsh and the suite on BOTH engines (5.1 and pwsh).
    To match all CI legs, run this script once per engine.

.PARAMETER SkipAnalyzer
    Do not run the PSScriptAnalyzer scan.

.PARAMETER SkipPester
    Do not run the Pester suite.

.PARAMETER PesterVersion
    Pester version passed to tests/run-pester.ps1. Empty (default) = any
    installed Pester 5.x or newer, the plain local run. CI pins 5.7.1, so
    pass -PesterVersion 5.7.1 (or run tests/run-matrix.ps1) to match it.
    That needs network access the first time to download the module.

.PARAMETER PesterFilter
    Optional test name filter passed to tests/run-pester.ps1 (-Filter).
    Empty = run the whole suite, like CI.

.EXAMPLE
    pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/check-local.ps1
#>
[CmdletBinding()]
param(
    [switch]$SkipAnalyzer,
    [switch]$SkipPester,
    [string]$PesterVersion = '',
    [string]$PesterFilter = ''
)

$ErrorActionPreference = 'Stop'

if ($SkipAnalyzer -and $SkipPester) {
    throw 'Both checks are skipped - nothing to do.'
}

$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
$failed = @()
try {
    # --- Gate 1: PSScriptAnalyzer, same script and same pass/fail rule as CI.
    if (-not $SkipAnalyzer) {
        Write-Host ''
        Write-Host '=== PSScriptAnalyzer (CI: powershell.yml, security-scan.yml) ===' -ForegroundColor Cyan

        # CI runs the scan with pwsh. Use pwsh here too when it is installed.
        $pwsh = Get-Command pwsh -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        $engine = if ($pwsh) { $pwsh.Source } else { (Get-Process -Id $PID).Path }

        $sarif = Join-Path ([IO.Path]::GetTempPath()) ("mumu-psa-{0}.sarif" -f [guid]::NewGuid().ToString('N'))
        try {
            & $engine -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root '.github/scripts/psa-sarif.ps1') -OutFile $sarif
            $scanExit = $LASTEXITCODE

            if ($scanExit -ne 0) {
                Write-Host "PSScriptAnalyzer FAILED: the scan did not run (exit $scanExit)" -ForegroundColor Red
                $failed += 'PSScriptAnalyzer'
            } elseif (-not (Test-Path -LiteralPath $sarif -PathType Leaf)) {
                Write-Host 'PSScriptAnalyzer FAILED: no SARIF output - the scan did not run' -ForegroundColor Red
                $failed += 'PSScriptAnalyzer'
            } else {
                $doc = Get-Content -LiteralPath $sarif -Raw | ConvertFrom-Json
                $count = 0
                foreach ($run in @($doc.runs)) {
                    if ($run.results) { $count += @($run.results).Count }
                }
                if ($count -gt 0) {
                    Write-Host ("PSScriptAnalyzer FAILED: {0} finding(s) - CI fails on any finding" -f $count) -ForegroundColor Red
                    $failed += 'PSScriptAnalyzer'
                } else {
                    Write-Host 'PSScriptAnalyzer: 0 findings - check passes' -ForegroundColor Green
                }
            }
        } finally {
            Remove-Item -LiteralPath $sarif -Force -ErrorAction SilentlyContinue
        }
    }

    # --- Gate 2: Pester, through the same runner CI calls.
    if (-not $SkipPester) {
        Write-Host ''
        Write-Host '=== Pester (CI: tests/run-pester.ps1) ===' -ForegroundColor Cyan

        $runner = Join-Path $root 'tests/run-pester.ps1'
        $runnerArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $runner)
        if ($PesterVersion) { $runnerArgs += @('-PesterVersion', $PesterVersion) }
        if ($PesterFilter) { $runnerArgs += @('-Filter', $PesterFilter) }

        # Run the suite on the engine that started this script (Windows
        # PowerShell 5.1 or pwsh), so the two CI legs can be replayed by
        # starting the script once with each engine.
        & (Get-Process -Id $PID).Path @runnerArgs
        if ($LASTEXITCODE -ne 0) {
            Write-Host ("Pester FAILED (exit {0})" -f $LASTEXITCODE) -ForegroundColor Red
            $failed += 'Pester'
        } else {
            Write-Host 'Pester: all tests passed' -ForegroundColor Green
        }
    }
} finally {
    Pop-Location
}

Write-Host ''
if ($failed.Count -gt 0) {
    Write-Host ("local check result: FAILED - {0}" -f ($failed -join ', ')) -ForegroundColor Red
    exit 1
}
Write-Host 'local check result: all green' -ForegroundColor Green
exit 0
