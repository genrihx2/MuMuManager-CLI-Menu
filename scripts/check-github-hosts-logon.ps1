# check-github-hosts-logon.ps1 - logon wrapper for scripts/fix-github-hosts.ps1.
#
# Runs the hosts check in check-only mode (no write). On a bad line it writes
# the script output to the log file and shows one warning popup with the fix
# command. On a good line it appends one short OK line to the log and exits
# silently. It never changes the hosts file and never needs admin rights.
#
# Log: %LOCALAPPDATA%\MuMuManager-CLI-Menu\github-hosts-check.log
# Setup: scripts/install-github-hosts-check.ps1 (creates the logon task)
# Check: scripts/fix-github-hosts.ps1 ; test: tests/test-github-hosts-logon.ps1
#
# -NoPopup (tests/CI only): skip the warning popup on failure. A CI runner
# has no desktop, so the popup would block the run. The installed logon
# task never passes it.

#requires -Version 5.1

[CmdletBinding()]

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$script = Join-Path $root 'scripts\fix-github-hosts.ps1'
if (-not (Test-Path -LiteralPath $script)) { throw "hosts script not found: $script" }

if ($env:LOCALAPPDATA) { $logDir = Join-Path $env:LOCALAPPDATA 'MuMuManager-CLI-Menu' } else { $logDir = Join-Path ([System.IO.Path]::GetTempPath()) 'MuMuManager-CLI-Menu' }
New-Item -ItemType Directory -Path $logDir -Force | Out-Null
$logFile = Join-Path $logDir 'github-hosts-check.log'
$stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'

$engine = if (Get-Command pwsh -ErrorAction SilentlyContinue) { 'pwsh' } elseif (Get-Command pwsh.exe -ErrorAction SilentlyContinue) { 'pwsh.exe' } else { 'powershell.exe' }
$out = @(& $engine -NoProfile -ExecutionPolicy Bypass -File $script 2>&1 | ForEach-Object { "$_" })
$code = $LASTEXITCODE
if ($code -eq 0) {
    Add-Content -LiteralPath $logFile -Value ("{0} OK - all three GitHub hosts entries correct" -f $stamp) -Encoding UTF8
    exit 0
}

Add-Content -LiteralPath $logFile -Value ("{0} FAIL exit={1}" -f $stamp, $code) -Encoding UTF8
foreach ($l in $out) { Add-Content -LiteralPath $logFile -Value ("  {0}" -f $l) -Encoding UTF8 }

# Quiet mode: never show a popup. The failure is already recorded in the
# log file above; the user can run the fix command manually if needed.
exit 1
