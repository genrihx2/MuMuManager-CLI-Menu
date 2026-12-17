# Fixture test for scripts/fix-github-hosts.ps1 - runs against a TEMP copy
# of a hosts file. It never touches the real hosts file.
#
# Oracle: the three-name contract (api.github.com -> 140.82.121.6 fixed, the
# two Copilot hosts -> the fake-IPs injected with -FakeIpMap, standing in for
# live tunnel DNS) plus the script's status lines and backup. A Copilot line
# holding a different fake-IP is [STALE]: check exits 1, -Apply moves it to
# the live address. A real (non-fake) address is [WRONG] and is refused as a
# wanted value.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-github-hosts.ps1
# Exit 0 = pass, 1 = fail (the first bad assertion stops the run).

#requires -Version 5.1

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$script = Join-Path $root 'scripts\fix-github-hosts.ps1'
if (-not (Test-Path -LiteralPath $script)) { throw "script not found: $script" }

# Engine for child runs: the engine that runs THIS test. Under Windows
# PowerShell 5.1 that is powershell.exe; under pwsh it is pwsh (still the
# 5.1-compatible script, #requires -Version 5.1). CI runs both engines.
if (Test-Path -LiteralPath (Join-Path $PSHOME 'pwsh') -PathType Leaf) { $engineExe = Join-Path $PSHOME 'pwsh' }
elseif (Test-Path -LiteralPath (Join-Path $PSHOME 'pwsh.exe') -PathType Leaf) { $engineExe = Join-Path $PSHOME 'pwsh.exe' }
elseif (Test-Path -LiteralPath (Join-Path $PSHOME 'powershell.exe') -PathType Leaf) { $engineExe = Join-Path $PSHOME 'powershell.exe' }
else { $engineExe = 'pwsh' }

$tmpDir = Join-Path $env:TEMP ('ghhosts-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$fixture = Join-Path $tmpDir 'hosts'
$enc = [Text.Encoding]::GetEncoding(1251)

# Fixture fake-IPs (what the tunnel DNS "currently" answers).
$apiLive = '198.18.4.96'
$proxyLive = '198.18.4.101'
$mapArg = "api.individual.githubcopilot.com=$apiLive,proxy.individual.githubcopilot.com=$proxyLive"

function Assert-True([bool]$Cond, [string]$Msg) {
    if (-not $Cond) { throw "ASSERT FAILED: $Msg" }
    Write-Host "  [OK] $Msg"
}
function Invoke-Guard([string[]]$Lines, [switch]$Apply, [string]$Map) {
    [IO.File]::WriteAllLines($fixture, $Lines, $enc)
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script, '-HostsPath', $fixture, '-FakeIpMap', $Map)
    if ($Apply) { $argList += '-Apply' }
    $out = @(& $engineExe @argList 2>&1 | ForEach-Object { "$_" })
    return @{ Code = $LASTEXITCODE; Out = ($out -join "`n"); Lines = @([IO.File]::ReadAllLines($fixture, $enc)) }
}

