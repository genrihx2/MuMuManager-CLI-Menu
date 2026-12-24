#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

<#
    Pester tests for Convert-InstanceRows broken-instance detection in
    mumu-ui.ps1.

    The function is pulled out of mumu-ui.ps1 with the AST parser, so these
    tests run the real code. No window is opened. WPF assemblies are loaded
    because Convert-InstanceRows calls Get-Brush, which builds WPF brushes.

    The fixtures are JSON shapes that MuMuManager.exe "info -v all" really
    returns (keyed by instance index, pretty-printed in practice), including
    the optional fields the manager sometimes omits.

    Run this file alone from the repo root:
      pwsh -NoProfile -STA -Command "Invoke-Pester -Path './tests/test-mumu-ui-broken-instances.ps1' -Output Normal"
#>
$ErrorActionPreference = 'Stop'

Describe 'mumu-ui.ps1 Convert-InstanceRows broken detection' {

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

        # WPF assemblies: Get-Brush needs BrushConverter.
        foreach ($assembly in @('WindowsBase', 'PresentationCore', 'PresentationFramework')) {
            try { Add-Type -AssemblyName $assembly -ErrorAction Stop } catch {
                throw "WPF assembly '$assembly' is not available: $($_.Exception.Message)"
            }
        }

        $script:uiFunctions = @{}
        foreach ($name in @('Write-UiError', 'Get-Brush', 'Get-InstanceNote', 'Get-InstanceTags', 'Convert-InstanceRows')) {
            $fn = $ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
            }, $true) | Select-Object -First 1
            if (-not $fn) { throw "$name function not found in mumu-ui.ps1" }
            $script:uiFunctions[$name] = [scriptblock]::Create($fn.Extent.Text)
        }
        foreach ($fn in $script:uiFunctions.Values) { . $fn }

        # Keep instance metadata empty so Get-InstanceNote/Tags return defaults.
        $script:SettingsFile = Join-Path ([IO.Path]::GetTempPath()) ('mux-broken-settings-' + [Guid]::NewGuid().ToString('N') + '.json')
        $script:Brush = @{}

        # L is not defined here; Convert-InstanceRows defines its own fallback.
        # Helper to run the function and return a plain array.
        $script:Run = {
            param([string]$InfoJson, [string]$FpsJson = '{}')
            @(Convert-InstanceRows -InfoJson $InfoJson -FpsJson $FpsJson)
        }
    }

    AfterAll {
        Remove-Item -LiteralPath $script:SettingsFile -Force -ErrorAction SilentlyContinue
    }

    It 'returns no rows for empty input' {
        @(& $script:Run -InfoJson '').Count | Should -Be 0
    }

    It 'returns no rows for invalid JSON' {
        @(& $script:Run -InfoJson 'not json').Count | Should -Be 0
    }

    It 'does not flag a healthy running instance' {
        $json = '{"0":{"name":"Android Device","android_version":"15.0","is_android_started":true,"is_process_started":true,"player_state":"start_finished"}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows.Count | Should -Be 1
        $rows[0].Broken | Should -Be $false
        $rows[0].BrokenReason | Should -Be ''
    }

    It 'does not flag a healthy stopped instance' {
        $json = '{"0":{"name":"Android Device","android_version":"15.0","player_state":"stopped"}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows.Count | Should -Be 1
        $rows[0].Broken | Should -Be $false
        $rows[0].BrokenReason | Should -Be ''
    }

    It 'does not flag an instance that omits optional state flags (regression guard)' {
        # Only name + android_version, no is_android_started / is_process_started /
        # player_state. This is the shape that must stay unflagged after fdca793.
        $json = '{"0":{"name":"Android Device","android_version":"15.0"}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows.Count | Should -Be 1
        $rows[0].Broken | Should -Be $false
        $rows[0].BrokenReason | Should -Be ''
    }

    It 'flags an instance with no android_version property' {
        $json = '{"0":{"name":"Android Device","is_android_started":true,"player_state":"start_finished"}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows[0].Broken | Should -Be $true
        $rows[0].BrokenReason | Should -Match 'отсутствует версия Android'
    }

    It 'flags an instance with a blank android_version' {
        $json = '{"0":{"name":"Android Device","android_version":"   ","is_android_started":true,"player_state":"start_finished"}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows[0].Broken | Should -Be $true
        $rows[0].BrokenReason | Should -Match 'отсутствует версия Android'
    }

    It 'flags a player_state reporting an error' {
        $json = '{"0":{"name":"Android Device","android_version":"15.0","player_state":"error"}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows[0].Broken | Should -Be $true
        $rows[0].BrokenReason | Should -Match 'ошибка player_state'
    }

    It 'flags a player_state reporting a crash' {
        $json = '{"0":{"name":"Android Device","android_version":"15.0","player_state":"crashed"}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows[0].Broken | Should -Be $true
        $rows[0].BrokenReason | Should -Match 'ошибка player_state'
    }

    It 'flags a player_state reporting abnormal' {
        $json = '{"0":{"name":"Android Device","android_version":"15.0","player_state":"abnormal_exit"}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows[0].Broken | Should -Be $true
        $rows[0].BrokenReason | Should -Match 'ошибка player_state'
    }

    It 'flags a player_state reporting a failure' {
        $json = '{"0":{"name":"Android Device","android_version":"15.0","player_state":"failed_to_start"}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows[0].Broken | Should -Be $true
        $rows[0].BrokenReason | Should -Match 'ошибка player_state'
    }

    It 'flags an instance whose Android is not started while state is running' {
        $json = '{"0":{"name":"Android Device","android_version":"15.0","is_android_started":false,"is_process_started":true,"player_state":"start_finished"}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows[0].Broken | Should -Be $true
        $rows[0].BrokenReason | Should -Match 'Android не запущен'
    }

    It 'flags an instance whose process is not started while state is starting' {
        # No is_android_started property, so the process check is the one that fires.
        $json = '{"0":{"name":"Android Device","android_version":"15.0","is_process_started":false,"player_state":"start_finished"}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows[0].Broken | Should -Be $true
        $rows[0].BrokenReason | Should -Match 'процесс не запущен'
    }

    It 'flags an unknown player_state' {
        $json = '{"0":{"name":"Android Device","android_version":"15.0","player_state":"weird_state_xyz"}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows[0].Broken | Should -Be $true
        $rows[0].BrokenReason | Should -Match 'неизвестное состояние'
    }

    It 'treats an instance with Android started as running even if player_state says stopped' {
        # State is derived from is_android_started first, so this shape is not
        # reported as broken by the current logic.
        $json = '{"0":{"name":"Android Device","android_version":"15.0","is_android_started":true,"player_state":"stopped"}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows[0].Broken | Should -Be $false
    }

    It 'does not flag a transitional starting_rom instance (process up, Android not yet up)' {
        $json = '{"0":{"name":"Android Device","android_version":"15.0","is_android_started":false,"is_process_started":true,"player_state":"starting_rom"}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows[0].Broken | Should -Be $false
        $rows[0].StateKey | Should -Be 'starting'
    }

    It 'does not flag a transitional starting instance (process up, Android not yet up)' {
        $json = '{"0":{"name":"Android Device","android_version":"15.0","is_android_started":false,"is_process_started":true,"player_state":"starting"}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows[0].Broken | Should -Be $false
    }

    It 'flags a stuck start_finished instance (claims finished but Android not up)' {
        $json = '{"0":{"name":"Android Device","android_version":"15.0","is_android_started":false,"is_process_started":true,"player_state":"start_finished"}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows[0].Broken | Should -Be $true
        $rows[0].BrokenReason | Should -Match 'Android не запущен'
    }

    It 'handles a real multi-instance MuMu info sample' {
        $json = @'
{
  "0": {
    "adb_port": 16384,
    "adb_version": "1.0.41",
    "android_version": "15.0",
    "is_android_started": true,
    "is_process_started": true,
    "name": "Android Device",
    "pid": 26200,
    "player_state": "start_finished",
    "resolution": "1280x720"
  },
  "1": {
    "android_version": "15.0",
    "is_process_started": false,
    "name": "Android Device-1",
    "player_state": "stopped"
  },
  "2": {
    "android_version": "15.0",
    "is_android_started": false,
    "is_process_started": true,
    "name": "Broken Android",
    "player_state": "start_finished"
  },
  "3": {
    "is_android_started": true,
    "name": "Missing Version",
    "player_state": "start_finished"
  },
  "4": {
    "android_version": "12.0",
    "name": "Crashed Instance",
    "player_state": "crash"
  }
}
'@
        $rows = @(& $script:Run -InfoJson $json)
        $rows.Count | Should -Be 5
        ($rows | Where-Object { $_.Index -eq '0' }).Broken | Should -Be $false
        ($rows | Where-Object { $_.Index -eq '1' }).Broken | Should -Be $false
        ($rows | Where-Object { $_.Index -eq '2' }).Broken | Should -Be $true
        ($rows | Where-Object { $_.Index -eq '3' }).Broken | Should -Be $true
        ($rows | Where-Object { $_.Index -eq '4' }).Broken | Should -Be $true
    }

    It 'treats error_code 900 as a VBoxC.dll crash on stop, not a broken device' {
        $json = '{"0":{"name":"Android Device-1","android_version":"15.0","error_code":900,"is_android_started":false,"is_process_started":false}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows[0].Broken | Should -Be $false
        $rows[0].NeedsRelaunch | Should -Be $true
        $rows[0].BrokenLabel | Should -Match 'Crash900Label'
    }

    It 'still flags other non-zero error_code values as broken' {
        $json = '{"0":{"name":"Android Device-1","android_version":"15.0","error_code":9001}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows[0].Broken | Should -Be $true
        $rows[0].NeedsRelaunch | Should -Be $false
        $rows[0].BrokenReason | Should -Match 'error_code'
    }

    It 'preserves Index, Name and AndroidLabel for a healthy instance' {
        $json = '{"0":{"name":"Sim0","android_version":"13","is_android_started":true}}'
        $rows = @(& $script:Run -InfoJson $json)
        $rows[0].Index | Should -Be '0'
        $rows[0].Name | Should -Be 'Sim0'
        $rows[0].AndroidLabel | Should -Be 'Android 13'
    }
}
