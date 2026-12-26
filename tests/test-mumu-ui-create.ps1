#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

<#
    Pester tests for the CreateButton flow in mumu-ui.ps1.

    The handler scriptblock is pulled out of mumu-ui.ps1 with the AST parser,
    so the tests check the real wiring without opening a window or starting a
    background job.

    Run this file alone from the repo root:
      pwsh -NoProfile -STA -Command "Invoke-Pester -Path './tests/test-mumu-ui-create.ps1' -Output Normal"
#>
$ErrorActionPreference = 'Stop'

Describe 'mumu-ui.ps1 create handler' {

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

        $call = $ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
            $node.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
            $node.Member.Value -eq 'Add_Click' -and
            $node.Expression.Extent.Text -eq '$ui.CreateButton'
        }, $true) | Select-Object -First 1
        if (-not $call -or -not $call.Arguments -or $call.Arguments.Count -lt 1) {
            throw 'Add_Click handler for CreateButton not found in mumu-ui.ps1'
        }
        $script:handler = $call.Arguments[0].ScriptBlock.Extent.Text

        # The create state helpers run in a normal scope so callbacks built with
        # GetNewClosure() can stop the timer and clear the flags.
        $script:source = @{}
        foreach ($name in @('Stop-CreateProgress', 'Complete-CreateUi')) {
            $fn = $ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
            }, $true) | Select-Object -First 1
            if (-not $fn) { throw "$name function not found in mumu-ui.ps1" }
            $script:source[$name] = $fn.Extent.Text
            . ([scriptblock]::Create($fn.Extent.Text))
        }

        if (-not (Get-Command Write-UiError -ErrorAction SilentlyContinue)) {
            function Write-UiError { param([string]$Message) }
        }

        # Runs the real Complete-CreateUi from a GetNewClosure() callback in a
        # child script, the same way Start-UiBackgroundJob calls the create
        # callbacks in the app: there $script: is the script scope, not the
        # closure module. It prints the state as JSON.
        $script:RunCompleteFromClosure = {
            $harnessPath = Join-Path ([IO.Path]::GetTempPath()) ('mux-create-closure-' + [Guid]::NewGuid().ToString('N') + '.ps1')
            $harness = @'
$ErrorActionPreference = 'Stop'
$uiPath = $args[0]
$errs = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($uiPath, [ref]$null, [ref]$errs)
foreach ($name in @('Stop-CreateProgress', 'Complete-CreateUi')) {
    $fn = $ast.FindAll({
        param($n)
        $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name
    }, $true) | Select-Object -First 1
    if (-not $fn) { throw "$name function not found" }
    Invoke-Expression $fn.Extent.Text
}
function Write-UiError { param([string]$Message) }
$timer = [pscustomobject]@{ Stopped = $false }
$timer | Add-Member -MemberType ScriptMethod -Name Stop -Value { $this.Stopped = $true }
$flag = Join-Path ([IO.Path]::GetTempPath()) ('mux-create-cancel-' + [Guid]::NewGuid().ToString('N'))
Set-Content -LiteralPath $flag -Value 'cancel'
$script:CreateProgressTimer = $timer
$script:CreateStartedAt = Get-Date
$script:CreateInProgress = $true
$script:CancelRequested = $true
$script:CancelFlagFile = $flag
$script:ui = @{
    CancelButton = [pscustomobject]@{ IsEnabled = $true }
    CreateButton = [pscustomobject]@{ IsEnabled = $false }
}
$cancelFile = $flag
$cb = { Complete-CreateUi -CancelFile $cancelFile }.GetNewClosure()
& $cb
[pscustomobject]@{
    InProgress      = $script:CreateInProgress
    CancelRequested = $script:CancelRequested
    StartedAt       = $script:CreateStartedAt
    FlagFile        = $script:CancelFlagFile
    FlagExists      = (Test-Path -LiteralPath $flag)
    TimerStopped    = $timer.Stopped
    CancelEnabled   = $script:ui.CancelButton.IsEnabled
    CreateEnabled   = $script:ui.CreateButton.IsEnabled
} | ConvertTo-Json -Compress
'@
            [System.IO.File]::WriteAllText($harnessPath, $harness, (New-Object System.Text.UTF8Encoding($false)))
            try {
                $raw = (& powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File $harnessPath $script:uiPath 2>&1 | Out-String)
                $json = @($raw -split "`n" | Where-Object { $_.Trim().StartsWith('{') }) | Select-Object -Last 1
                if (-not $json) { throw "harness failed: $raw" }
                return ($json | ConvertFrom-Json)
            } finally {
                Remove-Item -LiteralPath $harnessPath -Force -ErrorAction SilentlyContinue
            }
        }
    }

    It 'blocks a second create before opening the dialog' {
        $guardAt = $script:handler.IndexOf('if ($script:CreateInProgress)')
        $dialogAt = $script:handler.IndexOf('Show-CreateDialog')
        $guardAt | Should -BeGreaterThan -1
        $dialogAt | Should -BeGreaterThan -1
        $guardAt | Should -BeLessThan $dialogAt
    }

    It 'sets CreateInProgress before the job starts' {
        $script:handler | Should -Match '\$script:CreateInProgress\s*=\s*\$true'
        $script:handler | Should -Match 'Start-UiBackgroundJob\s+-Body\s+\$body'
    }

    It 'clears create state in OnComplete, OnFail and OnFinally' {
        $calls = @([regex]::Matches($script:handler, 'Complete-CreateUi\s+-CancelFile\s+\$cancelFile')).Count
        $calls | Should -BeGreaterOrEqual 3
        # A GetNewClosure() callback cannot write $script: state: those writes
        # land in the closure module and the timer and flags stayed set.
        $script:handler | Should -Not -Match '\$script:CreateInProgress\s*=\s*\$false'
        $script:handler | Should -Not -Match '\$script:CreateStartedAt\s*=\s*\$null'
    }

    It 'stops the timer and clears flags from a GetNewClosure callback' {
        $s = & $script:RunCompleteFromClosure
        $s.InProgress | Should -Be $false
        $s.CancelRequested | Should -Be $false
        $s.StartedAt | Should -BeNullOrEmpty
        $s.FlagFile | Should -Be ''
        $s.FlagExists | Should -Be $false
        $s.TimerStopped | Should -Be $true
        $s.CancelEnabled | Should -Be $false
        $s.CreateEnabled | Should -Be $true
    }

    It 'progress timer reads the version and count from script state' {
        $script:handler | Should -Match '\$script:CreateVersion\s*=\s*\[string\]\$choice\.Version'
        $script:handler | Should -Match '\$script:CreateCount\s*=\s*\[int\]\$choice\.Count'
        $tick = [regex]::Match($script:handler, 'Add_Tick\(\{([\s\S]*?)\n\s*\}\)')
        $tick.Success | Should -Be $true
        $tick.Value | Should -Not -Match '\$choice'
        $tick.Value | Should -Match '\$script:CreateVersion'
        $tick.Value | Should -Match '\$script:CreateCount'
    }

    It 'watchdog timeout does not clear CreateInProgress' {
        $wd = [regex]::Match($script:handler, '\$waited\s+-gt\s+330[\s\S]*?\n\s*return\s*\n')
        $wd.Success | Should -Be $true
        $wd.Value | Should -Not -Match '\$script:CreateInProgress\s*=\s*\$false'
    }

    It 'passes a cancel flag file to the job and checks it while waiting' {
        $script:handler | Should -Match 'CancelFlagFile'
        $script:handler | Should -Match 'param\(\$mgr,\s*\$argLine,\s*\$cancelFile\)'
        $script:handler | Should -Match 'Test-Path\s+-LiteralPath\s+\$cancelFile'
    }

    It 'enables CancelButton on start and disables it on finish' {
        $script:handler | Should -Match '\$ui\.CancelButton\.IsEnabled\s*=\s*\$true'
        $script:source['Complete-CreateUi'] | Should -Match '\$ui\.CancelButton\.IsEnabled\s*=\s*\$false'
    }
}