try {
    Write-Host 'case 1: all correct (live fake-IPs) -> check passes, no backup'
    $good = @('# fake hosts', '127.0.0.1 localhost', '140.82.121.6 api.github.com',
              "$apiLive api.individual.githubcopilot.com", "$proxyLive proxy.individual.githubcopilot.com")
    $r = Invoke-Guard $good -Map $mapArg
    Assert-True ($r.Code -eq 0) 'exit 0 when all three are correct'
    Assert-True ($r.Out -match '\[OK\]') 'reports [OK] lines'
    Assert-True ($r.Out -match 'Copilot fake-IPs:') 'reports the resolved fake-IPs'
    Assert-True (-not (Test-Path (Join-Path $tmpDir 'hosts.bak-ghhosts-*'))) 'no backup written in check mode'
    Assert-True (($r.Lines -join "`n") -eq ($good -join "`n")) 'file unchanged in check mode'

    Write-Host 'case 2: tunnel rewrite -> check fails, apply fixes, backup written'
    $bad = @('# fake hosts', '127.0.0.1 localhost', '217.60.179.6 api.github.com',
             '217.60.179.6 api.individual.githubcopilot.com', '217.60.179.6 proxy.individual.githubcopilot.com',
             '217.60.179.6 chatgpt.com')
    $r = Invoke-Guard $bad -Map $mapArg
    Assert-True ($r.Code -eq 1) 'check-only exits 1 on a tunnel rewrite'
    Assert-True ($r.Out -match '\[WRONG\]') 'reports [WRONG] lines'
    $r = Invoke-Guard $bad -Apply -Map $mapArg
    Assert-True ($r.Code -eq 0) 'apply exits 0 after fix'
    Assert-True ((@($r.Lines | Where-Object { $_ -match 'api\.github\.com' }) -join ',') -match '140\.82\.121\.6') 'api.github.com -> 140.82.121.6'
    Assert-True ($r.Lines -contains "$apiLive api.individual.githubcopilot.com") "api copilot -> live $apiLive"
    Assert-True ($r.Lines -contains "$proxyLive proxy.individual.githubcopilot.com") "proxy copilot -> live $proxyLive"
    Assert-True ($r.Lines -contains '217.60.179.6 chatgpt.com') 'unrelated line untouched'
    $baks = @(Get-ChildItem -Path $tmpDir -Filter 'hosts.bak-ghhosts-*' -ErrorAction SilentlyContinue)
    Assert-True ($baks.Count -eq 1) 'exactly one timestamped backup written'
    Assert-True ($r.Out -match 'All three GitHub hosts entries are correct') 'reports success after fix'
    $r2 = Invoke-Guard $r.Lines -Map $mapArg
    Assert-True ($r2.Code -eq 0) 're-check after apply passes'

    Write-Host 'case 3: missing entry -> appended on apply (live fake-IP)'
    $missing = @('140.82.121.6 api.github.com', "$apiLive api.individual.githubcopilot.com")
    $r = Invoke-Guard $missing -Apply -Map $mapArg
    Assert-True ($r.Code -eq 0) 'apply exits 0 when an entry is missing'
    Assert-True ($r.Lines -contains "$proxyLive proxy.individual.githubcopilot.com") 'missing copilot line appended with live fake-IP'

    Write-Host 'case 4: commented-out correct line does not hide a wrong active line'
    $commented = @('# 140.82.121.6 api.github.com', '217.60.179.6 api.github.com',
                   "$apiLive api.individual.githubcopilot.com", "$proxyLive proxy.individual.githubcopilot.com")
    $r = Invoke-Guard $commented -Apply -Map $mapArg
    Assert-True ($r.Code -eq 0) 'apply exits 0'
    Assert-True ($r.Lines -contains '140.82.121.6 api.github.com') 'active line fixed, comment untouched'

    Write-Host 'case 5: tunnel reallocated -> old fake-IP is [STALE], apply moves to the new one'
    $movedMap = "api.individual.githubcopilot.com=$apiLive,proxy.individual.githubcopilot.com=198.18.9.7"
    $r = Invoke-Guard $good -Map $movedMap
    Assert-True ($r.Code -eq 1) 'check-only exits 1 when a fake-IP moved'
    Assert-True ($r.Out -match '\[STALE\]') 'reports [STALE] for the moved host'
    $r = Invoke-Guard $good -Apply -Map $movedMap
    Assert-True ($r.Code -eq 0) 'apply exits 0'
    Assert-True ($r.Lines -contains '198.18.9.7 proxy.individual.githubcopilot.com') 'proxy moved to the new live fake-IP'
    Assert-True ($r.Lines -contains "$apiLive api.individual.githubcopilot.com") 'api copilot unchanged (same fake-IP)'

    Write-Host 'case 6: copilot host at the real GitHub address -> [WRONG], apply fixes it'
    $realAddr = @('140.82.121.6 api.github.com', '140.82.121.6 api.individual.githubcopilot.com',
                  "$proxyLive proxy.individual.githubcopilot.com")
    $r = Invoke-Guard $realAddr -Map $mapArg
    Assert-True ($r.Code -eq 1) 'check-only exits 1'
    Assert-True ($r.Out -match '\[WRONG\]') 'reports [WRONG] (real address is not a fake-IP)'
    $r = Invoke-Guard $realAddr -Apply -Map $mapArg
    Assert-True ($r.Code -eq 0) 'apply exits 0'
    Assert-True ($r.Lines -contains "$apiLive api.individual.githubcopilot.com") 'moved off the real address to the live fake-IP'

    Write-Host 'case 7: bad override (real address) -> refused, nothing written'
    $badMap = "api.individual.githubcopilot.com=140.82.121.6,proxy.individual.githubcopilot.com=$proxyLive"
    $r = Invoke-Guard $good -Map $badMap
    Assert-True ($r.Code -eq 1) 'exit 1 on a non-fake override'
    Assert-True ($r.Out -match 'refusing|not a fake-IP|FAIL') 'reports the refusal'
    Assert-True (($r.Lines -join "`n") -eq ($good -join "`n")) 'file unchanged'

    Write-Host ''
    Write-Host 'test-github-hosts.ps1: ALL PASS' -ForegroundColor Green
    exit 0
} finally {
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
