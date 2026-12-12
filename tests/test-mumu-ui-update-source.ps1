#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

<#
    Pester tests for the update-source handling in mumu-ui.ps1.

    Scope
      - Production functions are pulled out of mumu-ui.ps1 with the parser, so
        the test runs the real code. The file is never dot-sourced whole
        (it ends with [void]$window.ShowDialog()).
      - Get-UpdateCommand is pure: given a source + paths it returns the
        updater executable path and argument list, so the depot bootstrap
        invocation can be asserted without launching anything.
      - Save-UiSettings persistence is exercised against a temp settings file
        by temporarily overriding $script:SettingsFile.

    Run locally:
      pwsh -NoProfile -File tests/run-pester.ps1
#>
$ErrorActionPreference = 'Stop'

Describe 'mumu-ui.ps1 update source handling' {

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
        if (-not $script:uiPath) { throw "mumu-ui.ps1 not found" }

        $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:uiPath, [ref]$null, [ref]$errs)
        if ($errs -and $errs.Count) { throw "mumu-ui.ps1 has syntax errors: $($errs[0].Message)" }

        foreach ($fname in @('Get-UpdateCommand', 'Get-UpdateFallbackChain')) {
            $fn = $ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $fname
            }, $true) | Select-Object -First 1
            if (-not $fn) { throw "$fname function not found" }
            . ([scriptblock]::Create($fn.Extent.Text))
        }

        $saveFn = $ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Save-UiSettings'
        }, $true) | Select-Object -First 1
        if (-not $saveFn) { throw "Save-UiSettings function not found" }
        . ([scriptblock]::Create($saveFn.Extent.Text))

        $script:tempRoot = Join-Path ([IO.Path]::GetTempPath()) "mux-ui-src-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $script:tempRoot -Force | Out-Null
        $script:menuPath = Join-Path $script:tempRoot 'mumu-menu.ps1'
        $script:bootstrapPath = Join-Path $script:tempRoot 'bootstrap-update.ps1'
        Set-Content -LiteralPath $script:menuPath -Value '# menu' -Encoding UTF8
        Set-Content -LiteralPath $script:bootstrapPath -Value '# bootstrap' -Encoding UTF8
    }

    AfterAll {
        Remove-Item -LiteralPath $script:tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'github source runs mumu-menu.ps1 -Update' {
        $cmd = Get-UpdateCommand -UpdateSource 'github' -MenuPath $script:menuPath -BootstrapPath $script:bootstrapPath
        $cmd.Updater | Should -Be $script:menuPath
        ($cmd.Args -join ' ') | Should -Match '-Update$'
        ($cmd.Args -join ' ') | Should -Not -Match 'bootstrap-update'
    }

    It 'cdn source runs mumu-menu.ps1 -Update (menu reads cdn itself)' {
        $cmd = Get-UpdateCommand -UpdateSource 'cdn' -MenuPath $script:menuPath -BootstrapPath $script:bootstrapPath
        $cmd.Updater | Should -Be $script:menuPath
        ($cmd.Args -join ' ') | Should -Match '-Update$'
    }

    It 'depot source runs bootstrap-update.ps1 -Source depot -Force' {
        $cmd = Get-UpdateCommand -UpdateSource 'depot' -MenuPath $script:menuPath -BootstrapPath $script:bootstrapPath
        $cmd.Updater | Should -Be $script:bootstrapPath
        ($cmd.Args -join ' ') | Should -Match 'bootstrap-update'
        ($cmd.Args -join ' ') | Should -Match '-Source\s+depot'
        ($cmd.Args -join ' ') | Should -Match '-Force'
    }

    It 'depot source falls back to menu when bootstrap is missing' {
        $missing = Join-Path $script:tempRoot 'no-bootstrap.ps1'
        $cmd = Get-UpdateCommand -UpdateSource 'depot' -MenuPath $script:menuPath -BootstrapPath $missing
        $cmd.Updater | Should -Be $script:menuPath
    }

    It 'gitflic source runs bootstrap-update.ps1 -Source gitflic -Force' {
        $cmd = Get-UpdateCommand -UpdateSource 'gitflic' -MenuPath $script:menuPath -BootstrapPath $script:bootstrapPath
        $cmd.Updater | Should -Be $script:bootstrapPath
        ($cmd.Args -join ' ') | Should -Match '-Source\s+gitflic'
        ($cmd.Args -join ' ') | Should -Match '-Force'
    }

    It 'gitflic source falls back to menu when bootstrap is missing' {
        $missing = Join-Path $script:tempRoot 'no-bootstrap.ps1'
        $cmd = Get-UpdateCommand -UpdateSource 'gitflic' -MenuPath $script:menuPath -BootstrapPath $missing
        $cmd.Updater | Should -Be $script:menuPath
    }

    It 'Save-UiSettings persists UpdateSource' {
        $settingsFile = Join-Path $script:tempRoot 'mumu-ui.settings.json'
        # Save-UiSettings reads $script:SettingsFile.
        $script:SettingsFile = $settingsFile
        Save-UiSettings -Language 'ru' -MuMuPath 'C:\x\MuMuManager.exe' -UpdateSource 'depot'
        $obj = Get-Content -LiteralPath $settingsFile -Raw | ConvertFrom-Json
        $obj.UpdateSource | Should -Be 'depot'
        $obj.Language | Should -Be 'ru'
    }

    It 'fallback chain for github source has only github' {
        $chain = @(Get-UpdateFallbackChain -UpdateSource 'github' -MenuPath $script:menuPath -BootstrapPath $script:bootstrapPath)
        $chain.Count | Should -Be 1
        $chain[0].Source | Should -Be 'github'
    }

    It 'fallback chain for cdn source tries cdn then github' {
        $chain = @(Get-UpdateFallbackChain -UpdateSource 'cdn' -MenuPath $script:menuPath -BootstrapPath $script:bootstrapPath)
        $chain.Count | Should -Be 2
        $chain[0].Source | Should -Be 'cdn'
        $chain[1].Source | Should -Be 'github'
    }

    It 'fallback chain for depot source tries depot then cdn then github' {
        $chain = @(Get-UpdateFallbackChain -UpdateSource 'depot' -MenuPath $script:menuPath -BootstrapPath $script:bootstrapPath)
        $chain.Count | Should -Be 3
        $chain[0].Source | Should -Be 'depot'
        $chain[1].Source | Should -Be 'cdn'
        $chain[2].Source | Should -Be 'github'
    }

    It 'fallback chain for depot without bootstrap starts at cdn' {
        $missing = Join-Path $script:tempRoot 'no-bootstrap.ps1'
        $chain = @(Get-UpdateFallbackChain -UpdateSource 'depot' -MenuPath $script:menuPath -BootstrapPath $missing)
        $chain[0].Source | Should -Be 'cdn'
    }

    It 'fallback chain for gitflic source tries gitflic then cdn then github' {
        $chain = @(Get-UpdateFallbackChain -UpdateSource 'gitflic' -MenuPath $script:menuPath -BootstrapPath $script:bootstrapPath)
        $chain.Count | Should -Be 3
        $chain[0].Source | Should -Be 'gitflic'
        $chain[1].Source | Should -Be 'cdn'
        $chain[2].Source | Should -Be 'github'
    }

    It 'fallback chain for gitflic without bootstrap starts at cdn' {
        $missing = Join-Path $script:tempRoot 'no-bootstrap.ps1'
        $chain = @(Get-UpdateFallbackChain -UpdateSource 'gitflic' -MenuPath $script:menuPath -BootstrapPath $missing)
        $chain.Count | Should -Be 2
        $chain[0].Source | Should -Be 'cdn'
    }
}
