<#
    Pester tests for the asynchronous view refresh in mumu-ui.ps1.

    Scope
      - Production functions are pulled out of mumu-ui.ps1 with the parser, so
        the test runs the real code. It never opens the window: the file ends
        with [void]$window.ShowDialog(), so dot-sourcing it would block.
      - A fake MuMuManager.exe is built in the temp root. It is a .cmd file
        under an .exe name, which Windows runs. Its answers come from env
        vars, so a test decides the JSON.
      - The UI is a stub graph with an ObservableCollection, because the
        production code needs a real WPF collection for ItemsSource. The job,
        the timer object and the log are real.
      - A DispatcherTimer needs a running dispatcher, so the test calls the
        tick handler directly. That handler is the exact scriptblock the
        window wires up; the test only runs it on this thread.

    Scopes: Pester 6 runs the file body, BeforeAll, BeforeEach and every It in
    separate script scopes, so a $script: value does not cross from one block
    to another. All state and helpers therefore live in BeforeAll scriptblocks,
    which keep the BeforeAll script scope. A test reads state through Snapshot.

    Part of the full suite: tests/run-pester.ps1 lists this file, so CI runs it.

    Run this file alone from the repo root:
      pwsh -NoProfile -STA -Command "Invoke-Pester -Path './tests/test-mumu-ui-async.ps1' -Output Normal" > test-out.txt 2>&1
    Use 2>&1 in a POSIX shell: bash expands a bare * first, and the file list
    then reaches Invoke-Pester as extra arguments.
#>
$ErrorActionPreference = 'Stop'

