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
param(
    # Test/CI hook: skip the warning popup (non-interactive runners have no
    # desktop; the popup would block the run). Default keeps the popup.
    [switch]$NoPopup
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$script = Join-Path $root 'scripts\fix-github-hosts.ps1'
if (-not (Test-Path -LiteralPath $script)) { throw "hosts script not found: $script" }

$logDir = Join-Path $env:LOCALAPPDATA 'MuMuManager-CLI-Menu'
New-Item -ItemType Directory -Path $logDir -Force | Out-Null
$logFile = Join-Path $logDir 'github-hosts-check.log'
$stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'

$out = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script 2>&1 | ForEach-Object { "$_" })
$code = $LASTEXITCODE
if ($code -eq 0) {
    Add-Content -LiteralPath $logFile -Value ("{0} OK - all three GitHub hosts entries correct" -f $stamp) -Encoding UTF8
    exit 0
}

Add-Content -LiteralPath $logFile -Value ("{0} FAIL exit={1}" -f $stamp, $code) -Encoding UTF8
foreach ($l in $out) { Add-Content -LiteralPath $logFile -Value ("  {0}" -f $l) -Encoding UTF8 }

if (-not $NoPopup) {
    Add-Type -AssemblyName System.Windows.Forms
    $msg = @(
        'A GitHub hosts entry is wrong. gh and Copilot may fail.',
        '',
        'Fix (in an administrator PowerShell):',
        'powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\fix-github-hosts.ps1 -Apply',
        '',
        ('Details: {0}' -f $logFile)
    ) -join "`r`n"
    [void][System.Windows.Forms.MessageBox]::Show($msg, 'MuMuManager-CLI-Menu: hosts check', 'OK', 'Warning')
}
exit 1
