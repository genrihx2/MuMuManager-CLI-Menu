#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

$ErrorActionPreference = 'Stop'

Describe 'verify-network-bridge-ui.ps1 helpers' {

    BeforeAll {
        $script:helperPath = Join-Path $PSScriptRoot 'bridge-ui-check-helpers.ps1'
        if (-not (Test-Path -LiteralPath $script:helperPath)) { throw 'helper not found' }
        . $script:helperPath

        $script:tempRoot = Join-Path ([IO.Path]::GetTempPath()) "mux-ui-check-$([guid]::NewGuid())"
        $script:vmsRoot = Join-Path $script:tempRoot 'vms'
        New-Item -ItemType Directory -Path $script:vmsRoot -Force | Out-Null
        foreach ($n in 0,1,2) {
            New-Item -ItemType Directory -Path (Join-Path $script:vmsRoot "MuMuPlayerGlobal-15.0-$n") -Force | Out-Null
        }
    }

    AfterAll {
        Remove-Item -LiteralPath $script:tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'Get-BridgeInstanceIndices returns the single index by default' {
        $r = Get-BridgeInstanceIndices -Index '7'
        $r | Should -Be @('7')
    }

    It 'Get-BridgeInstanceIndices splits -Instances' {
        $r = Get-BridgeInstanceIndices -Instances '1, 3,9'
        $r | Should -Be @('1', '3', '9')
    }

    It 'Get-BridgeInstanceIndices -All collects trailing indices' {
        $r = Get-BridgeInstanceIndices -All -MuMuRoot $script:tempRoot
        $r | Should -Be @('0', '1', '2')
    }

    It 'Format-BridgeReport includes header and one row per result' {
        $results = @(
            [ordered]@{ Index = '1'; UiOpened = $false; CfgOpened = $false; UiCard = 'A'; CfgCard = 'A'; Ok = $true },
            [ordered]@{ Index = '2'; UiOpened = $true; CfgOpened = $false; UiCard = 'B'; CfgCard = 'C'; Ok = $false }
        )
        $lines = Format-BridgeReport -Results $results
        $lines.Count | Should -Be 3
        $lines[0] | Should -Match 'Instance \| Toggle UI'
        $lines[1] | Should -Match '1 \| False \| False \| yes \| OK'
        $lines[2] | Should -Match '2 \| True \| False \| no \| FAIL'
    }

    It 'Get-BridgeExitCode is 0 when all pass' {
        $results = @([ordered]@{ Ok = $true }, [ordered]@{ Ok = $true })
        Get-BridgeExitCode -Results $results | Should -Be 0
    }

    It 'Get-BridgeExitCode is 1 when any fail' {
        $results = @([ordered]@{ Ok = $true }, [ordered]@{ Ok = $false })
        Get-BridgeExitCode -Results $results | Should -Be 1
    }
}
