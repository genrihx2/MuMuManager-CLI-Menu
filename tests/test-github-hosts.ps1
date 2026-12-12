# Fixture test for scripts/fix-github-hosts.ps1 - runs against a TEMP copy
# of a hosts file. It never touches the real hosts file.
#
# Oracle: the three-name contract (api.github.com -> 140.82.121.6, both
# Copilot hosts -> 198.18.4.96) plus the script's status lines and backup.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-github-hosts.ps1
# Exit 0 = pass, 1 = fail (the first bad assertion stops the run).

#requires -Version 5.1

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$script = Join-Path $root 'scripts\fix-github-hosts.ps1'
if (-not (Test-Path -LiteralPath $script)) { throw "script not found: $script" }

$tmpDir = Join-Path $env:TEMP ('ghhosts-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$fixture = Join-Path $tmpDir 'hosts'
$enc = [Text.Encoding]::GetEncoding(1251)

function Assert-True([bool]$Cond, [string]$Msg) {
    if (-not $Cond) { throw "ASSERT FAILED: $Msg" }
    Write-Host "  [OK] $Msg"
}
function Invoke-Guard([string[]]$Lines, [switch]$Apply) {
    [IO.File]::WriteAllLines($fixture, $Lines, $enc)
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script, '-HostsPath', $fixture)
    if ($Apply) { $argList += '-Apply' }
    $out = @(& powershell.exe @argList 2>&1 | ForEach-Object { "$_" })
    return @{ Code = $LASTEXITCODE; Out = ($out -join "`n"); Lines = @([IO.File]::ReadAllLines($fixture, $enc)) }
}

try {
    Write-Host 'case 1: all correct -> check passes, no backup'
    $good = @('# fake hosts', '127.0.0.1 localhost', '140.82.121.6 api.github.com',
              '198.18.4.96 api.individual.githubcopilot.com', '198.18.4.96 proxy.individual.githubcopilot.com')
    $r = Invoke-Guard $good
    Assert-True ($r.Code -eq 0) 'exit 0 when all three are correct'
    Assert-True ($r.Out -match '\[OK\]') 'reports [OK] lines'
    Assert-True (-not (Test-Path (Join-Path $tmpDir 'hosts.bak-ghhosts-*'))) 'no backup written in check mode'
    Assert-True (($r.Lines -join "`n") -eq ($good -join "`n")) 'file unchanged in check mode'

    Write-Host 'case 2: tunnel rewrite -> check fails, apply fixes, backup written'
    $bad = @('# fake hosts', '127.0.0.1 localhost', '217.60.179.6 api.github.com',
             '217.60.179.6 api.individual.githubcopilot.com', '217.60.179.6 proxy.individual.githubcopilot.com',
             '217.60.179.6 chatgpt.com')
    $r = Invoke-Guard $bad
    Assert-True ($r.Code -eq 1) 'check-only exits 1 on a tunnel rewrite'
    Assert-True ($r.Out -match '\[WRONG\]') 'reports [WRONG] lines'
    $r = Invoke-Guard $bad -Apply
    Assert-True ($r.Code -eq 0) 'apply exits 0 after fix'
    Assert-True ((@($r.Lines | Where-Object { $_ -match 'api\.github\.com' }) -join ',') -match '140\.82\.121\.6') 'api.github.com -> 140.82.121.6'
    Assert-True ($r.Lines -contains '198.18.4.96 api.individual.githubcopilot.com') 'api copilot -> 198.18.4.96'
    Assert-True ($r.Lines -contains '198.18.4.96 proxy.individual.githubcopilot.com') 'proxy copilot -> 198.18.4.96'
    Assert-True ($r.Lines -contains '217.60.179.6 chatgpt.com') 'unrelated line untouched'
    $baks = @(Get-ChildItem -Path $tmpDir -Filter 'hosts.bak-ghhosts-*' -ErrorAction SilentlyContinue)
    Assert-True ($baks.Count -eq 1) 'exactly one timestamped backup written'
    Assert-True ($r.Out -match 'All three GitHub hosts entries are correct') 'reports success after fix'
    $r2 = Invoke-Guard $r.Lines
    Assert-True ($r2.Code -eq 0) 're-check after apply passes'

    Write-Host 'case 3: missing entry -> appended on apply'
    $missing = @('140.82.121.6 api.github.com', '198.18.4.96 api.individual.githubcopilot.com')
    $r = Invoke-Guard $missing -Apply
    Assert-True ($r.Code -eq 0) 'apply exits 0 when an entry is missing'
    Assert-True ($r.Lines -contains '198.18.4.96 proxy.individual.githubcopilot.com') 'missing copilot line appended'

    Write-Host 'case 4: commented-out correct line does not hide a wrong active line'
    $commented = @('# 140.82.121.6 api.github.com', '217.60.179.6 api.github.com',
                   '198.18.4.96 api.individual.githubcopilot.com', '198.18.4.96 proxy.individual.githubcopilot.com')
    $r = Invoke-Guard $commented -Apply
    Assert-True ($r.Code -eq 0) 'apply exits 0'
    Assert-True ($r.Lines -contains '140.82.121.6 api.github.com') 'active line fixed, comment untouched'

    Write-Host ''
    Write-Host 'test-github-hosts.ps1: ALL PASS' -ForegroundColor Green
    exit 0
} finally {
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