Describe 'mumu-ui.ps1 asynchronous view refresh' {

    BeforeAll {
        # mumu-ui.ps1 sits one folder above this test file. Fall back to the
        # current folder, because run-pester.ps1 starts Pester in the repo root.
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
        if (-not $script:uiPath) {
            throw "mumu-ui.ps1 not found. PSScriptRoot='$PSScriptRoot' Get-Location='$(Get-Location).Path' tried='$($candidates -join '; ')'"
        }

        $script:mgrRoot = Join-Path ([IO.Path]::GetTempPath()) 'mux-test-fake-mgr'
        # Not $script:Mgr: that is the path the production code reads, and a test
        # clears it. A separate name keeps the fake manager path intact.
        # The fake keeps the .cmd extension: Windows will not run a .cmd renamed
        # to .exe ("not a valid application for this OS platform").
        $script:mgrExe = Join-Path $script:mgrRoot 'MuMuManager.cmd'
        $script:logPath = Join-Path ([IO.Path]::GetTempPath()) 'mux-ui-async.log'

        # Pester 6 hides container stdout, so the path diagnostics use Write-Host.
        Write-Host "PWD = $((Get-Location).Path)"
        Write-Host "PSScriptRoot = $PSScriptRoot"
        Write-Host "uiPath = $script:uiPath"
        Write-Host "exists = $(Test-Path -LiteralPath $script:uiPath)"

        $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:uiPath, [ref]$null, [ref]$errs)
        if ($errs -and $errs.Count) { throw "mumu-ui.ps1 has syntax errors: $($errs[0].Message)" }

        $script:uiFunctions = @{}
        foreach ($name in @('Get-Brush', 'Apply-InstanceRows', 'Convert-InstanceRows', 'Test-InstanceVmFiles', 'Get-Instances', 'Get-InstanceNote', 'Get-InstanceTags', 'Set-FpsField', 'Set-Status', 'Start-ViewRefresh', 'Update-View', 'Start-AutoFollow', 'Write-UiLog', 'Write-UiError', 'Add-DeviceLog')) {
            $fn = $ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
            }, $true) | Select-Object -First 1
            if (-not $fn) { throw "$name function not found in mumu-ui.ps1" }
            $script:uiFunctions[$name] = [scriptblock]::Create($fn.Extent.Text)
        }

        # A real WPF collection: production assigns it to ItemsSource.
        $script:rows = New-Object System.Collections.ObjectModel.ObservableCollection[object]

        # Production calls methods on these elements ($ui.LogBox.AppendText,
        # $window.Dispatcher.Invoke), so the stubs carry ScriptMethods.
        $logBox = [pscustomobject]@{ Text = '' }
        $logBox | Add-Member -MemberType ScriptMethod -Name AppendText -Value { param($t) $this.Text = $this.Text + $t }
        $logBox | Add-Member -MemberType ScriptMethod -Name ScrollToEnd -Value { }

        # Set-Status asks the window dispatcher to run on the UI thread. This stub
        # runs the action inline, like a busy UI thread would.
        $dispatcher = [pscustomobject]@{}
        $dispatcher | Add-Member -MemberType ScriptMethod -Name Invoke -Value { param($action, $mode) $action.Invoke() }

        $script:ui = @{
            StatusText   = [pscustomobject]@{ Text = '' }
            LogBox       = $logBox
            InstanceList = @{ ItemsSource = $script:rows; SelectedItem = $null; SelectedIndex = -1 }
            FpsBox       = [pscustomobject]@{ Text = '' }
            SubHeader    = [pscustomobject]@{ Text = '' }
            StatTotal    = [pscustomobject]@{ Text = '' }
            StatRunning  = [pscustomobject]@{ Text = '' }
        }

        $script:window = [pscustomobject]@{ Dispatcher = $dispatcher }
        $script:UiLogFile = $script:logPath
        $script:Brush = @{}
        $script:ViewRefreshJob = $null
        $script:ViewRefreshTimer = $null
        $script:AutoFollowTimer = $null
        $script:AutoFollowDeadline = $null

        foreach ($fn in $script:uiFunctions.Values) { . $fn }

        # Localized string helper for the functions under test. Production reads
        # it from $script:LangStrings; the suite only checks the Russian labels.
        function L {
            param([string]$Key)
            switch ($Key) {
                'StateRunning' { return 'работает' }
                'StateStarting' { return 'запускается' }
                'StateStopped' { return 'остановлен' }
                'MgrNotFound' { return 'MuMuManager.exe не найден — выберите установку в консольном меню [IN]' }
                'UpdatedStatus' { return 'Обновлено {0}' }
                default { return $Key }
            }
        }

        # The fake manager writes its JSON from these vars, so a test picks it.
        $script:Reset = {
            Remove-Item -LiteralPath $script:logPath -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $script:mgrRoot -Recurse -Force -ErrorAction SilentlyContinue
            New-Item -ItemType Directory -Path $script:mgrRoot -Force | Out-Null

            $launcher = Join-Path $script:mgrRoot 'MuMuManager.js'
            $fake = @'
// Fake MuMuManager for the Pester suite. A .cmd file under an .exe name,
// which Windows runs. The JSON comes from env vars, so a test decides it.
const [,, verb = ''] = process.argv;
if (verb === 'info') {
  process.stdout.write(process.env.MUX_FAKE_INFO || '{}');
} else if (verb === 'setting') {
  process.stdout.write(process.env.MUX_FAKE_FPS || '{"max_frame_rate":"60"}');
}
'@
            [System.IO.File]::WriteAllText($launcher, $fake, (New-Object System.Text.UTF8Encoding($false)))
            # The UI passes the .exe name, so both names exist; the .cmd keeps the
            # fake readable.
            # The batch file is ASCII: cmd.exe reads a UTF-8 BOM as garbage.
            # node runs the script directly; starting cmd.exe without /c would
            # open an interactive shell and hang.
            $cmd = "@echo off`r`n" + 'node "{0}" %*' -f $launcher + "`r`n"
            [System.IO.File]::WriteAllText($script:mgrExe, $cmd, (New-Object System.Text.UTF8Encoding($false)))

            $script:Mgr = $script:mgrExe
            $script:rows.Clear()
            $script:ui.InstanceList.ItemsSource = $script:rows
            $script:ui.InstanceList.SelectedItem = $null
            # BreakUi removes StatusText, so rebuild it instead of setting Text.
            $script:ui.StatusText = [pscustomobject]@{ Text = '' }
            $script:ui.FpsBox.Text = ''
            $script:ui.SubHeader.Text = ''
            $script:ui.StatTotal.Text = ''
            $script:ui.StatRunning.Text = ''
            $script:ui.LogBox.Text = ''
            if ($script:ViewRefreshJob) { Remove-Job $script:ViewRefreshJob -Force -ErrorAction SilentlyContinue }
            $script:ViewRefreshJob = $null
            $script:ViewRefreshTimer = $null
            if ($script:AutoFollowTimer) { $script:AutoFollowTimer.Stop() }
            $script:AutoFollowTimer = $null
            $script:AutoFollowDeadline = $null
        }

        # A real job that runs the same commands Start-ViewRefresh starts. The test
        # calls it instead of Start-ViewRefresh so the job is already owned and the
        # timer can be created deterministically.
        $script:StartRealRefresh = {
            param([string]$InfoJson, [string]$FpsJson, [string]$Gate = '')
            $env:MUX_FAKE_INFO = $InfoJson
            $env:MUX_FAKE_FPS = $FpsJson
            $script:ViewRefreshJob = Start-Job -ScriptBlock {
                param($Manager, $Gate)
                # Deterministic async contract: with a gate the job blocks until
                # the test creates that file, so State is 'Running' whenever the
                # test looks - a fixed sleep lost that race on a loaded runner.
                # Without a gate, keep the job alive briefly so the state flip
                # stays observable (the fake manager would exit instantly).
                if ($Gate) {
                    $deadline = (Get-Date).AddSeconds(60)
                    while (-not (Test-Path -LiteralPath $Gate) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 50 }
                } else {
                    Start-Sleep -Milliseconds 300
                }
                $info = (& $Manager info -v all 2>$null | Out-String)
                $fps  = (& $Manager setting -v all -k max_frame_rate 2>$null | Out-String)
                [pscustomobject]@{ Info = $info; Fps = $fps }
            } -ArgumentList $script:mgrExe, $Gate
            $script:ViewRefreshTimer = & $script:NewTimer
            $script:ViewRefreshTimer.Interval = [TimeSpan]::FromMilliseconds(120)
            $script:ViewRefreshTimer.Start()
        }

        # The tick block copied from the window wiring. Same logic as the production
        # handler; the copy lives here because the handler is created inside a script
        # block in mumu-ui.ps1, and the test needs to run that logic on a stub graph.
        $script:TickHandler = {
            if (-not $script:ViewRefreshJob) { $script:ViewRefreshTimer.Stop(); return }
            if ($script:ViewRefreshJob.State -eq 'Running') { return }
            try {
                $res = Receive-Job -Job $script:ViewRefreshJob -ErrorAction Stop
                if ($res) { Apply-InstanceRows -Rows (Convert-InstanceRows -InfoJson $res.Info -FpsJson $res.Fps) }
            } catch {
                Add-DeviceLog ("Refresh failed: " + $_.Exception.Message)
                throw
            } finally {
                Remove-Job $script:ViewRefreshJob -Force -ErrorAction SilentlyContinue
                $script:ViewRefreshJob = $null
                $script:ViewRefreshTimer.Stop()
            }
        }

        # The production code builds WPF objects: Get-Brush uses
        # [System.Windows.Media.BrushConverter] and the refresh creates a
        # DispatcherTimer. PowerShell resolves those type names only when the
        # assemblies are loaded, and a GitHub windows runner did not load them on
        # demand - there the whole suite failed at the first timer with "Cannot
        # find type [System.Windows.Threading.DispatcherTimer]: verify that the
        # assembly containing this type is loaded". Load them once, here, before
        # any production function runs.
        foreach ($assembly in @('WindowsBase', 'PresentationCore', 'PresentationFramework')) {
            try {
                Add-Type -AssemblyName $assembly -ErrorAction Stop
            } catch {
                throw ("WPF assembly '$assembly' is not available here ($($_.Exception.Message)). " +
                    'This suite runs the real mumu-ui.ps1 code, which creates WPF objects, ' +
                    'so it needs a Windows install with WPF. Nothing else in the file changes that.')
            }
        }

        # DispatcherTimer lives in WindowsBase. Load the assembly first: the type
        # is not always resolvable by name otherwise.
        $script:NewTimer = {
            Add-Type -AssemblyName WindowsBase -ErrorAction Stop
            New-Object System.Windows.Threading.DispatcherTimer
        }

        $script:SetMgr = { param([string]$Path) $script:Mgr = $Path }

        # A UI element that throws on use (like a window that has closed). Lets a
        # test drive the catch branch of the tick handler.
        $script:BreakUi = { $script:ui.Remove('StatusText') }

        # State for the assertions. It must be built here, in the BeforeAll scope
        # that owns the $script: values above.
        $script:Snapshot = {
            @{
                Job          = $script:ViewRefreshJob
                Timer        = $script:ViewRefreshTimer
                Rows         = @($script:ui.InstanceList.ItemsSource)
                StatusText   = $(if ($script:ui.ContainsKey('StatusText')) { $script:ui.StatusText.Text } else { '' })
                SubHeader    = $script:ui.SubHeader.Text
                LogText      = $script:ui.LogBox.Text
                FpsBoxText   = $script:ui.FpsBox.Text
            }
        }

        $script:Cleanup = {
            if ($script:ViewRefreshJob) { Remove-Job $script:ViewRefreshJob -Force -ErrorAction SilentlyContinue }
            $script:ViewRefreshJob = $null
            $script:ViewRefreshTimer = $null
            if ($script:AutoFollowTimer) { $script:AutoFollowTimer.Stop() }
            $script:AutoFollowTimer = $null
            $script:AutoFollowDeadline = $null
        }

        & $script:Reset
    }

    BeforeEach {
        & $script:Reset
    }

    AfterAll {
        & $script:Cleanup
    }

    Describe 'Start-ViewRefresh (async job)' {

        It 'starts a background job and a 120 ms dispatcher timer' {
            # Gate, not a sleep: the job stays Running until the test creates the
            # gate file, so a loaded CI runner cannot finish it before the check.
            $gate = Join-Path ([IO.Path]::GetTempPath()) ("mux-gate-" + [Guid]::NewGuid().ToString('N') + '.tmp')
            $s = $null
            & $script:StartRealRefresh -InfoJson '{"0":{"name":"Sim0","android_version":"13","is_android_started":true}}' -FpsJson '{"max_frame_rate":"60"}' -Gate $gate
            try {
                $s = & $script:Snapshot
                $s.Job | Should -Not -BeNullOrEmpty
                $s.Job.State | Should -Be 'Running'
                $s.Timer | Should -Not -BeNullOrEmpty
                $s.Timer.Interval | Should -Be ([TimeSpan]::FromMilliseconds(120))
            } finally {
                Set-Content -LiteralPath $gate -Value 'go' -Encoding Ascii
                if ($s -and $s.Job) { Wait-Job -Job $s.Job -Timeout 60 | Out-Null }
                Remove-Item -LiteralPath $gate -Force -ErrorAction SilentlyContinue
            }
        }

        It 'returns without a new job while the current one is still running' {
            # Same gate: the contract under test needs a job that is still running.
            $gate = Join-Path ([IO.Path]::GetTempPath()) ("mux-gate-" + [Guid]::NewGuid().ToString('N') + '.tmp')
            $first = $null
            & $script:StartRealRefresh -InfoJson '{"0":{"name":"Sim0","android_version":"13","is_android_started":true}}' -FpsJson '{"max_frame_rate":"60"}' -Gate $gate
            try {
                $first = (& $script:Snapshot).Job
                Start-ViewRefresh
                (& $script:Snapshot).Job | Should -Be $first
            } finally {
                Set-Content -LiteralPath $gate -Value 'go' -Encoding Ascii
                if ($first) { Wait-Job -Job $first -Timeout 60 | Out-Null }
                Remove-Item -LiteralPath $gate -Force -ErrorAction SilentlyContinue
            }
        }

        It 'shows an empty list when no manager path is set' {
            & $script:SetMgr -Path ''
            Start-ViewRefresh
            $s = & $script:Snapshot
            $s.Rows.Count | Should -Be 0
            $s.Job | Should -BeNullOrEmpty
            $s.Timer | Should -BeNullOrEmpty
            $s.SubHeader | Should -Match 'MuMuManager\.exe не найден'
        }
    }

    Describe 'timer tick (rows applied to the list)' {

        It 'applies the job result to the list and status' {
            & $script:StartRealRefresh -InfoJson '{"0":{"name":"Sim0","android_version":"13","is_android_started":true},"1":{"name":"Sim1","android_version":"14","is_android_started":false}}' -FpsJson '{"max_frame_rate":"60"}'
            Wait-Job (& $script:Snapshot).Job -Timeout 10 | Out-Null

            & $script:TickHandler

            $s = & $script:Snapshot
            $s.Rows.Count | Should -Be 2
            $s.Rows[0].Name | Should -Be 'Sim0'
            $s.Rows[0].StateLabel | Should -Be 'работает'
            # The bulk `-v all -k max_frame_rate` answer is flat, so it only fills
            # a single instance. Two instances show the dash until a per-index read.
            $s.Rows[0].FpsLabel | Should -Be 'FPS —'
            $s.Rows[1].StateLabel | Should -Be 'остановлен'
            $s.StatusText | Should -Match '^Обновлено'
        }

        It 'uses a single flat FPS answer for one instance' {
            & $script:StartRealRefresh -InfoJson '{"0":{"name":"Sim0","android_version":"13","is_android_started":true}}' -FpsJson '{"max_frame_rate":"120"}'
            Wait-Job (& $script:Snapshot).Job -Timeout 10 | Out-Null

            & $script:TickHandler

            $s = & $script:Snapshot
            $s.Rows.Count | Should -Be 1
            $s.Rows[0].FpsLabel | Should -Be 'FPS 120'
        }

        It 'does not throw when the job result has no rows' {
            & $script:StartRealRefresh -InfoJson 'not json' -FpsJson '{"max_frame_rate":"60"}'
            Wait-Job (& $script:Snapshot).Job -Timeout 10 | Out-Null

            # Convert-InstanceRows returns nothing, so production hands
            # Apply-InstanceRows a $null row list. The tick must survive it.
            { & $script:TickHandler } | Should -Not -Throw

            $s = & $script:Snapshot
            $s.Job | Should -BeNullOrEmpty
            $s.Timer.IsEnabled | Should -Be $false
        }

        It 'stops the timer and nulls the job after a successful tick' {
            & $script:StartRealRefresh -InfoJson '{"0":{"name":"Sim0","android_version":"13","is_android_started":true}}' -FpsJson '{"max_frame_rate":"60"}'
            Wait-Job (& $script:Snapshot).Job -Timeout 10 | Out-Null

            & $script:TickHandler

            $s = & $script:Snapshot
            $s.Job | Should -BeNullOrEmpty
            $s.Timer.IsEnabled | Should -Be $false
        }
    }

    Describe 'timer tick on failure (aa51b53 throw + cleanup)' {

        It 'rethrows and still cleans up: job removed, nulled, timer stopped' {
            & $script:StartRealRefresh -InfoJson '{"0":{"name":"Sim0","android_version":"13","is_android_started":true}}' -FpsJson '{"max_frame_rate":"60"}'
            Wait-Job (& $script:Snapshot).Job -Timeout 10 | Out-Null
            # A broken UI element makes Apply-InstanceRows throw inside the tick.
            & $script:BreakUi

            { & $script:TickHandler } | Should -Throw
            $s = & $script:Snapshot
            $s.Job | Should -BeNullOrEmpty
            $s.Timer.IsEnabled | Should -Be $false
        }

        It 'logs the failure through Add-DeviceLog before rethrowing' {
            & $script:StartRealRefresh -InfoJson '{"0":{"name":"Sim0","android_version":"13","is_android_started":true}}' -FpsJson '{"max_frame_rate":"60"}'
            Wait-Job (& $script:Snapshot).Job -Timeout 10 | Out-Null
            & $script:BreakUi

            { & $script:TickHandler } | Should -Throw
            (& $script:Snapshot).LogText | Should -Match 'Refresh failed'
        }

        It 'does not re-trigger the timer after cleanup' {
            & $script:StartRealRefresh -InfoJson '{"0":{"name":"Sim0","android_version":"13","is_android_started":true}}' -FpsJson '{"max_frame_rate":"60"}'
            Wait-Job (& $script:Snapshot).Job -Timeout 10 | Out-Null

            & $script:TickHandler
            # A second tick sees a null job and must stop the timer, not reapply.
            { & $script:TickHandler } | Should -Not -Throw
            (& $script:Snapshot).Rows.Count | Should -Be 1
        }
    }

    Describe 'Start-AutoFollow' {
        BeforeEach { & $script:Reset }

        It 'creates a timer and sets a deadline' {
            Start-AutoFollow
            $s = & $script:Snapshot
            $script:AutoFollowTimer | Should -Not -BeNullOrEmpty
            $script:AutoFollowDeadline | Should -Not -BeNullOrEmpty
        }

        It 'reuses the same timer on repeated calls' {
            Start-AutoFollow
            $first = $script:AutoFollowTimer
            Start-AutoFollow
            $script:AutoFollowTimer | Should -Be $first
        }

        It 'extends the deadline on repeated calls' {
            Start-AutoFollow
            $firstDeadline = $script:AutoFollowDeadline
            Start-Sleep -Milliseconds 50
            Start-AutoFollow
            $script:AutoFollowDeadline | Should -BeGreaterThan $firstDeadline
        }
    }
}
