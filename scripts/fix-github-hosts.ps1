# fix-github-hosts.ps1 - keep the three GitHub hosts entries correct.
#
# Why: on this machine a tunnel tool rewrites the hosts file with its own
# address (217.60.179.6). That address accepts a connection but never finishes
# the TLS handshake, so api.github.com times out and gh / Copilot break, while
# github.com (a different, real address) keeps working. Two of the three
# entries are fixed values:
#
#   140.82.121.6  api.github.com            (real address, never the tunnel)
#   <resolved>    api.individual.githubcopilot.com
#   <resolved>    proxy.individual.githubcopilot.com
#
# The two Copilot addresses are tunnel fake-IPs (198.18.0.0/15). The tunnel
# can reallocate them, so they are resolved at run time from the tunnel DNS
# (8.8.8.8 / 1.1.1.1, which this machine's tunnel intercepts and answers
# with fake-IPs) instead of being hard-coded. The system resolver is NOT
# used: it follows the public CNAME chain and returns real GitHub addresses
# (140.82.x.x / 20.199.x.x), which are wrong for the hosts entries. Today
# the tunnel answers 198.18.4.96 / 198.18.4.101. Copilot hosts must NOT
# point at 140.82.121.6: that server presents a *.github.com certificate, so
# the Copilot name check fails.
#
# Safety rule: a resolved value is trusted only if it is a fake-IP inside
# 198.18.0.0/15. Anything else (real address, tunnel address, resolution
# failure) is refused - the script reports the problem and changes nothing.
#
# What it does:
#   - resolves the two Copilot fake-IPs live, then reads the hosts file and
#     reports each of the three names (OK / WRONG)
#   - with -Apply: fixes the wrong lines, writes a timestamped backup first
#     (hosts.bak-ghhosts-<stamp> next to the hosts file) and flushes DNS
#   - without -Apply (default): check only, no write, exit 0 if all three are
#     correct, exit 1 if any line is wrong or missing
#   -Apply needs administrator rights; a plain run only reads.
#
# -HostsPath exists for tests (a fixture copy in TEMP). It never changes the
# default target. -FakeIpMap exists for tests (name=ip pairs): pass the two
# Copilot names with fixture addresses to avoid live DNS. Test:
# tests/test-github-hosts.ps1
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\fix-github-hosts.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\fix-github-hosts.ps1 -Apply

#requires -Version 5.1

[CmdletBinding()]
param(
    [switch]$Apply,
    [string]$HostsPath = '',
    # Test hook: 'name=ip,name=ip' overrides for the two Copilot fake-IPs.
    # Empty (default) = resolve both live from the tunnel DNS.
    [string]$FakeIpMap = ''
)

$ErrorActionPreference = 'Stop'

if (-not $HostsPath) {
    $HostsPath = Join-Path $env:WINDIR 'System32\drivers\etc\hosts'
}

# The contract: api.github.com is fixed; the two Copilot hosts are resolved
# live (tunnel fake-IPs can be reallocated). $want is an ordered map built
# below once resolution succeeds.
$apiName = 'api.github.com'
$apiWant = '140.82.121.6'
$copilotNames = @('api.individual.githubcopilot.com', 'proxy.individual.githubcopilot.com')

function Test-FakeIp {
    param([string]$Ip)
    # Tunnel fake-IP range 198.18.0.0/15 (198.18.x.x .. 198.19.x.x).
    # Anything outside it is not a tunnel address and must be refused.
    if ($Ip -notmatch '^198\.(18|19)\.\d{1,3}\.\d{1,3}$') { return $false }
    foreach ($octet in ($Ip -split '\.' | Select-Object -Skip 2)) {
        $n = 0
        if (-not [int]::TryParse($octet, [ref]$n) -or $n -lt 0 -or $n -gt 255) { return $false }
    }
    return $true
}

function Resolve-FakeIp {
    param([string]$Name, [string]$Override)
    if ($Override) {
        if (-not (Test-FakeIp $Override)) {
            throw "override for $Name is not a fake-IP in 198.18.0.0/15: $Override"
        }
        return $Override
    }
    # Tunnel DNS servers (8.8.8.8 / 1.1.1.1): on this machine the tunnel
    # intercepts them and answers with the current fake-IP for the name.
    # -DnsOnly skips the hosts file and the DNS client cache. The public
    # resolver path is never used: it returns real addresses via CNAMEs.
    $servers = @('8.8.8.8', '1.1.1.1')
    $ans = @()
    $lastErr = $null
    foreach ($srv in $servers) {
        try {
            $ans = @(Resolve-DnsName $Name -Type A -Server $srv -DnsOnly -ErrorAction Stop |
                Where-Object { $_.Type -eq 'A' } |
                ForEach-Object { $_.IPAddress })
            if ($ans.Count -gt 0) { break }
        } catch { $lastErr = $_.Exception.Message }
    }
    if ($ans.Count -eq 0) {
        if ($lastErr) { throw "could not resolve $Name from the tunnel DNS: $lastErr" }
        throw "tunnel DNS gave no answer for $Name - refusing to trust it"
    }
    foreach ($ip in $ans) {
        if (Test-FakeIp $ip) { return $ip }
    }
    throw "tunnel DNS gave no fake-IP for $Name (got: $($ans -join ', ')) - refusing to trust it"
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

# Build the required-address map: api.github.com fixed, Copilot resolved live.
$overrides = @{}
if ($FakeIpMap) {
    foreach ($pair in ($FakeIpMap -split ',')) {
        $kv = $pair -split '=', 2
        if ($kv.Count -ne 2 -or -not $kv[0].Trim() -or -not $kv[1].Trim()) {
            Write-Host ("FAIL bad -FakeIpMap entry: {0} (want name=ip)" -f $pair) -ForegroundColor Red
            exit 1
        }
        $overrides[$kv[0].Trim()] = $kv[1].Trim()
    }
}
$want = [ordered]@{}
$want[$apiName] = $apiWant
try {
    foreach ($cn in $copilotNames) {
        $want[$cn] = Resolve-FakeIp -Name $cn -Override $overrides[$cn]
    }
} catch {
    Write-Host ("FAIL {0} - nothing checked, nothing changed." -f $_.Exception.Message) -ForegroundColor Red
    exit 1
}
Write-Host ("Copilot fake-IPs: {0}={1} {2}={3}" -f $copilotNames[0], $want[$copilotNames[0]], $copilotNames[1], $want[$copilotNames[1]])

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
    } elseif ($copilotNames -contains $name -and (Test-FakeIp $e.Address)) {
        # A different fake-IP than the live one: the tunnel reallocated, or
        # the two shared one address before. Still a working Copilot entry;
        # -Apply moves it to the live address, check-only only reports it.
        Write-Host ("  [STALE]   {0} -> {1} (line {2}, live is {3})" -f $name, $e.Address, ($e.Index + 1), $want[$name]) -ForegroundColor Yellow
        $problems += $name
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
$realHostsPath = if ($env:WINDIR) { Join-Path $env:WINDIR 'System32\drivers\etc\hosts' } else { $null }
$isRealHosts = ($null -ne $realHostsPath -and $HostsPath -eq $realHostsPath)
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
# A Copilot line counts as good if it now holds the live fake-IP - that is
# what -Apply just wrote; the check above already flagged anything else.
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
    if (Get-Command ipconfig -ErrorAction SilentlyContinue) {
        ipconfig /flushdns | Out-Null
        Write-Host 'DNS cache flushed.'
    } else {
        Write-Host 'DNS cache flush skipped (ipconfig not available).' -ForegroundColor DarkGray
    }
}
exit 0
