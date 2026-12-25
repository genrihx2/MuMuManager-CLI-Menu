#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    Pester tests for the hosts diagnostic logic in mumu-ui.ps1.

    Scope
      - Get-ForeignGithubHostsCount counts api.github.com entries whose
        address is NOT the pinned 140.82.121.6 (foreign / tunnel-rewritten
        addresses that block updates). The pinned entry that
        fix-github-hosts.ps1 writes is ignored, as are comments and blank
        lines. Copilot hosts and unrelated lines never count.

    Run locally:
      pwsh -NoProfile -File tests/run-pester.ps1
#>
$ErrorActionPreference = 'Stop'

Describe 'mumu-ui.ps1 hosts diagnostic counting' {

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
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-ForeignGithubHostsCount'
        }, $true) | Select-Object -First 1
        if (-not $fn) { throw 'Get-ForeignGithubHostsCount function not found in mumu-ui.ps1' }
        . ([scriptblock]::Create($fn.Extent.Text))

        $script:tmpRoot = Join-Path ([IO.Path]::GetTempPath()) ("mux-ui-hosts-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:tmpRoot -Force | Out-Null
    }

    AfterAll {
        Remove-Item -LiteralPath $script:tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'returns 0 for a missing file' {
        $p = Join-Path $script:tmpRoot 'no-such-hosts'
        Get-ForeignGithubHostsCount -HostsPath $p | Should -Be 0
    }

    It 'returns 0 for an empty file' {
        $p = Join-Path $script:tmpRoot 'empty'
        Set-Content -LiteralPath $p -Value '' -Encoding ASCII
        Get-ForeignGithubHostsCount -HostsPath $p | Should -Be 0
    }

    It 'returns 0 when only the pinned entry exists' {
        $p = Join-Path $script:tmpRoot 'pinned'
        @('140.82.121.6 api.github.com') | Set-Content -LiteralPath $p -Encoding ASCII
        Get-ForeignGithubHostsCount -HostsPath $p | Should -Be 0
    }

    It 'counts a foreign api.github.com entry' {
        $p = Join-Path $script:tmpRoot 'foreign'
        @('217.60.179.6 api.github.com') | Set-Content -LiteralPath $p -Encoding ASCII
        Get-ForeignGithubHostsCount -HostsPath $p | Should -Be 1
    }

    It 'ignores the pinned entry but counts foreign ones (mixed)' {
        $p = Join-Path $script:tmpRoot 'mixed'
        @('140.82.121.6 api.github.com', '217.60.179.6 api.github.com') | Set-Content -LiteralPath $p -Encoding ASCII
        Get-ForeignGithubHostsCount -HostsPath $p | Should -Be 1
    }

    It 'counts multiple foreign entries' {
        $p = Join-Path $script:tmpRoot 'multi'
        @('217.60.179.6 api.github.com', '198.18.4.96 api.github.com', '10.0.0.1 api.github.com') | Set-Content -LiteralPath $p -Encoding ASCII
        Get-ForeignGithubHostsCount -HostsPath $p | Should -Be 3
    }

    It 'ignores comments and blank lines' {
        $p = Join-Path $script:tmpRoot 'comments'
        @('# 217.60.179.6 api.github.com', '', '   ', '140.82.121.6 api.github.com') | Set-Content -LiteralPath $p -Encoding ASCII
        Get-ForeignGithubHostsCount -HostsPath $p | Should -Be 0
    }

    It 'counts a foreign entry that has a trailing comment' {
        $p = Join-Path $script:tmpRoot 'trailing'
        @('217.60.179.6 api.github.com # tunnel rewrite') | Set-Content -LiteralPath $p -Encoding ASCII
        Get-ForeignGithubHostsCount -HostsPath $p | Should -Be 1
    }

    It 'does not count copilot hosts or unrelated lines' {
        $p = Join-Path $script:tmpRoot 'copilot'
        @('217.60.179.6 api.individual.githubcopilot.com', '127.0.0.1 localhost', '8.8.8.8 example.com') | Set-Content -LiteralPath $p -Encoding ASCII
        Get-ForeignGithubHostsCount -HostsPath $p | Should -Be 0
    }

    It 'does not count the pinned entry even when followed by extra whitespace' {
        $p = Join-Path $script:tmpRoot 'pinned-ws'
        @('140.82.121.6   api.github.com') | Set-Content -LiteralPath $p -Encoding ASCII
        Get-ForeignGithubHostsCount -HostsPath $p | Should -Be 0
    }
}