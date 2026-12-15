#requires -Version 5.1
<#
    Automated check for the network bridge UI.

    Opens the device settings window for one instance, reads the bridge toggle
    and the selected adapter from the window, and compares them with the same
    instance's customer_config.json. Exits 0 on a match and 1 otherwise.

    Run from the repository root:
        pwsh -NoProfile -STA -File tests/verify-network-bridge-ui.ps1 -Index 1
#>
param(
    [string]$Index = '1',
    [string]$MuMuRoot = 'C:\Program Files\Netease\MuMuPlayer'
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$uiPath = Join-Path $repoRoot 'mumu-ui.ps1'
if (-not (Test-Path -LiteralPath $uiPath)) { throw "mumu-ui.ps1 not found" }

$env:MUMU_OPEN_SETTINGS_INDEX = $Index
$env:MUMU_OPEN_SETTINGS_NAME = "Instance $Index"
$env:MUMU_OPEN_SETTINGS_FOCUS_KEY = 'net_bridge.enabled'

$proc = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-STA', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $uiPath) -PassThru -WindowStyle Normal

try {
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
    $uiOpened = ($togglePattern.Current.ToggleState -eq [System.Windows.Automation.ToggleState]::On)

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

    $vms = Join-Path $MuMuRoot 'vms'
    $instanceDir = Get-ChildItem -LiteralPath $vms -Directory | Where-Object { $_.Name -match ('-' + [regex]::Escape($Index) + '$') } | Select-Object -First 1
    if (-not $instanceDir) { throw "instance folder for index $Index was not found" }
    $cfgPath = Join-Path $instanceDir.FullName 'configs\customer_config.json'
    if (-not (Test-Path -LiteralPath $cfgPath)) { throw "customer_config.json was not found for instance $Index" }
    $cfg = [System.IO.File]::ReadAllText($cfgPath, (New-Object System.Text.UTF8Encoding($false))) | ConvertFrom-Json
    $cfgOpened = ([string]$cfg.customer.network_bridge_opened -eq 'true')
    $cfgCard = [string]$cfg.customer.network_current_bridge_card

    Write-Host ("UI toggle: {0}; config opened: {1}" -f $uiOpened, $cfgOpened)
    Write-Host ("UI adapter: {0}; config adapter: {1}" -f $uiCard, $cfgCard)

    if ($uiOpened -ne $cfgOpened) { throw "bridge toggle mismatch: UI=$uiOpened, config=$cfgOpened" }
    if ($uiCard -ne $cfgCard) { throw "bridge adapter mismatch: UI='$uiCard', config='$cfgCard'" }

    Write-Host 'OK: network bridge UI matches config'
    exit 0
}
catch {
    Write-Host ("FAIL: " + $_.Exception.Message)
    exit 1
}
finally {
    if ($proc -and -not $proc.HasExited) {
        try { $proc.Kill() } catch { Write-Host ("process kill failed: " + $_.Exception.Message) }
    }
    Remove-Item Env:\MUMU_OPEN_SETTINGS_INDEX -ErrorAction SilentlyContinue
    Remove-Item Env:\MUMU_OPEN_SETTINGS_NAME -ErrorAction SilentlyContinue
    Remove-Item Env:\MUMU_OPEN_SETTINGS_FOCUS_KEY -ErrorAction SilentlyContinue
}
