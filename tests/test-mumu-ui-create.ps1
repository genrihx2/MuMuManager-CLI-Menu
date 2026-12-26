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

    It 'clears CreateInProgress in OnComplete, OnFail and OnFinally' {
        $clears = @([regex]::Matches($script:handler, '\$script:CreateInProgress\s*=\s*\$false')).Count
        $clears | Should -BeGreaterThan 2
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
        $script:handler | Should -Match '\$ui\.CancelButton\.IsEnabled\s*=\s*\$false'
    }
}
