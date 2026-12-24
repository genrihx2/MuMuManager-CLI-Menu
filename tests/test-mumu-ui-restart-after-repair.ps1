#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

$ErrorActionPreference = 'Stop'

Describe 'mumu-ui.ps1 Invoke-RestartDevicesAfterRepair' {

    BeforeAll {
        $candidates = @()
        if ($PSScriptRoot) { $candidates += (Join-Path (Split-Path -Parent $PSScriptRoot) 'mumu-ui.ps1') }
        $candidates += (Join-Path (Get-Location).Path 'mumu-ui.ps1')

        $script:uiPath = $null
        foreach ($cand in $candidates) {
            if ($cand -and (Test-Path -LiteralPath $cand)) {
                $script:uiPath = (Resolve-Path -LiteralPath $cand).Path
                break
            }
        }
        if (-not $script:uiPath) { throw 'mumu-ui.ps1 not found' }

        $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:uiPath, [ref]$null, [ref]$errs)
        if ($errs -and $errs.Count) { throw "mumu-ui.ps1 has syntax errors: $($errs[0].Message)" }

        $fn = $ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Invoke-RestartDevicesAfterRepair'
        }, $true) | Select-Object -First 1
        if (-not $fn) { throw 'Invoke-RestartDevicesAfterRepair function not found in mumu-ui.ps1' }
        . ([scriptblock]::Create($fn.Extent.Text))

        $script:Logs = @()
        $script:Status = ''
        $script:LaunchFails = 0
        $script:RunningState = $true

        $script:Reset = {
            $script:Logs = @()
            $script:Status = ''
            $script:LaunchFails = 0
            $script:RunningState = $true
        }

        function Invoke-Mgr {
            param([string[]]$Arguments, [switch]$Quiet)
            if ($script:LaunchFails -gt 0) {
                $script:LaunchFails--
                return [pscustomobject]@{ Ok = $false; Text = '{"errcode":7}' }
            }
            return [pscustomobject]@{ Ok = $true; Text = '{"errcode":0}' }
        }

        function Test-InstanceRunning {
            param([string]$Index)
            return [bool]$script:RunningState
        }

        function Add-DeviceLog {
            param([string]$Text = '', [string]$Key = '', [object[]]$Arguments = @())
            $script:Logs += $(if ($Key) { "${Key}:$($Arguments -join ',')" } else { $Text })
        }

        function L {
            param([string]$Key)
            return $Key
        }

        function Set-Status {
            param([string]$Text = '')
            $script:Status = $Text
        }

        function Invoke-UiPump {
            param([int]$Milliseconds = 0)
        }

        function global:Start-Sleep {
            param([int]$Seconds = 0, [int]$Milliseconds = 0)
        }
    }

    AfterAll {
        Remove-Item function:Start-Sleep -ErrorAction SilentlyContinue
    }

    BeforeEach {
        & $script:Reset
    }

    It 'verifies both devices running on success' {
        $rows = @(
            [pscustomobject]@{ Index = '0'; Name = 'Dev0' },
            [pscustomobject]@{ Index = '1'; Name = 'Dev1' }
        )
        $script:RunningState = $true

        $r = Invoke-RestartDevicesAfterRepair -Rows $rows -TimeoutSec 0

        $r.OkCount | Should -Be 2
        $r.TotalCount | Should -Be 2
        ($script:Logs -join "`n") | Should -Match 'LogDeviceRunning'
    }

    It 'reports a timeout when a device never starts' {
        $rows = @([pscustomobject]@{ Index = '0'; Name = 'Dev0' })
        $script:RunningState = $false

        $r = Invoke-RestartDevicesAfterRepair -Rows $rows -TimeoutSec 0

        $r.OkCount | Should -Be 0
        ($script:Logs -join "`n") | Should -Match 'LogDeviceNotStarted'
    }

    It 'records a launch failure and does not poll that device' {
        $rows = @([pscustomobject]@{ Index = '0'; Name = 'Dev0' })
        $script:LaunchFails = 1
        $script:RunningState = $true

        $r = Invoke-RestartDevicesAfterRepair -Rows $rows -TimeoutSec 0

        $r.OkCount | Should -Be 0
        ($script:Logs -join "`n") | Should -Match 'LogRestartDeviceFailed'
    }
}
