# Fixture tests for the logon hosts check:
#   scripts/check-github-hosts-logon.ps1        (wrapper: log + popup path)
#   scripts/install-github-hosts-check.ps1      (schtasks installer)
#
# Oracle: the wrapper exits 0 and writes one OK line when the hosts check
# passes; it exits 1, writes FAIL + details, and tries to show a popup when
# the check fails. The installer source must create the ONLOGON task with a
# 30s delay and limited rights, and must not touch the real task list here
# (source assertions only; the real /Create runs in the manual step).
#
# The wrapper is run against a STUB fix-github-hosts.ps1 in a TEMP repo copy
# (exit code 0 or 1), with LOCALAPPDATA pointed at a TEMP dir. The popup is
# never shown in tests: both cases pass -NoPopup (a CI runner has no
# desktop, so a MessageBox would block the run).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-github-hosts-logon.ps1
# Exit 0 = pass, 1 = fail.

#requires -Version 5.1

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$wrapper = Join-Path $root 'scripts\check-github-hosts-logon.ps1'
$installer = Join-Path $root 'scripts\install-github-hosts-check.ps1'
foreach ($p in @($wrapper, $installer)) {
    if (-not (Test-Path -LiteralPath $p)) { throw "script not found: $p" }
}

# Engine for child runs: the engine that runs THIS test. Under Windows
# PowerShell 5.1 that is powershell.exe; under pwsh it is pwsh (still the
# 5.1-compatible wrapper, #requires -Version 5.1). CI runs both engines.
if (Test-Path -LiteralPath (Join-Path $PSHOME 'pwsh') -PathType Leaf) { $engineExe = Join-Path $PSHOME 'pwsh' }
elseif (Test-Path -LiteralPath (Join-Path $PSHOME 'pwsh.exe') -PathType Leaf) { $engineExe = Join-Path $PSHOME 'pwsh.exe' }
elseif (Test-Path -LiteralPath (Join-Path $PSHOME 'powershell.exe') -PathType Leaf) { $engineExe = Join-Path $PSHOME 'powershell.exe' }
else { $engineExe = 'pwsh' }

