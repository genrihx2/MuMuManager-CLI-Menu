#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

<#
    Pester tests for the network bridge helpers in mumu-ui.ps1.

    Scope
      - Sync-BridgeCardToCustomerConfig writes the selected adapter into the
        instance's customer_config.json (network_current_bridge_card), which
        is what MuMu's own device screen reads for bridge mode.
      - Test-SettingValueMatch is the numeric-aware comparison used by
        Save-SettingValue, so a value like 320 is not reported as a failure
        when MuMu reads it back as 320.000000.

    Run locally:
      pwsh -NoProfile -File tests/run-pester.ps1
#>
$ErrorActionPreference = 'Stop'

Describe 'mumu-ui.ps1 network bridge helpers' {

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

        foreach ($fname in @('Get-InstanceFolder', 'Get-SettingsMap', 'Sync-BridgeCardToCustomerConfig', 'Sync-BridgeModeToCustomerConfig', 'Restore-CustomerConfigBackup', 'Test-SettingValueMatch', 'Test-BridgeIpAddressRow', 'Test-BridgeIpAutomatic', 'Write-UiError', 'Invoke-MgrText', 'ConvertFrom-SettingList', 'Get-NetworkCardOptions', 'Get-SettingSchema')) {
            $fn = $ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $fname
            }, $true) | Select-Object -First 1
            if (-not $fn) { throw "$fname function not found" }
            . ([scriptblock]::Create($fn.Extent.Text))
        }

        $script:tempRoot = Join-Path ([IO.Path]::GetTempPath()) "mux-ui-net-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $script:tempRoot -Force | Out-Null
        $script:vmsRoot = Join-Path $script:tempRoot 'vms'
        New-Item -ItemType Directory -Path $script:vmsRoot -Force | Out-Null
        $script:fakeMgr = Join-Path $script:tempRoot 'nx_main\MuMuManager.exe'
        New-Item -ItemType Directory -Path (Split-Path -Parent $script:fakeMgr) -Force | Out-Null
        Set-Content -LiteralPath $script:fakeMgr -Value 'fake' -Encoding UTF8

        # A runnable fake manager for Sync-BridgeModeToCustomerConfig's enabled
        # path, which reads net_bridge_card from MuMuManager.
        $script:fakeMgrPs1 = Join-Path $script:tempRoot 'nx_main\MuMuManager.ps1'
        $fakeMgrScript = @'
