#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

<#
    Pester tests for the repair flow in mumu-ui.ps1 (RepairButton and
    RepairAllButton).

    The production functions Invoke-RepairInstance and
    Invoke-RepairBrokenInstances are pulled out of mumu-ui.ps1 with the AST
    parser, so these tests run the real code. No window is opened: the manager
    and the UI helpers are replaced by in-memory stubs.

    The fake manager models the real failure that caused the regression:
    MuMu refuses to delete a running player (errcode -103) and keeps it in the
    list. So a repair that calls delete without shutting the instance down
    first fails these tests.

    Run this file alone from the repo root:
      pwsh -NoProfile -STA -Command "Invoke-Pester -Path './tests/test-mumu-ui-repair.ps1' -Output Normal"
#>
$ErrorActionPreference = 'Stop'

Describe 'mumu-ui.ps1 repair handlers' {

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

        $script:source = @{}
        foreach ($name in @('Invoke-UiPump', 'Invoke-RepairInstance', 'Invoke-RepairBrokenInstances', 'Invoke-ProbeStoppedDevices')) {
            $fn = $ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
            }, $true) | Select-Object -First 1
            if (-not $fn) { throw "$name function not found in mumu-ui.ps1" }
            $script:source[$name] = $fn.Extent.Text
            . ([scriptblock]::Create($fn.Extent.Text))
        }

        # The click handler bodies, for the wiring checks.
        $script:handlers = @{}
        foreach ($name in @('RepairButton', 'RepairAllButton', 'RepairHelperButton')) {
            $call = $ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
                $node.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
                $node.Member.Value -eq 'Add_Click' -and
                $node.Expression.Extent.Text -eq ('$ui.' + $name)
            }, $true) | Select-Object -First 1
            if (-not $call -or -not $call.Arguments -or $call.Arguments.Count -lt 1) {
                throw "Add_Click handler for $name not found in mumu-ui.ps1"
            }
            $script:handlers[$name] = $call.Arguments[0].ScriptBlock.Extent.Text
        }

        # In-memory manager state. Index -> @{ Running = bool; Version = string }.
        $script:Calls = New-Object System.Collections.ArrayList
        $script:Instances = @{}
        $script:Logs = @()
        $script:Status = ''
        $script:StubbornDeletes = 0
        $script:FailCreates = 0
        $script:ShutdownDelayPolls = 0
        $script:NeverStops = $false
        $script:NeverBoots = $false
        $script:LaunchFails = $false

        $script:Reset = {
            $script:Calls.Clear()
            $script:Instances = @{}
            $script:Logs = @()
            $script:Status = ''
            $script:StubbornDeletes = 0
            $script:FailCreates = 0
            $script:ShutdownDelayPolls = 0
            $script:NeverStops = $false
            $script:NeverBoots = $false
            $script:LaunchFails = $false
        }

        $script:AddInst = {
            param([string]$Index, [string]$Version = '13', [switch]$Stopped)
            $script:Instances[$Index] = @{ Running = (-not $Stopped); Version = $Version }
        }

        $script:GetState = {
            @{
                Calls     = @($script:Calls)
                Logs      = @($script:Logs)
                Status    = $script:Status
                Instances = $script:Instances
            }
        }

        function Invoke-Mgr {
            param([string[]]$Arguments, [string]$Label = '', [int]$TimeoutSec = 300, [string]$ManagerPath = '', [switch]$Quiet)
            $verb = [string]$Arguments[0]
            [void]$script:Calls.Add((@($Arguments) -join ' '))
            if ($verb -eq 'control' -and $Arguments[3] -eq 'shutdown') {
                $i = [string]$Arguments[2]
                if ($script:NeverStops) { return [pscustomobject]@{ Ok = $true; Text = '{"errcode":0}' } }
                if ($script:ShutdownDelayPolls -gt 0) {
                    if ($script:Instances.ContainsKey($i)) { $script:Instances[$i].StopAfterPolls = $script:ShutdownDelayPolls }
                    $script:ShutdownDelayPolls = 0
                    return [pscustomobject]@{ Ok = $true; Text = '{"errcode":0}' }
                }
                if ($script:Instances.ContainsKey($i)) { $script:Instances[$i].Running = $false }
                return [pscustomobject]@{ Ok = $true; Text = '{"errcode":0}' }
            }
            if ($verb -eq 'control' -and $Arguments[3] -eq 'launch') {
                $i = [string]$Arguments[2]
                if ($script:LaunchFails) { return [pscustomobject]@{ Ok = $false; Text = '{"errcode":7}' } }
                if ($script:Instances.ContainsKey($i)) { $script:Instances[$i].Running = $true; $script:Instances[$i].StopAfterPolls = 0 }
                return [pscustomobject]@{ Ok = $true; Text = '{"errcode":0}' }
            }
            if ($verb -eq 'info') {
                $i = [string]$Arguments[2]
                if (-not $script:Instances.ContainsKey($i)) { return [pscustomobject]@{ Ok = $false; Text = '{"errcode":-1}' } }
                $running = [bool]$script:Instances[$i].Running
                if ($running -and $script:Instances[$i].StopAfterPolls -gt 0) {
                    $script:Instances[$i].StopAfterPolls--
                    if ($script:Instances[$i].StopAfterPolls -eq 0) { $script:Instances[$i].Running = $false; $running = $false }
                }
                if ($running) {
                    if ($script:NeverBoots) { return [pscustomobject]@{ Ok = $true; Text = ('{"index":"' + $i + '","is_android_started":false,"is_process_started":true,"player_state":"starting"}') } }
                    return [pscustomobject]@{ Ok = $true; Text = ('{"index":"' + $i + '","is_android_started":true,"is_process_started":true}') }
                }
                return [pscustomobject]@{ Ok = $true; Text = ('{"index":"' + $i + '","is_android_started":false,"is_process_started":false}') }
            }
            if ($verb -eq 'delete') {
                $i = [string]$Arguments[2]
                if ($script:Instances.ContainsKey($i) -and $script:Instances[$i].Running) {
                    # MuMu refuses to delete a running player and keeps it.
                    return [pscustomobject]@{ Ok = $false; Text = '{"errcode":-103,"errmsg":"player is running"}' }
                }
                if ($script:StubbornDeletes -gt 0) {
                    $script:StubbornDeletes--
                    return [pscustomobject]@{ Ok = $false; Text = '{"errcode":2}' }
                }
                $script:Instances.Remove($i)
                return [pscustomobject]@{ Ok = $true; Text = '{"errcode":0}' }
            }
            if ($verb -eq 'create') {
                if ($script:FailCreates -gt 0) {
                    $script:FailCreates--
                    return [pscustomobject]@{ Ok = $false; Text = '{"errcode":5}' }
                }
                $ver = if ($Arguments[1] -eq '-ver') { [string]$Arguments[2] } else { 'auto' }
                $idx = 0
                while ($script:Instances.ContainsKey([string]$idx)) { $idx++ }
                $script:Instances[[string]$idx] = @{ Running = $false; Version = $ver }
                return [pscustomobject]@{ Ok = $true; Text = '{"errcode":0}' }
            }
            return [pscustomobject]@{ Ok = $true; Text = '{}' }
        }

        function Get-Instances {
            $rows = @()
            foreach ($k in @($script:Instances.Keys | Sort-Object { [int]$_ })) {
                $rows += [pscustomobject]@{
                    Index        = [string]$k
                    Name         = ('Sim' + $k)
                    AndroidLabel = ('Android ' + $script:Instances[$k].Version)
                    StateKey     = $(if ($script:Instances[$k].Running) { 'running' } else { 'stopped' })
                    Broken       = $false
                }
            }
            return $rows
        }

        # global: scope, like the other tests: a plain local redefinition trips
        # PSScriptAnalyzer's PSAvoidOverwritingBuiltInCmdlets in the CI scan.
        function global:Start-Sleep {
            param([int]$Seconds = 0, [int]$Milliseconds = 0)
        }

        function Add-DeviceLog {
            param([string]$Message = '', [string]$Key = '', [object[]]$Arguments = @())
            $script:Logs += $(if ($Key) { "${Key}:$($Arguments -join ',')" } else { $Message })
        }

        function Write-UiError {
            param([string]$Message = '')
        }

        function L {
            param([string]$Key)
            return $Key
        }

        function Set-Status {
            param([string]$Text = '')
            $script:Status = $Text
        }

        function Update-View { }
    }

    AfterAll {
        Remove-Item function:Start-Sleep -ErrorAction SilentlyContinue
    }

    BeforeEach {
        & $script:Reset
    }

    Describe 'handler wiring' {

        It 'RepairButton handler delegates to Invoke-RepairInstance with the selected index and version' {
            $script:handlers['RepairButton'] | Should -Match 'Invoke-RepairInstance\s+-Index\s+\$i\s+-Version\s+\$ver'
        }

        It 'RepairButton handler does not call delete directly' {
            $script:handlers['RepairButton'] | Should -Not -Match "Invoke-Mgr.*'delete'"
        }

        It 'RepairAllButton handler delegates to Invoke-RepairBrokenInstances' {
            $script:handlers['RepairAllButton'] | Should -Match 'Invoke-RepairBrokenInstances\s+-Broken\s+\$broken'
        }

        It 'RepairAllButton handler does not call delete directly' {
            $script:handlers['RepairAllButton'] | Should -Not -Match "Invoke-Mgr.*'delete'"
        }

        It 'RepairAllButton handler restricts work to the selected device' {
            $script:handlers['RepairAllButton'] | Should -Match 'Get-SelectedIndex'
            $script:handlers['RepairAllButton'] | Should -Match 'Where-Object\s*\{\s*\[string\]\$_\.Index\s*-eq\s*\$selIdx\s*\}'
        }

        It 'RepairAllButton handler includes stopped devices in the broken filter' {
            $script:handlers['RepairAllButton'] | Should -Match '\$_\.Broken\s+-or\s+\$_\.StateKey\s+-eq\s+''stopped'''
        }

        It 'RepairAllButton handler falls back to StateKey when BrokenReason is empty' {
            $script:handlers['RepairAllButton'] | Should -Match '\$reason\s*=\s*if\s*\(\$_\.BrokenReason\)'
        }

        It 'RepairHelperButton handler restarts only the selected device after the helper closes' {
            $script:handlers['RepairHelperButton'] | Should -Match 'Get-SelectedIndices'
            $script:handlers['RepairHelperButton'] | Should -Match 'Invoke-RestartDevicesAfterRepair\s+-Rows\s+\$rows'
            $script:handlers['RepairHelperButton'] | Should -Match 'Select-Object\s+-First\s+1'
        }

        It 'Invoke-RepairInstance sends shutdown before delete and delete before create' {
            $body = $script:source['Invoke-RepairInstance']
            $iShutdown = $body.IndexOf("'shutdown'")
            $iDelete = $body.IndexOf("@('delete'")
            $iCreate = $body.IndexOf("@('create'")
            $iShutdown | Should -BeGreaterThan -1
            $iDelete | Should -BeGreaterThan $iShutdown
            $iCreate | Should -BeGreaterThan $iDelete
            $iLaunch = $body.IndexOf("'launch'")
            $iLaunch | Should -BeGreaterThan $iCreate
        }
    }

    Describe 'Invoke-RepairInstance (stop, delete, create)' {

        It 'stops the running instance before delete and recreates it' {
            & $script:AddInst -Index '0' -Version '13'

            $r = Invoke-RepairInstance -Index '0' -Version '13'

            $r.Deleted | Should -Be $true
            $r.Created | Should -Be $true
            $r.Result | Should -Be 'починено'
            $s = & $script:GetState
            # info is polled while repair waits for shutdown, first boot and stop.
            $seq = @($s.Calls | Where-Object { $_ -notlike 'info *' })
            $seq.Count | Should -Be 5
            $seq[0] | Should -Be 'control -v 0 shutdown'
            $seq[1] | Should -Be 'delete -v 0'
            $seq[2] | Should -Be 'create -ver 13'
            $seq[3] | Should -Be 'control -v 0 launch'
            $seq[4] | Should -Be 'control -v 0 shutdown'
            $s.Instances['0'].Version | Should -Be '13'
            $s.Instances['0'].Running | Should -Be $false
            $s.Logs | Should -Contain 'LogDeviceRemoved:0'
            $s.Logs | Should -Contain 'LogDeviceFirstLaunch:0'
        }

        It 'launches the recreated instance once so VM files are created, then stops it' {
            & $script:AddInst -Index '0' -Version '13'

            $r = Invoke-RepairInstance -Index '0' -Version '13'

            $r.Result | Should -Be 'починено'
            $s = & $script:GetState
            $seq = @($s.Calls | Where-Object { $_ -notlike 'info *' })
            $seq[2] | Should -Be 'create -ver 13'
            $seq[3] | Should -Be 'control -v 0 launch'
            $seq[4] | Should -Be 'control -v 0 shutdown'
            @($s.Calls | Where-Object { $_ -eq 'control -v 0 launch' }).Count | Should -Be 1
            $s.Instances['0'].Running | Should -Be $false
            $s.Logs | Should -Contain 'LogDeviceFirstLaunch:0'
        }

        It 'keeps the repair result and logs a failed first launch' {
            & $script:AddInst -Index '0' -Version '13'
            $script:LaunchFails = $true

            $r = Invoke-RepairInstance -Index '0' -Version '13'

            $r.Deleted | Should -Be $true
            $r.Created | Should -Be $true
            $r.Result | Should -Be 'починено'
            $s = & $script:GetState
            $s.Calls | Should -Contain 'control -v 0 launch'
            $s.Logs | Should -Contain 'LogDeviceFirstLaunchFailed:0'
            $s.Logs | Should -Not -Contain 'LogDeviceFirstLaunch:0'
            $s.Instances['0'].Running | Should -Be $false
        }

        It 'stops waiting for the first boot after the timeout and still stops the player' {
            & $script:AddInst -Index '0' -Version '13'
            $script:NeverBoots = $true

            $r = Invoke-RepairInstance -Index '0' -Version '13'

            $r.Result | Should -Be 'починено'
            $s = & $script:GetState
            $s.Calls | Should -Contain 'control -v 0 launch'
            $s.Logs | Should -Contain 'LogDeviceFirstLaunchFailed:0'
            $s.Instances['0'].Running | Should -Be $false
        }

        It 'shuts the instance down first so delete is not rejected (delete-on-running regression)' {
            # The fake refuses delete while the player is running and keeps it,
            # like the real manager (errcode -103). Without the shutdown call
            # this repair would fail, so this guards against deleting a running
            # instance.
            & $script:AddInst -Index '0' -Version '13'

            $r = Invoke-RepairInstance -Index '0' -Version '13'

            $s = & $script:GetState
            $seq = @($s.Calls | Where-Object { $_ -notlike 'info *' })
            $seq[0] | Should -Be 'control -v 0 shutdown'
            $seq[1] | Should -Be 'delete -v 0'
            $r.Deleted | Should -Be $true
            $r.Result | Should -Be 'починено'
        }

        It 'retries delete when the instance is still listed after the first attempt' {
            & $script:AddInst -Index '0' -Version '13'
            & $script:AddInst -Index '1' -Version '14'
            $script:StubbornDeletes = 1

            $r = Invoke-RepairInstance -Index '0' -Version '13'

            $r.Result | Should -Be 'починено'
            $s = & $script:GetState
            @($s.Calls | Where-Object { $_ -eq 'delete -v 0' }).Count | Should -Be 2
            $s.Logs | Should -Contain 'LogDeviceStillInList:0'
            $s.Instances['0'].Version | Should -Be '13'
        }

        It 'gives up after three failed deletes and does not create' {
            & $script:AddInst -Index '0' -Version '13'
            $script:StubbornDeletes = 99

            $r = Invoke-RepairInstance -Index '0' -Version '13'

            $r.Deleted | Should -Be $false
            $r.Created | Should -Be $false
            $r.Result | Should -Be 'не удалось удалить'
            $s = & $script:GetState
            @($s.Calls | Where-Object { $_ -like 'delete *' }).Count | Should -Be 3
            @($s.Calls | Where-Object { $_ -like 'create *' }).Count | Should -Be 0
            $s.Instances.ContainsKey('0') | Should -Be $true
        }

        It 'waits for a slow shutdown before delete instead of failing on a running player' {
            & $script:AddInst -Index '0' -Version '13'
            $script:ShutdownDelayPolls = 3

            $r = Invoke-RepairInstance -Index '0' -Version '13'

            $r.Deleted | Should -Be $true
            $r.Created | Should -Be $true
            $r.Result | Should -Be 'починено'
            $s = & $script:GetState
            $seq = @($s.Calls | Where-Object { $_ -notlike 'info *' })
            $seq[0] | Should -Be 'control -v 0 shutdown'
            $seq[1] | Should -Be 'delete -v 0'
            # 3 polls wait for the slow shutdown, then one for first boot, one after final stop.
            @($s.Calls | Where-Object { $_ -eq 'info -v 0' }).Count | Should -Be 5
        }

        It 'stops before delete when the player never goes down and does not create' {
            & $script:AddInst -Index '0' -Version '13'
            $script:NeverStops = $true

            $r = Invoke-RepairInstance -Index '0' -Version '13'

            $r.Deleted | Should -Be $false
            $r.Created | Should -Be $false
            $r.Result | Should -Be 'не удалось остановить'
            $s = & $script:GetState
            @($s.Calls | Where-Object { $_ -like 'delete *' }).Count | Should -Be 0
            @($s.Calls | Where-Object { $_ -like 'create *' }).Count | Should -Be 0
            $s.Logs | Should -Contain 'LogDeviceStillRunning:0'
            $s.Instances['0'].Running | Should -Be $true
        }

        It 'retries create and reports success' {
            & $script:AddInst -Index '0' -Version '13'
            $script:FailCreates = 1

            $r = Invoke-RepairInstance -Index '0' -Version '13'

            $r.Result | Should -Be 'починено'
            $r.Created | Should -Be $true
            $s = & $script:GetState
            @($s.Calls | Where-Object { $_ -like 'create *' }).Count | Should -Be 2
            $s.Instances['0'].Version | Should -Be '13'
        }

        It 'reports a deleted but not created instance when create fails all attempts' {
            & $script:AddInst -Index '0' -Version '13'
            $script:FailCreates = 99

            $r = Invoke-RepairInstance -Index '0' -Version '13'

            $r.Deleted | Should -Be $true
            $r.Created | Should -Be $false
            $r.Result | Should -Be 'удалено, создание не удалось'
            $s = & $script:GetState
            @($s.Calls | Where-Object { $_ -like 'create *' }).Count | Should -Be 3
        }
    }

    Describe 'Invoke-RepairBrokenInstances (RepairAllButton)' {

        It 'repairs every broken instance in order and returns one report line each' {
            & $script:AddInst -Index '0' -Version '13'
            & $script:AddInst -Index '1' -Version '14' -Stopped
            & $script:AddInst -Index '2' -Version '12'

            $broken = @(
                [pscustomobject]@{ Index = '0'; Name = 'Sim0'; AndroidLabel = 'Android 13' },
                [pscustomobject]@{ Index = '2'; Name = 'Sim2'; AndroidLabel = 'Android 12' }
            )
            $report = @(Invoke-RepairBrokenInstances -Broken $broken)

            $report.Count | Should -Be 2
            $report[0] | Should -Be '0: починено'
            $report[1] | Should -Be '2: починено'
            $s = & $script:GetState
            $s.Instances['0'].Version | Should -Be '13'
            $s.Instances['1'].Version | Should -Be '14'
            $s.Instances['2'].Version | Should -Be '12'

            # Each instance: shutdown -> delete -> create -> first launch -> stop,
            # and no delete before shutdown.
            $seq = @($s.Calls | Where-Object { $_ -notlike 'info *' })
            $seq.Count | Should -Be 10
            $seq[0] | Should -Be 'control -v 0 shutdown'
            $seq[1] | Should -Be 'delete -v 0'
            $seq[2] | Should -Be 'create -ver 13'
            $seq[3] | Should -Be 'control -v 0 launch'
            $seq[4] | Should -Be 'control -v 0 shutdown'
            $seq[5] | Should -Be 'control -v 2 shutdown'
            $seq[6] | Should -Be 'delete -v 2'
            $seq[7] | Should -Be 'create -ver 12'
            $seq[8] | Should -Be 'control -v 2 launch'
            $seq[9] | Should -Be 'control -v 2 shutdown'
        }

        It 'does nothing for an empty broken list' {
            $report = @(Invoke-RepairBrokenInstances -Broken @())
            $report.Count | Should -Be 0
            (& $script:GetState).Calls.Count | Should -Be 0
        }

        It 'uses the auto version when AndroidLabel has no number' {
            & $script:AddInst -Index '0' -Version '13'
            $broken = @([pscustomobject]@{ Index = '0'; Name = 'Sim0'; AndroidLabel = 'Android' })

            $report = @(Invoke-RepairBrokenInstances -Broken $broken)

            $report[0] | Should -Be '0: починено'
            $s = & $script:GetState
            $s.Calls | Should -Contain 'create -ver auto'
        }

        It 'keeps going after one instance fails to delete' {
            & $script:AddInst -Index '0' -Version '13'
            & $script:AddInst -Index '1' -Version '14'
            $script:StubbornDeletes = 3  # only index 0's three delete attempts fail

            $broken = @(
                [pscustomobject]@{ Index = '0'; Name = 'Sim0'; AndroidLabel = 'Android 13' },
                [pscustomobject]@{ Index = '1'; Name = 'Sim1'; AndroidLabel = 'Android 14' }
            )
            $report = @(Invoke-RepairBrokenInstances -Broken $broken)

            $report[0] | Should -Be '0: не удалось удалить'
            $report[1] | Should -Be '1: починено'
        }
    }

    Describe 'Invoke-ProbeStoppedDevices (stopped-device launch probe)' {

        BeforeEach { & $script:Reset }

        It 'marks a stopped device as broken when launch fails' {
            & $script:AddInst -Index '0' -Version '13' -Stopped
            $script:LaunchFails = $true
            $rows = @([pscustomobject]@{ Index = '0'; Name = 'Sim0'; AndroidLabel = 'Android 13'; StateKey = 'stopped'; Broken = $false })

            $out = @(Invoke-ProbeStoppedDevices -Rows $rows)

            $out[0].Broken | Should -Be $true
            $out[0].BrokenReason | Should -Be 'не запускается'
            (& $script:GetState).Calls | Should -Contain 'control -v 0 launch'
        }

        It 'marks a stopped device as broken when it never reaches running' {
            & $script:AddInst -Index '0' -Version '13' -Stopped
            $script:NeverBoots = $true
            $rows = @([pscustomobject]@{ Index = '0'; Name = 'Sim0'; AndroidLabel = 'Android 13'; StateKey = 'stopped'; Broken = $false })

            $out = @(Invoke-ProbeStoppedDevices -Rows $rows)

            $out[0].Broken | Should -Be $true
            $out[0].BrokenReason | Should -Be 'не запускается'
        }

        It 'leaves a stopped device unbroken when it launches successfully' {
            & $script:AddInst -Index '0' -Version '13' -Stopped
            $rows = @([pscustomobject]@{ Index = '0'; Name = 'Sim0'; AndroidLabel = 'Android 13'; StateKey = 'stopped'; Broken = $false })

            $out = @(Invoke-ProbeStoppedDevices -Rows $rows)

            $out[0].Broken | Should -Be $false
            (& $script:GetState).Calls | Should -Contain 'control -v 0 launch'
            (& $script:GetState).Calls | Should -Contain 'control -v 0 shutdown'
        }

        It 'skips already-broken rows' {
            & $script:AddInst -Index '0' -Version '13' -Stopped
            $script:LaunchFails = $true
            $rows = @([pscustomobject]@{ Index = '0'; Name = 'Sim0'; AndroidLabel = 'Android 13'; StateKey = 'stopped'; Broken = $true; BrokenReason = 'x' })

            $out = @(Invoke-ProbeStoppedDevices -Rows $rows)

            $out[0].Broken | Should -Be $true
            $out[0].BrokenReason | Should -Be 'x'
            (& $script:GetState).Calls.Count | Should -Be 0
        }

        It 'skips non-stopped rows' {
            & $script:AddInst -Index '0' -Version '13'
            $script:LaunchFails = $true
            $rows = @([pscustomobject]@{ Index = '0'; Name = 'Sim0'; AndroidLabel = 'Android 13'; StateKey = 'running'; Broken = $false })

            $out = @(Invoke-ProbeStoppedDevices -Rows $rows)

            $out[0].Broken | Should -Be $false
            (& $script:GetState).Calls.Count | Should -Be 0
        }
    }
}