$tmp = Join-Path $env:TEMP ('ghhostlogon-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
$enc = [Text.UTF8Encoding]::new($false)

function Assert-True([bool]$Cond, [string]$Msg) {
    if (-not $Cond) { throw "ASSERT FAILED: $Msg" }
    Write-Host "  [OK] $Msg"
}

function New-StubRepo([int]$StubExit) {
    $repo = Join-Path $tmp ('repo' + $StubExit)
    New-Item -ItemType Directory -Path (Join-Path $repo 'scripts') -Force | Out-Null
    Copy-Item -LiteralPath $wrapper -Destination (Join-Path $repo 'scripts\check-github-hosts-logon.ps1') -Force
    $stub = @(
        '# Stub hosts check for tests. Exit code set by the fixture.',
        "Write-Host '  [WRONG]   api.github.com -> 217.60.179.6 (want 140.82.121.6)'",
        "exit $StubExit"
    ) -join "`n"
    [IO.File]::WriteAllText((Join-Path $repo 'scripts\fix-github-hosts.ps1'), $stub, $enc)
    return $repo
}

function Invoke-Wrapper([string]$Repo, [string]$LocalAppData) {
    $prevLocal = $env:LOCALAPPDATA
    $prevAppData = $env:APPDATA
    try {
        $env:LOCALAPPDATA = $LocalAppData
        $env:APPDATA = $LocalAppData
        $wrap = Join-Path $Repo 'scripts\check-github-hosts-logon.ps1'
        $out = @(& $engineExe -NoProfile -ExecutionPolicy Bypass -File $wrap 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
    } finally {
        $env:LOCALAPPDATA = $prevLocal
        $env:APPDATA = $prevAppData
    }
    $log = Join-Path $LocalAppData 'MuMuManager-CLI-Menu\github-hosts-check.log'
    $logText = ''
    if (Test-Path -LiteralPath $log) { $logText = [IO.File]::ReadAllText($log, $enc) }
    return @{ Code = $code; Out = ($out -join "`n"); Log = $logText; LogPath = $log }
}

try {
    Write-Host 'case 1: good hosts -> exit 0, one OK log line, no popup text'
    $repoOk = New-StubRepo 0
    $localOk = Join-Path $tmp 'local-ok'
    New-Item -ItemType Directory -Path $localOk -Force | Out-Null
    $r = Invoke-Wrapper $repoOk $localOk
    Assert-True ($r.Code -eq 0) 'wrapper exits 0 when the check passes'
    Assert-True ($r.Log -match 'OK - all three GitHub hosts entries correct') 'OK line written to the log'
    Assert-True ($r.Out -notmatch 'fix-github-hosts\.ps1 -Apply') 'no fix hint printed on success'

    Write-Host 'case 2: bad hosts -> exit 1, FAIL + detail lines in log'
    # The wrapper pass is -NoPopup, so it cannot hang on a desktop popup.
    # It still runs in a job with a timeout: a hung child fails fast
    # instead of hanging the suite.
    $repoBad = New-StubRepo 1
    $localBad = Join-Path $tmp 'local-bad'
    New-Item -ItemType Directory -Path $localBad -Force | Out-Null
    $job = Start-Job -ScriptBlock {
        param($Repo, $LocalAppData, $Wrap, $Exe)
        $env:LOCALAPPDATA = $LocalAppData
        $env:APPDATA = $LocalAppData
        $out = @(& $Exe -NoProfile -ExecutionPolicy Bypass -File $Wrap 2>&1 | ForEach-Object { "$_" })
        @{ Code = $LASTEXITCODE; Out = ($out -join "`n") }
    } -ArgumentList $repoBad, $localBad, (Join-Path $repoBad 'scripts\check-github-hosts-logon.ps1'), $engineExe
    $done = Wait-Job $job -Timeout 30
    if ($null -eq $done) {
        Stop-Job $job -ErrorAction SilentlyContinue
        throw 'ASSERT FAILED: wrapper hung on the failure popup (30s timeout)'
    }
    $res = Receive-Job $job
    Remove-Job $job -Force -ErrorAction SilentlyContinue
    Assert-True ($res.Code -eq 1) 'wrapper exits 1 when the check fails'
    $logBad = Join-Path $localBad 'MuMuManager-CLI-Menu\github-hosts-check.log'
    Assert-True (Test-Path -LiteralPath $logBad) 'log file written on failure'
    $logText = [IO.File]::ReadAllText($logBad, $enc)
    Assert-True ($logText -match 'FAIL exit=1') 'FAIL line with exit code in log'
    Assert-True ($logText -match '\[WRONG\]') 'checker detail lines in log'

    Write-Host 'case 3: installer source creates the right logon task'
    $src = [IO.File]::ReadAllText($installer, $enc)
    Assert-True ($src -match 'MuMuManager-GitHubHostsCheck') 'task name present'
    Assert-True ($src -match 'Triggers\.Create\(9\)') 'logon trigger (COM type 9)'
    Assert-True ($src -match "Delay = 'PT30S'") '30 second delay (PT30S)'
    Assert-True ($src -match 'RegisterTaskDefinition') 'registers via Schedule.Service COM'
    Assert-True ($src -match 'check-github-hosts-logon\.ps1') 'action points at the wrapper'
    Assert-True ($src -match 'DeleteTask') 'remove path present'
    Assert-True ($src -match '\.Run\(\$null\)') 'run-now path present'
    Assert-True ($src -notmatch 'schtasks\.exe /Create') 'no schtasks.exe /Create (DELAY is broken there)'
    Assert-True ($src -notmatch 'AccessDenied|RunAs|SYSTEM') 'no admin/SYSTEM escalation in the task'

    Write-Host 'case 4: wrapper is quiet (no popup)'
    $wrapSrc = [IO.File]::ReadAllText($wrapper, $enc)
    Assert-True ($wrapSrc -notmatch 'MessageBox') 'no popup in wrapper'
    Assert-True ($wrapSrc -notmatch '\[switch\]\$NoPopup') 'no -NoPopup hook'

    Write-Host ''
    Write-Host 'test-github-hosts-logon.ps1: ALL PASS' -ForegroundColor Green
    exit 0
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
