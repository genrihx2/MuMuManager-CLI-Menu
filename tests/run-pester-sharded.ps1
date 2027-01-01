# Local runner that runs the Pester suite in shards, one fresh process per
# shard. The single-process full run can hit OS process/handle limits on a
# developer machine and die mid-way (green-looking run, untrustworthy result).
# Each shard gets its own process, so state and handles are released between
# shards while the test set is still complete and disjoint.
#
#   powershell -ExecutionPolicy Bypass -File tests/run-pester-sharded.ps1
#   pwsh -NoProfile -ExecutionPolicy Bypass -File tests/run-pester-sharded.ps1 -ShardCount 4
#   -ModuleDir / -PesterVersion behave exactly as in tests/run-pester.ps1.
#
# Exit code is 0 only when every shard passes.

param(
    [int]$ShardCount = 4,
    [string]$PesterVersion = '',
    [string]$ModuleDir = '',
    [string[]]$ExcludeTag = @()
)

$ErrorActionPreference = 'Stop'

if ($ShardCount -lt 1) { throw "-ShardCount must be 1 or more, got $ShardCount." }

$runner = Join-Path $PSScriptRoot 'run-pester.ps1'
if (-not (Test-Path -LiteralPath $runner -PathType Leaf)) {
    throw "run-pester.ps1 not found next to run-pester-sharded.ps1: $runner"
}

# Spawn the same engine that launched this script: a developer on Windows
# PowerShell 5.1 gets 5.1 shards, a pwsh 7 user gets 7 shards.
$psExe = (Get-Process -Id $PID).Path
if (-not $psExe) {
    $psExe = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh' } else { 'powershell.exe' }
}

$failed = @()
for ($i = 1; $i -le $ShardCount; $i++) {
    Write-Host ''
    Write-Host "=== Pester shard $i/$ShardCount ===" -ForegroundColor Cyan
    $exeArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $runner,
        '-ShardIndex', "$i", '-ShardCount', "$ShardCount")
    if ($PesterVersion) { $exeArgs += @('-PesterVersion', $PesterVersion) }
    if ($ModuleDir) { $exeArgs += @('-ModuleDir', $ModuleDir) }
    if ($ExcludeTag.Count -gt 0) { $exeArgs += @('-ExcludeTag', ($ExcludeTag -join ',')) }
    & $psExe @exeArgs
    if ($LASTEXITCODE -ne 0) { $failed += $i }
}

if ($failed.Count -gt 0) {
    throw "Pester shard(s) failed: $($failed -join ', ') of $ShardCount"
}
Write-Host ''
Write-Host "All $ShardCount Pester shards passed." -ForegroundColor Green
