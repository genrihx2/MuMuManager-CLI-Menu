# install-github-hosts-check.ps1 - create (or remove) the logon task that
# runs scripts/check-github-hosts-logon.ps1 at logon.
#
# Task: MuMuManager-GitHubHostsCheck
# Trigger: at logon of the current user, delay 30 seconds (the tunnel tool
# writes the hosts file at boot; the delay lets that write land first).
# Action: powershell.exe -WindowStyle Hidden -NoProfile -ExecutionPolicy
#         Bypass -File <repo>\scripts\check-github-hosts-logon.ps1
# Runs as the current user with an interactive token and limited rights.
# Registering a root task needs administrator rights on this machine (the
# service denies limited users), so run this installer from an elevated
# PowerShell. Only the FIX (-Apply) needs admin at run time; the check
# itself only reads.
#
# Implementation: Task Scheduler COM API (Schedule.Service). schtasks.exe
# is not used: on this machine /DELAY rejects every value format, and
# New-ScheduledTaskTrigger has no -Delay parameter in Windows PowerShell
# 5.1, while the COM trigger exposes Delay directly (PT30S).
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\install-github-hosts-check.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\install-github-hosts-check.ps1 -Remove
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\install-github-hosts-check.ps1 -RunNow
#
# Test: tests/test-github-hosts-logon.ps1

#requires -Version 5.1

[CmdletBinding()]
param(
    [switch]$Remove,
    [switch]$RunNow
)

$ErrorActionPreference = 'Stop'
$taskName = 'MuMuManager-GitHubHostsCheck'
$root = Split-Path -Parent $PSScriptRoot
$wrapper = Join-Path $root 'scripts\check-github-hosts-logon.ps1'
if (-not (Test-Path -LiteralPath $wrapper)) { throw "wrapper not found: $wrapper" }

$svc = New-Object -ComObject Schedule.Service
$svc.Connect()
$folder = $svc.GetFolder('\')

if ($RunNow) {
    try { $task = $folder.GetTask($taskName) }
    catch { throw "task not found: $taskName (install it first)" }
    $task.Run($null)
    Write-Host "Started task: $taskName"
    exit 0
}

if ($Remove) {
    try { $folder.DeleteTask($taskName, 0) }
    catch { throw "delete failed (exit $($_.Exception.HResult)): $($_.Exception.Message)" }
    Write-Host "Removed task: $taskName"
    exit 0
}

$def = $svc.NewTask(0)
$def.RegistrationInfo.Description = 'MuMuManager-CLI-Menu: check GitHub hosts entries at logon (check-only, see scripts/fix-github-hosts.ps1)'
$def.Settings.Enabled = $true
$def.Settings.Hidden = $false
$def.Settings.StartWhenAvailable = $true

$trigger = $def.Triggers.Create(9)  # TASK_TRIGGER_LOGON
$trigger.Enabled = $true
$trigger.Delay = 'PT30S'

$action = $def.Actions.Create(0)  # TASK_ACTION_EXEC
$action.Path = 'powershell.exe'
$action.Arguments = '-WindowStyle Hidden -NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $wrapper

try {
    # 6 = TASK_CREATE_OR_UPDATE, 3 = TASK_LOGON_INTERACTIVE_TOKEN
    $reg = $folder.RegisterTaskDefinition($taskName, $def, 6, $null, $null, 3, $null)
} catch {
    throw ("register failed ({0}): {1} -- run from an elevated PowerShell" -f $_.Exception.HResult, $_.Exception.Message)
}
Write-Host "Installed logon task: $($reg.Path)"
Write-Host "  action : powershell.exe -WindowStyle Hidden -NoProfile -ExecutionPolicy Bypass -File `"$wrapper`""
Write-Host '  trigger: at logon, delay 30 seconds (PT30S), interactive token, limited rights'
Write-Host '  run now: powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-github-hosts-check.ps1 -RunNow'
Write-Host '  remove : powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-github-hosts-check.ps1 -Remove'
exit 0
