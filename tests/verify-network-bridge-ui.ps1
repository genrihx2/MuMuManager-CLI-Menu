#requires -Version 5.1
<#
    Automated check for the network bridge UI.

    Opens the device settings window for one or more instances, reads the
    bridge toggle and the selected adapter from each window, and compares them
    with the same instance's customer_config.json. Exits 0 when every checked
    instance matches and 1 otherwise.

    Run from the repository root:
        pwsh -NoProfile -STA -File tests/verify-network-bridge-ui.ps1 -Index 1
        pwsh -NoProfile -STA -File tests/verify-network-bridge-ui.ps1 -All
        pwsh -NoProfile -STA -File tests/verify-network-bridge-ui.ps1 -Instances 1,2
#>
param(
    [string]$Index = '1',
    [switch]$All,
    [string]$Instances = '',
    [string]$MuMuRoot = 'C:\Program Files\Netease\MuMuPlayer'
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$uiPath = Join-Path $repoRoot 'mumu-ui.ps1'
if (-not (Test-Path -LiteralPath $uiPath)) { throw "mumu-ui.ps1 not found" }

Add-Type @'
using System;
using System.Runtime.InteropServices;
public class WinFind {
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
}
'@

function Get-InstanceIndices {
    if ($All) {
        $found = @()
        $vms = Join-Path $MuMuRoot 'vms'
        foreach ($dir in (Get-ChildItem -LiteralPath $vms -Directory -ErrorAction SilentlyContinue)) {
            if ($dir.Name -match '-(\d+)$') { $found += $Matches[1] }
        }
        return ($found | Sort-Object -Unique)
    }
    if ($Instances) {
        return ($Instances -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    }
    return @($Index)
}

function Test-OneInstance {
    param([string]$InstanceIndex)

    $env:MUMU_OPEN_SETTINGS_INDEX = $InstanceIndex
    $env:MUMU_OPEN_SETTINGS_NAME = "Instance $InstanceIndex"
    $env:MUMU_OPEN_SETTINGS_FOCUS_KEY = 'net_bridge.enabled'

    $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-STA', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $uiPath) -PassThru -WindowStyle Normal

    $result = [ordered]@{
        Index    = $InstanceIndex
        UiOpened = $null
        CfgOpened= $null
        UiCard   = ''
        CfgCard  = ''
        Ok       = $false
        Error    = ''
    }

    try {
        $hwnd = [IntPtr]::Zero
        for ($i = 0; $i -lt 60; $i++) {
            Start-Sleep -Milliseconds 500
            $cb = {
                param($h, $l)
                if (-not [WinFind]::IsWindowVisible($h)) { return $true }
                $procId = 0
                [WinFind]::GetWindowThreadProcessId($h, [ref]$procId) | Out-Null
                if ($procId -ne $proc.Id) { return $true }
                $r = New-Object WinFind+RECT
                [WinFind]::GetWindowRect($h, [ref]$r) | Out-Null
                $w = $r.Right - $r.Left
                $hei = $r.Bottom - $r.Top
                if ($w -ge 900 -and $hei -ge 600) {
                    $script:hwnd = $h
                    return $false
                }
                return $true
            }
            $script:hwnd = [IntPtr]::Zero
            [WinFind]::EnumWindows($cb, [IntPtr]::Zero) | Out-Null
            $hwnd = $script:hwnd
            if ($hwnd -ne [IntPtr]::Zero) { break }
        }
        if ($hwnd -eq [IntPtr]::Zero) { throw 'settings window did not appear' }

        Add-Type -AssemblyName UIAutomationClient
        Add-Type -AssemblyName UIAutomationTypes
        $rootEl = [System.Windows.Automation.AutomationElement]::FromHandle($hwnd)
        $scope = [System.Windows.Automation.TreeScope]::Descendants

        $toggleCond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::AutomationIdProperty, 'net_bridge.enabled')
        $toggleEl = $rootEl.FindFirst($scope, $toggleCond)
        if (-not $toggleEl) { throw 'bridge toggle control was not found in the settings window' }
        $togglePattern = $toggleEl.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern)
        $result.UiOpened = ($togglePattern.Current.ToggleState -eq [System.Windows.Automation.ToggleState]::On)

        $cardCond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::AutomationIdProperty, 'net_bridge_card')
        $cardEl = $rootEl.FindFirst($scope, $cardCond)
        if (-not $cardEl) { throw 'bridge adapter control was not found in the settings window' }
        $uiCard = ''
        $selPattern = $null
        try { $selPattern = $cardEl.GetCurrentPattern([System.Windows.Automation.SelectionPattern]::Pattern) } catch { Write-Host ("selection pattern unavailable: " + $_.Exception.Message) }
        if ($selPattern) {
            $sel = @($selPattern.Current.GetSelection())
            if ($sel.Count -gt 0) {
                $raw = [string]$sel[0].Current.Name
                if ($raw -match 'Value\s*=\s*(.*?)(?:;|$)') { $uiCard = $Matches[1].Trim() } else { $uiCard = $raw }
            }
        }
        if (-not $uiCard) {
            $valuePattern = $null
            try { $valuePattern = $cardEl.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern) } catch { Write-Host ("value pattern unavailable: " + $_.Exception.Message) }
            if ($valuePattern) { $uiCard = [string]$valuePattern.Current.Value }
        }
        $result.UiCard = $uiCard

        $vms = Join-Path $MuMuRoot 'vms'
        $instanceDir = Get-ChildItem -LiteralPath $vms -Directory | Where-Object { $_.Name -match ('-' + [regex]::Escape($InstanceIndex) + '$') } | Select-Object -First 1
        if (-not $instanceDir) { throw "instance folder for index $InstanceIndex was not found" }
        $cfgPath = Join-Path $instanceDir.FullName 'configs\customer_config.json'
        if (-not (Test-Path -LiteralPath $cfgPath)) { throw "customer_config.json was not found for instance $InstanceIndex" }
        $cfg = [System.IO.File]::ReadAllText($cfgPath, (New-Object System.Text.UTF8Encoding($false))) | ConvertFrom-Json
        $result.CfgOpened = ([string]$cfg.customer.network_bridge_opened -eq 'true')
        $result.CfgCard = [string]$cfg.customer.network_current_bridge_card

        if ($result.UiOpened -ne $result.CfgOpened) { throw "bridge toggle mismatch: UI=$($result.UiOpened), config=$($result.CfgOpened)" }
        if ($result.UiCard -ne $result.CfgCard) { throw "bridge adapter mismatch: UI='$($result.UiCard)', config='$($result.CfgCard)'" }

        $result.Ok = $true
    }
    catch {
        $result.Error = $_.Exception.Message
    }
    finally {
        if ($proc -and -not $proc.HasExited) {
            try { $proc.Kill() } catch { Write-Host ("process kill failed: " + $_.Exception.Message) }
        }
        Remove-Item Env:\MUMU_OPEN_SETTINGS_INDEX -ErrorAction SilentlyContinue
        Remove-Item Env:\MUMU_OPEN_SETTINGS_NAME -ErrorAction SilentlyContinue
        Remove-Item Env:\MUMU_OPEN_SETTINGS_FOCUS_KEY -ErrorAction SilentlyContinue
    }

    return $result
}

$indices = Get-InstanceIndices
$results = @()
foreach ($idx in $indices) {
    Write-Host ("Checking instance $idx...")
    $results += (Test-OneInstance -InstanceIndex $idx)
}

Write-Host ''
Write-Host 'Instance | Toggle UI | Toggle config | Adapter match | Result'
Write-Host '-------- | --------- | ------------- | ------------- | ------'
$allOk = $true
foreach ($r in $results) {
    $adapterMatch = if ($r.UiCard -eq $r.CfgCard) { 'yes' } else { 'no' }
    $status = if ($r.Ok) { 'OK' } else { 'FAIL' }
    if (-not $r.Ok) { $allOk = $false }
    Write-Host ("{0} | {1} | {2} | {3} | {4}" -f $r.Index, $r.UiOpened, $r.CfgOpened, $adapterMatch, $status)
    if ($r.Error) { Write-Host ("  reason: " + $r.Error) }
}

if ($allOk) {
    Write-Host ''
    Write-Host 'OK: all checked instances match config'
    exit 0
}
Write-Host ''
Write-Host 'FAIL: one or more instances do not match config'
exit 1
