#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

<#
    Pester tests for the Show-AppSettingsWindow layout in mumu-ui.ps1.

    The settings window was rebuilt with a Grid layout, a Browse button and
    live path validation. These tests parse the real function out of mumu-ui.ps1
    and assert that those pieces are still there, so a future edit cannot
    silently drop them.
#>
$ErrorActionPreference = 'Stop'

Describe 'mumu-ui.ps1 Show-AppSettingsWindow' {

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
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Show-AppSettingsWindow'
        }, $true) | Select-Object -First 1
        if (-not $fn) { throw 'Show-AppSettingsWindow function not found' }
        $script:region = $fn.Extent.Text
    }

    It 'uses a Grid layout' {
        $script:region | Should -Match 'System\.Windows\.Controls\.Grid'
    }

    It 'has a Browse button backed by OpenFileDialog' {
        $script:region | Should -Match 'OpenFileDialog'
        $script:region | Should -Match 'Browse'
    }

    It 'validates the MuMuManager.exe path' {
        $script:region | Should -Match 'PathEmpty'
        $script:region | Should -Match 'PathNotFound'
        $script:region | Should -Match 'PathWrongName'
        $script:region | Should -Match 'PathOk'
        $script:region | Should -Match 'GetFileName'
        $script:region | Should -Match 'MuMuManager\.exe'
    }

    It 'persists settings via Save-UiSettings' {
        $script:region | Should -Match 'Save-UiSettings'
    }

    It 'applies DarkCombo style to the four settings ComboBoxes' {
        $script:region | Should -Match "DarkCombo"
        # All four ComboBoxes must receive the style.
        $script:region | Should -Match 'foreach \(\$ctrl in @\(\$cb, \$cbSrc, \$cbCh, \$cbGitHubProxy\)\) \{ if \(\$darkComboStyle\)'
    }

    It 'does not reference the removed cbTheme control' {
        # The light theme was removed, but a stale cbTheme.Style line crashed
        # the settings window when the DarkCombo resource existed.
        $script:region | Should -Not -Match '\$cbTheme\b'
    }

    It 'sets SelectedIndex after Children.Add and calls UpdateLayout' {
        $script:region | Should -Match 'root\.Children\.Add\(\$cb\)'
        $script:region | Should -Match '\$cb\.SelectedIndex ='
        $script:region | Should -Match '\$cb\.UpdateLayout\(\)'
    }

    It 'has Save and Cancel buttons' {
        $script:region | Should -Match 'IsDefault\s*=\s*\$true'
        $script:region | Should -Match 'IsCancel\s*=\s*\$true'
    }

    It 'device settings window has a restore customer_config button' {
        $raw = [System.IO.File]::ReadAllText($script:uiPath)
        $raw | Should -Match 'SetRestoreCfg'
        $raw | Should -Match 'Restore-CustomerConfigBackup'
        $raw | Should -Match 'RestoreConfig'
    }
}