param()
if ($args -contains 'setting') {
    $enabled = $env:MUMU_FAKE_ENABLED
    if (-not $enabled) { $enabled = 'false' }
    '"net_bridge_card":"Fake Adapter"'
    '"net_bridge.enabled":"' + $enabled + '"'
}
'@
        Set-Content -LiteralPath $script:fakeMgrPs1 -Value $fakeMgrScript -Encoding UTF8
    }

    AfterAll {
        Remove-Item -LiteralPath $script:tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    BeforeEach {
        $script:Mgr = $null
    }

    It 'Test-SettingValueMatch returns true for identical strings' {
        Test-SettingValueMatch -Now 'Realtek PCIe GbE Family Controller' -Value 'Realtek PCIe GbE Family Controller' | Should -BeTrue
    }

    It 'Test-SettingValueMatch treats 320 and 320.000000 as equal' {
        Test-SettingValueMatch -Now '320.000000' -Value '320' | Should -BeTrue
        Test-SettingValueMatch -Now '320' -Value '320.000000' | Should -BeTrue
    }

    It 'Test-SettingValueMatch returns false for different values' {
        Test-SettingValueMatch -Now 'abc' -Value 'def' | Should -BeFalse
        Test-SettingValueMatch -Now '' -Value '320' | Should -BeFalse
    }

    It 'Sync-BridgeCardToCustomerConfig writes the adapter for instance 1' {
        $instanceDir = Join-Path $script:vmsRoot 'MuMuPlayerGlobal-15.0-1'
        $configDir = Join-Path $instanceDir 'configs'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        $cfgPath = Join-Path $configDir 'customer_config.json'
        $cfg = [ordered]@{
            customer = [ordered]@{
                network_current_bridge_card = ''
            }
        }
        ($cfg | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $cfgPath -Encoding UTF8

        $script:Mgr = $script:fakeMgr
        $script:SettingsIndex = '1'

        Sync-BridgeCardToCustomerConfig -Card 'Realtek PCIe GbE Family Controller'

        $saved = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
        $saved.customer.network_current_bridge_card | Should -Be 'Realtek PCIe GbE Family Controller'
        $saved.setting.network_setting.current_bridge_card | Should -Be 'Realtek PCIe GbE Family Controller'
    }

    It 'Sync-BridgeCardToCustomerConfig creates a .bak backup before writing' {
        $instanceDir = Join-Path $script:vmsRoot 'MuMuPlayerGlobal-15.0-1'
        $configDir = Join-Path $instanceDir 'configs'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        $cfgPath = Join-Path $configDir 'customer_config.json'
        $cfg = [ordered]@{
            customer = [ordered]@{
                network_current_bridge_card = 'Old Adapter'
            }
        }
        ($cfg | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $cfgPath -Encoding UTF8
        $original = Get-Content -LiteralPath $cfgPath -Raw

        $script:Mgr = $script:fakeMgr
        $script:SettingsIndex = '1'

        Sync-BridgeCardToCustomerConfig -Card 'Realtek PCIe GbE Family Controller'

        $backupPath = $cfgPath + '.bak'
        Test-Path -LiteralPath $backupPath | Should -BeTrue
        (Get-Content -LiteralPath $backupPath -Raw) | Should -Be $original
    }

    It 'Sync-BridgeCardToCustomerConfig does nothing when the instance folder is missing' {
        $script:Mgr = $script:fakeMgr
        $script:SettingsIndex = '999'
        { Sync-BridgeCardToCustomerConfig -Card 'Realtek PCIe GbE Family Controller' } | Should -Not -Throw
    }

    It 'Sync-BridgeModeToCustomerConfig enables bridge mode for instance 1' {
        $instanceDir = Join-Path $script:vmsRoot 'MuMuPlayerGlobal-15.0-1'
        $configDir = Join-Path $instanceDir 'configs'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        $cfgPath = Join-Path $configDir 'customer_config.json'
        $cfg = [ordered]@{
            customer = [ordered]@{
                network_current_bridge_card = 'Old Adapter'
            }
        }
        ($cfg | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $cfgPath -Encoding UTF8

        $script:Mgr = $script:fakeMgrPs1
        $script:SettingsIndex = '1'

        Sync-BridgeModeToCustomerConfig -Enabled $true

        $saved = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
        $saved.customer.network_bridge_opened | Should -Be 'true'
        $saved.nxdevice.network_setting.bridge_mode | Should -Be '1'
        $saved.customer.network_current_bridge_card | Should -Be 'Fake Adapter'
        # MuMu's own device screen reads this key, not customer.network_bridge_opened.
        $saved.setting.network_setting.bridge_mode | Should -Be '1'
        $saved.setting.network_setting.current_bridge_card | Should -Be 'Fake Adapter'
    }

    It 'Sync-BridgeModeToCustomerConfig disables bridge mode for instance 1' {
        $instanceDir = Join-Path $script:vmsRoot 'MuMuPlayerGlobal-15.0-1'
        $configDir = Join-Path $instanceDir 'configs'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        $cfgPath = Join-Path $configDir 'customer_config.json'
        $cfg = [ordered]@{
            customer = [ordered]@{
                network_current_bridge_card = 'Old Adapter'
            }
            nxdevice = [ordered]@{
                network_setting = [ordered]@{
                    bridge_mode = '1'
                }
            }
            setting = [ordered]@{
                network_setting = [ordered]@{
                    bridge_mode = '1'
                    current_bridge_card = 'Old Adapter'
                }
            }
        }
        ($cfg | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $cfgPath -Encoding UTF8

        $script:Mgr = $script:fakeMgr
        $script:SettingsIndex = '1'

        Sync-BridgeModeToCustomerConfig -Enabled $false

        $saved = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
        $saved.customer.network_bridge_opened | Should -Be 'false'
        $saved.nxdevice.network_setting.bridge_mode | Should -Be '0'
        $saved.customer.network_current_bridge_card | Should -Be 'Old Adapter'
        $saved.setting.network_setting.bridge_mode | Should -Be '0'
        $saved.setting.network_setting.current_bridge_card | Should -Be 'Old Adapter'
    }

    It 'Get-SettingsMap prefers setting.network_setting.bridge_mode over the legacy customer field' {
        $instanceDir = Join-Path $script:vmsRoot 'MuMuPlayerGlobal-15.0-1'
        $configDir = Join-Path $instanceDir 'configs'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        $cfgPath = Join-Path $configDir 'customer_config.json'
        $cfg = [ordered]@{
            customer = [ordered]@{
                network_bridge_opened = 'false'
            }
            setting = [ordered]@{
                network_setting = [ordered]@{
                    bridge_mode = '1'
                }
            }
        }
        ($cfg | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $cfgPath -Encoding UTF8

        $env:MUMU_FAKE_ENABLED = 'false'
        $script:Mgr = $script:fakeMgrPs1
        $script:SettingsIndex = '1'

        $map = Get-SettingsMap -Index '1'
        $map['net_bridge.enabled'] | Should -Be 'true'

        $cfg.setting.network_setting.bridge_mode = '0'
        $cfg.customer.network_bridge_opened = 'true'
        ($cfg | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $cfgPath -Encoding UTF8

        $map = Get-SettingsMap -Index '1'
        $map['net_bridge.enabled'] | Should -Be 'false'
    }

    It 'Get-SettingsMap reflects opened true from customer_config.json' {
        $instanceDir = Join-Path $script:vmsRoot 'MuMuPlayerGlobal-15.0-1'
        $configDir = Join-Path $instanceDir 'configs'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        $cfgPath = Join-Path $configDir 'customer_config.json'
        $cfg = [ordered]@{
            customer = [ordered]@{
                network_bridge_opened = 'true'
            }
        }
        ($cfg | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $cfgPath -Encoding UTF8

        $env:MUMU_FAKE_ENABLED = 'false'
        $script:Mgr = $script:fakeMgrPs1
        $script:SettingsIndex = '1'

        $map = Get-SettingsMap -Index '1'
        $map['net_bridge.enabled'] | Should -Be 'true'
    }

    It 'Get-SettingsMap reflects opened false from customer_config.json' {
        $instanceDir = Join-Path $script:vmsRoot 'MuMuPlayerGlobal-15.0-1'
        $configDir = Join-Path $instanceDir 'configs'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        $cfgPath = Join-Path $configDir 'customer_config.json'
        $cfg = [ordered]@{
            customer = [ordered]@{
                network_bridge_opened = 'false'
            }
        }
        ($cfg | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $cfgPath -Encoding UTF8

        $env:MUMU_FAKE_ENABLED = 'true'
        $script:Mgr = $script:fakeMgrPs1
        $script:SettingsIndex = '1'

        $map = Get-SettingsMap -Index '1'
        $map['net_bridge.enabled'] | Should -Be 'false'
    }

    It 'Sync-BridgeModeToCustomerConfig does nothing when the instance folder is missing' {
        $script:Mgr = $script:fakeMgr
        $script:SettingsIndex = '999'
        { Sync-BridgeModeToCustomerConfig -Enabled $false } | Should -Not -Throw
    }

    It 'Sync-BridgeModeToCustomerConfig creates a .bak backup before writing' {
        $instanceDir = Join-Path $script:vmsRoot 'MuMuPlayerGlobal-15.0-1'
        $configDir = Join-Path $instanceDir 'configs'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        $cfgPath = Join-Path $configDir 'customer_config.json'
        $cfg = [ordered]@{
            customer = [ordered]@{
                network_current_bridge_card = 'Old Adapter'
            }
        }
        ($cfg | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $cfgPath -Encoding UTF8
        $original = Get-Content -LiteralPath $cfgPath -Raw

        $script:Mgr = $script:fakeMgrPs1
        $script:SettingsIndex = '1'
        $env:MUMU_FAKE_ENABLED = 'true'

        Sync-BridgeModeToCustomerConfig -Enabled $true

        $backupPath = $cfgPath + '.bak'
        Test-Path -LiteralPath $backupPath | Should -BeTrue
        (Get-Content -LiteralPath $backupPath -Raw) | Should -Be $original
    }

    It 'Restore-CustomerConfigBackup restores from .bak' {
        $instanceDir = Join-Path $script:vmsRoot 'MuMuPlayerGlobal-15.0-1'
        $configDir = Join-Path $instanceDir 'configs'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        $cfgPath = Join-Path $configDir 'customer_config.json'
        $backupPath = $cfgPath + '.bak'
        $original = '{"customer":{"network_bridge_opened":"false"}}'
        $original | Set-Content -LiteralPath $backupPath -Encoding UTF8
        '{"customer":{"network_bridge_opened":"true"}}' | Set-Content -LiteralPath $cfgPath -Encoding UTF8

        $script:Mgr = $script:fakeMgr
        $script:SettingsIndex = '1'
        Restore-CustomerConfigBackup | Should -BeTrue

        (Get-Content -LiteralPath $cfgPath -Raw).Trim() | Should -Be $original.Trim()
    }

    It 'Restore-CustomerConfigBackup does nothing when no .bak exists' {
        $instanceDir = Join-Path $script:vmsRoot 'MuMuPlayerGlobal-15.0-2'
        $configDir = Join-Path $instanceDir 'configs'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        $cfgPath = Join-Path $configDir 'customer_config.json'
        '{"customer":{"network_bridge_opened":"true"}}' | Set-Content -LiteralPath $cfgPath -Encoding UTF8

        $script:Mgr = $script:fakeMgr
        $script:SettingsIndex = '2'
        { Restore-CustomerConfigBackup } | Should -Not -Throw
        Restore-CustomerConfigBackup | Should -BeFalse
        (Get-Content -LiteralPath $cfgPath -Raw).Trim() | Should -Be '{"customer":{"network_bridge_opened":"true"}}'
    }

    It 'Restore-CustomerConfigBackup returns false for a missing instance folder' {
        $script:Mgr = $script:fakeMgr
        $script:SettingsIndex = '999'
        Restore-CustomerConfigBackup | Should -BeFalse
    }

    It 'settings window refreshes after a successful restore and reports failure' {
        $src = Get-Content -LiteralPath $script:uiPath -Raw
        ($src -match 'if \(Restore-CustomerConfigBackup -Index \$i\) \{') | Should -BeTrue
        ($src -match 'if \(\$script:SettingsRefresh\) \{ & \$script:SettingsRefresh \}') | Should -BeTrue
        ($src -match 'RestoreConfigFailed') | Should -BeTrue
    }

    It 'Test-BridgeIpAutomatic is true only for dhcp mode' {
        Test-BridgeIpAutomatic -Map @{ 'net_bridge_ip_mode' = 'dhcp' } | Should -BeTrue
        Test-BridgeIpAutomatic -Map @{ 'net_bridge_ip_mode' = 'static' } | Should -BeFalse
        Test-BridgeIpAutomatic -Map @{ 'net_bridge_ip_mode' = '' } | Should -BeFalse
        Test-BridgeIpAutomatic -Map @{} | Should -BeFalse
    }

    It 'Test-BridgeIpAddressRow covers exactly the five address rows' {
        foreach ($k in @('net_bridge_ip_addr', 'net_bridge_gateway', 'net_bridge_dns1', 'net_bridge_dns2', 'net_bridge_subnet_mask')) {
            Test-BridgeIpAddressRow -Key $k | Should -BeTrue
        }
        foreach ($k in @('net_bridge.enabled', 'net_bridge_card', 'net_bridge_ip_mode', 'net_bridge_open', 'phone_model')) {
            Test-BridgeIpAddressRow -Key $k | Should -BeFalse
        }
    }

    It 'settings window shows automatic text for address rows in DHCP mode and refreshes on mode change' {
        $src = Get-Content -LiteralPath $script:uiPath -Raw
        ($src -match 'New-SettingReadOnlyText -Key \$row\.K -Text \(L ''DevSetAuto''\)') | Should -BeTrue
        ($src -match 'Test-BridgeIpAddressRow -Key \$row\.K\) -and \(Test-BridgeIpAutomatic -Map \$mapNow\)') | Should -BeTrue
        ($src -match '\$Key -eq ''net_bridge_ip_mode''\) -and \$script:SettingsRefresh') | Should -BeTrue
    }

    It 'Invoke-MgrText returns the manager output text' {
        $script:Mgr = $script:fakeMgrPs1
        $env:MUMU_FAKE_ENABLED = 'false'
        $text = Invoke-MgrText -Arguments @('setting', '-v', '1', '-k', 'net_bridge_card')
        $text | Should -Match '"net_bridge_card"'
    }

    It 'Invoke-MgrText merges stderr with -MergeError' {
        $script:Mgr = $script:fakeMgrPs1
        $env:MUMU_FAKE_ENABLED = 'false'
        (Invoke-MgrText -Arguments @('setting', '-v', '1', '-k', 'net_bridge_card') -MergeError) | Should -Match '"net_bridge_card"'
    }

    It 'Save-SettingValue writes and reads the manager text through Invoke-MgrText' {
        $src = Get-Content -LiteralPath $script:uiPath -Raw
        ($src -match '\$out = \(Invoke-MgrText -Arguments @\(''setting'', ''-v'', \$script:SettingsIndex, ''-k'', \$Key, ''-val'', \$Value\) -MergeError\)\.Trim\(\)') | Should -BeTrue
    }

    It 'Invoke-MgrText returns empty text when no manager is set' {
        $script:Mgr = $null
        Invoke-MgrText -Arguments @('setting', '-v', '1', '-a') | Should -Be ''
    }

    It 'Get-NetworkCardOptions keeps Cyrillic adapter names from the MuMu list' {
        $map = @{ 'net_bridge_card.list' = '[Realtek PCIe GbE Family Controller,Адаптер замыкания на себя Microsoft KM-TEST]' }
        $opts = @(Get-NetworkCardOptions -Map $map)
        $opts.Count | Should -Be 2
        $opts[1].v | Should -Be 'Адаптер замыкания на себя Microsoft KM-TEST'
    }

    It 'settings code reads MuMuManager output through Invoke-MgrText' {
        $src = Get-Content -LiteralPath $script:uiPath -Raw
        ($src -match '\$raw = \(Invoke-MgrText -Arguments @\(''setting'', ''-v'', \$Index, ''-a''\)\)') | Should -BeTrue
        ($src -match '\$back = \(Invoke-MgrText -Arguments @\(''setting'', ''-v'', \$script:SettingsIndex, ''-k'', \$Key\)\)\.Trim\(\)') | Should -BeTrue
        ($src -match '\$cardOut = \(Invoke-MgrText -Arguments') | Should -BeTrue
    }

    It 'Get-SettingSchema returns Russian captions by default and English when language is en' {
        $script:CurrentLang = 'ru'
        $ru = @(Get-SettingSchema)
        ($ru | ForEach-Object { $_.Title }) | Should -Contain 'Сеть'
        $ruNet = $ru | Where-Object { $_.Title -eq 'Сеть' }
        ($ruNet.Rows | ForEach-Object { $_.T }) | Should -Contain 'Мостовое соединение'

        $script:CurrentLang = 'en'
        try {
            $en = @(Get-SettingSchema)
            ($en | ForEach-Object { $_.Title }) | Should -Contain 'Network'
            $enNet = $en | Where-Object { $_.Title -eq 'Network' }
            ($enNet.Rows | ForEach-Object { $_.T }) | Should -Contain 'Bridge mode'
            $enRow = $enNet.Rows | Where-Object { $_.K -eq 'net_bridge_card' }
            $enRow.D | Should -Be 'Bridge adapter from the MuMu list'
            # Every row still carries its key and type in both languages.
            $en.Count | Should -Be $ru.Count
        } finally { $script:CurrentLang = 'ru' }
    }

    It 'End-to-end: toggling bridge mode syncs customer_config and Get-SettingsMap (on then off)' {
        $instanceDir = Join-Path $script:vmsRoot 'MuMuPlayerGlobal-15.0-3'
        $configDir = Join-Path $instanceDir 'configs'
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        $cfgPath = Join-Path $configDir 'customer_config.json'
        $cfg = [ordered]@{
            customer = [ordered]@{
                network_bridge_opened = 'false'
                network_current_bridge_card = 'Old Adapter'
            }
            nxdevice = [ordered]@{
                network_setting = [ordered]@{
                    bridge_mode = '0'
                }
            }
            setting = [ordered]@{
                network_setting = [ordered]@{
                    bridge_mode = '0'
                    current_bridge_card = 'Old Adapter'
                }
            }
        }
        ($cfg | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $cfgPath -Encoding UTF8

        $env:MUMU_FAKE_ENABLED = 'false'
        $script:Mgr = $script:fakeMgrPs1
        $script:SettingsIndex = '3'

        # Toggle ON
        Sync-BridgeModeToCustomerConfig -Enabled $true
        $savedOn = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
        $savedOn.customer.network_bridge_opened | Should -Be 'true'
        $savedOn.nxdevice.network_setting.bridge_mode | Should -Be '1'
        $savedOn.setting.network_setting.bridge_mode | Should -Be '1'
        $mapOn = Get-SettingsMap -Index '3'
        $mapOn['net_bridge.enabled'] | Should -Be 'true'

        # Toggle OFF
        Sync-BridgeModeToCustomerConfig -Enabled $false
        $savedOff = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
        $savedOff.customer.network_bridge_opened | Should -Be 'false'
        $savedOff.nxdevice.network_setting.bridge_mode | Should -Be '0'
        $savedOff.setting.network_setting.bridge_mode | Should -Be '0'
        $mapOff = Get-SettingsMap -Index '3'
        $mapOff['net_bridge.enabled'] | Should -Be 'false'
    }
}
