# fix-github-hosts.ps1 - keep the three GitHub hosts entries correct.
#
# Why: on this machine a tunnel tool rewrites the hosts file with its own
# address (217.60.179.6). That address accepts a connection but never finishes
# the TLS handshake, so api.github.com times out and gh / Copilot break, while
# github.com (a different, real address) keeps working. The three entries
# below are the known-good mapping:
#
#   140.82.121.6  api.github.com
#   198.18.4.96   api.individual.githubcopilot.com
#   198.18.4.96   proxy.individual.githubcopilot.com
#
# api.github.com must NOT go through the tunnel address, and the two Copilot
# hosts must NOT point at 140.82.121.6: that server presents a *.github.com
# certificate, so the Copilot name check fails.
#
# What it does:
#   - reads the hosts file and reports each of the three names (OK / WRONG)
#   - with -Apply: fixes the wrong lines, writes a timestamped backup first
#     (hosts.bak-ghhosts-<stamp> next to the hosts file) and flushes DNS
#   - without -Apply (default): check only, no write, exit 0 if all three are
#     correct, exit 1 if any line is wrong or missing
#   -Apply needs administrator rights; a plain run only reads.
#
# -HostsPath exists for tests (a fixture copy in TEMP). It never changes the
# default target. Test: tests/test-github-hosts.ps1
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\fix-github-hosts.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\fix-github-hosts.ps1 -Apply

#requires -Version 5.1

[CmdletBinding()]
param(
    [switch]$Apply,
    [string]$HostsPath = ''
)

$ErrorActionPreference = 'Stop'

if (-not $HostsPath) {
    $HostsPath = Join-Path $env:WINDIR 'System32\drivers\etc\hosts'
}

# The contract: host name -> required address.
$want = [ordered]@{
    'api.github.com'                       = '140.82.121.6'
    'api.individual.githubcopilot.com'     = '198.18.4.96'
    'proxy.individual.githubcopilot.com'   = '198.18.4.96'
}

function Get-HostsEntry {
    param([string[]]$Lines, [string]$Name)
    # Active (uncommented) lines only. A line may carry several names; the
    # first token is the address, the rest are names, '#' starts a comment.
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        $t = $Lines[$i].Trim()
        if (-not $t -or $t.StartsWith('#')) { continue }
        $hash = $t.IndexOf('#')
        if ($hash -ge 0) { $t = $t.Substring(0, $hash).Trim() }
        if (-not $t) { continue }
        $parts = @($t -split '\s+' | Where-Object { $_ })
        if ($parts.Count -lt 2) { continue }
        if ($parts[1..($parts.Count - 1)] -contains $Name) {
            return [PSCustomObject]@{ Index = $i; Address = $parts[0]; Line = $Lines[$i] }
        }
    }
    return $null
}

if (-not (Test-Path -LiteralPath $HostsPath)) {
    Write-Host ("FAIL hosts file not found: {0}" -f $HostsPath) -ForegroundColor Red
    exit 1
}

$lines = @(Get-Content -LiteralPath $HostsPath)
Write-Host ("Hosts file: {0}" -f $HostsPath)

$problems = @()
foreach ($name in $want.Keys) {
    $e = Get-HostsEntry -Lines $lines -Name $name
    if ($null -eq $e) {
        Write-Host ("  [MISSING] {0}  (want {1})" -f $name, $want[$name]) -ForegroundColor Red
        $problems += $name
    } elseif ($e.Address -eq $want[$name]) {
        Write-Host ("  [OK]      {0} -> {1} (line {2})" -f $name, $e.Address, ($e.Index + 1))
    } else {
        Write-Host ("  [WRONG]   {0} -> {1} (line {2}, want {3})" -f $name, $e.Address, ($e.Index + 1), $want[$name]) -ForegroundColor Red
        $problems += $name
    }
}

if ($problems.Count -eq 0) {
    Write-Host 'All three GitHub hosts entries are correct.' -ForegroundColor Green
    exit 0
}

if (-not $Apply) {
    Write-Host ("Check only (no change). Run with -Apply as administrator to fix: {0}" -f ($problems -join ', ')) -ForegroundColor Yellow
    exit 1
}

# Administrator rights are only needed for the real hosts file. A -HostsPath
# fixture (tests) is a user-owned TEMP file and needs none.
$isRealHosts = ($HostsPath -eq (Join-Path $env:WINDIR 'System32\drivers\etc\hosts'))
if ($isRealHosts) {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Host 'FAIL -Apply needs administrator rights. Open PowerShell as administrator and run again.' -ForegroundColor Red
        exit 1
    }
}
# Fix in memory: rewrite the address token of each wrong line, append a
# missing name as its own line. Everything else stays byte-identical in text.
$newLines = @($lines)
foreach ($name in $problems) {
    $e = Get-HostsEntry -Lines $newLines -Name $name
    if ($null -eq $e) {
        $newLines += ('{0} {1}' -f $want[$name], $name)
        Write-Host ("  appended: {0} {1}" -f $want[$name], $name)
    } else {
        $newLines[$e.Index] = $newLines[$e.Index] -replace '^\s*\S+', $want[$name]
        Write-Host ("  fixed line {0}: {1}" -f ($e.Index + 1), $newLines[$e.Index].Trim())
    }
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backup = '{0}.bak-ghhosts-{1}' -f $HostsPath, $stamp
Copy-Item -LiteralPath $HostsPath -Destination $backup -Force
Write-Host ("Backup: {0}" -f $backup)

$tmp = '{0}.ghhosts-tmp' -f $HostsPath
[IO.File]::WriteAllLines($tmp, $newLines, [Text.Encoding]::GetEncoding(1251))
Copy-Item -LiteralPath $tmp -Destination $HostsPath -Force
Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
Write-Host 'Hosts file updated.'

# Re-read and prove the contract now holds before reporting success.
$check = @(Get-Content -LiteralPath $HostsPath)
$still = @()
foreach ($name in $want.Keys) {
    $e = Get-HostsEntry -Lines $check -Name $name
    if ($null -eq $e -or $e.Address -ne $want[$name]) { $still += $name }
}
if ($still.Count -gt 0) {
    Write-Host ("FAIL still wrong after fix: {0}. Backup: {1}" -f ($still -join ', '), $backup) -ForegroundColor Red
    exit 1
}
Write-Host 'All three GitHub hosts entries are correct.' -ForegroundColor Green

if ($isRealHosts) {
    ipconfig /flushdns | Out-Null
    Write-Host 'DNS cache flushed.'
}
exit 0
