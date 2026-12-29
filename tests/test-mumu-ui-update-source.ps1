#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

<#
    Pester tests for the update-source handling in mumu-ui.ps1.

    Scope
      - Production functions are pulled out of mumu-ui.ps1 with the parser, so
        the test runs the real code. The file is never dot-sourced whole
        (it ends with [void]$window.ShowDialog()).
      - Get-UpdateCommand is pure: given a source + paths it returns the
        updater executable path and argument list, so the gitflic bootstrap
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

        foreach ($fname in @('Get-UpdateCommand', 'Get-UpdateFallbackChain', 'Get-UpdateSourceLabel', 'Get-UpdateStage', 'Load-UiSettings', 'ConvertFrom-UiLogBytes')) {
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

        $loadFn = $ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Load-UiSettings'
        }, $true) | Select-Object -First 1
        if (-not $loadFn) { throw "Load-UiSettings function not found" }
        . ([scriptblock]::Create($loadFn.Extent.Text))

        $script:tempRoot = Join-Path ([IO.Path]::GetTempPath()) "mux-ui-src-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $script:tempRoot -Force | Out-Null
        $script:menuPath = Join-Path $script:tempRoot 'mumu-menu.ps1'
        $script:bootstrapPath = Join-Path $script:tempRoot 'bootstrap-update.ps1'
        Set-Content -LiteralPath $script:menuPath -Value '# menu' -Encoding UTF8
        Set-Content -LiteralPath $script:bootstrapPath -Value '# bootstrap' -Encoding UTF8

        $rawUi = [System.IO.File]::ReadAllText($script:uiPath)
        $start = $rawUi.IndexOf('function Show-AboutWindow')
        $next = $rawUi.IndexOf("`nfunction ", $start + 10)
        $script:aboutRegion = if ($next -gt $start) { $rawUi.Substring($start, $next - $start) } else { $rawUi.Substring($start) }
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
        Save-UiSettings -Language 'ru' -MuMuPath 'C:\x\MuMuManager.exe' -UpdateSource 'gitflic'
        $obj = Get-Content -LiteralPath $settingsFile -Raw | ConvertFrom-Json
        $obj.UpdateSource | Should -Be 'gitflic'
        $obj.Language | Should -Be 'ru'
    }

    It 'Load-UiSettings reads UpdateChannel and keeps existing keys' {
        $settingsFile = Join-Path $script:tempRoot 'load-channel.json'
        $script:SettingsFile = $settingsFile
        $script:CurrentLang = 'ru'
        $script:Mgr = 'C:/old'
        $script:UpdateSource = 'github'
        $script:UpdateChannel = 'stable'
        Set-Content -LiteralPath $settingsFile -Value '{"Language":"en","MuMuPath":"C:/y","UpdateSource":"cdn","UpdateChannel":"beta"}' -Encoding UTF8 -NoNewline
        Load-UiSettings
        $script:CurrentLang | Should -Be 'en'
        $script:Mgr | Should -Be 'C:/y'
        $script:UpdateSource | Should -Be 'cdn'
        $script:UpdateChannel | Should -Be 'beta'
        Remove-Item -LiteralPath $settingsFile -Force -ErrorAction SilentlyContinue
    }

    It 'Load-UiSettings defaults UpdateChannel to stable when missing' {
        $settingsFile = Join-Path $script:tempRoot 'load-default.json'
        $script:SettingsFile = $settingsFile
        $script:UpdateChannel = 'beta'
        Set-Content -LiteralPath $settingsFile -Value '{"Language":"ru","MuMuPath":"C:/y","UpdateSource":"github"}' -Encoding UTF8 -NoNewline
        Load-UiSettings
        $script:UpdateChannel | Should -Be 'stable'
        Remove-Item -LiteralPath $settingsFile -Force -ErrorAction SilentlyContinue
    }

    It 'Save-UiSettings persists UpdateChannel and every existing key' {
        $settingsFile = Join-Path $script:tempRoot 'save-channel.json'
        $script:SettingsFile = $settingsFile
        Set-Content -LiteralPath $settingsFile -Value '{"Language":"ru","MuMuPath":"C:/old","UpdateSource":"github","UpdateChannel":"stable","CustomKey":"keep-me"}' -Encoding UTF8 -NoNewline
        Save-UiSettings -Language 'en' -MuMuPath 'C:/y' -UpdateSource 'cdn' -UpdateChannel 'beta'
        $obj = Get-Content -LiteralPath $settingsFile -Raw | ConvertFrom-Json
        $obj.Language | Should -Be 'en'
        $obj.MuMuPath | Should -Be 'C:/y'
        $obj.UpdateSource | Should -Be 'cdn'
        $obj.UpdateChannel | Should -Be 'beta'
        $obj.CustomKey | Should -Be 'keep-me'
        Remove-Item -LiteralPath $settingsFile -Force -ErrorAction SilentlyContinue
    }

    It 'Save-UiSettings defaults UpdateChannel to stable' {
        $settingsFile = Join-Path $script:tempRoot 'save-default.json'
        $script:SettingsFile = $settingsFile
        Save-UiSettings -Language 'ru' -MuMuPath 'C:/y' -UpdateSource 'github'
        $obj = Get-Content -LiteralPath $settingsFile -Raw | ConvertFrom-Json
        $obj.UpdateChannel | Should -Be 'stable'
        Remove-Item -LiteralPath $settingsFile -Force -ErrorAction SilentlyContinue
    }

    It 'fallback chain for github source tries github then layero' {
        $chain = @(Get-UpdateFallbackChain -UpdateSource 'github' -MenuPath $script:menuPath -BootstrapPath $script:bootstrapPath)
        $chain.Count | Should -Be 2
        $chain[0].Source | Should -Be 'github'
        $chain[1].Source | Should -Be 'layero'
    }

    It 'fallback chain for cdn source tries cdn, then github, then layero' {
        $chain = @(Get-UpdateFallbackChain -UpdateSource 'cdn' -MenuPath $script:menuPath -BootstrapPath $script:bootstrapPath)
        $chain.Count | Should -Be 3
        $chain[0].Source | Should -Be 'cdn'
        $chain[1].Source | Should -Be 'github'
        $chain[2].Source | Should -Be 'layero'
    }

    It 'never sets a $dlg.Tag property before the About window creates Tag' {
        # v10.4.99 regression: `$dlg.Tag.ShowNotes = ...` ran while Tag was
        # still $null, so the About window threw on every click.
        $script:aboutRegion.IndexOf('function Show-AboutWindow') | Should -Be 0 -Because 'the About window function must exist'
        $region = $script:aboutRegion
        $init = $region.IndexOf('$dlg.Tag = @{')
        $init | Should -BeGreaterThan 0 -Because 'the About window creates its Tag state first'
        $firstSet = [regex]::Match($region, '(?m)^\s*\$dlg\.Tag\.\w+\s*=')
        if ($firstSet.Success) {
            $firstSet.Index | Should -BeGreaterThan $init -Because 'a Tag property was set before Tag existed'
        }
    }

    It 'fallback chain for gitflic source tries gitflic then cdn then github then layero' {
        $chain = @(Get-UpdateFallbackChain -UpdateSource 'gitflic' -MenuPath $script:menuPath -BootstrapPath $script:bootstrapPath)
        $chain.Count | Should -Be 4
        $chain[0].Source | Should -Be 'gitflic'
        $chain[1].Source | Should -Be 'cdn'
        $chain[2].Source | Should -Be 'github'
        $chain[3].Source | Should -Be 'layero'
    }

    It 'the update path never writes the saved token or the UI settings' {
        # Same rule as bootstrap T12c: the folder the update writes to also
        # holds the saved token (.github-token.dpapi) and the UI settings
        # (mumu-ui.settings.json). The updater must never rewrite or delete
        # them, not by literal name and not through a path variable.
        $raw = [System.IO.File]::ReadAllText($script:uiPath)
        $writePattern = 'Set-Content|Add-Content|Out-File|Tee-Object|Copy-Item|Move-Item|Remove-Item|Rename-Item|New-Item|Clear-Content|Set-Item|Export-Csv|Export-Clixml|WriteAllText|WriteAllBytes|WriteAllLines|AppendAllText|::Delete|\.Create\('
        $protectNames = @('.github-token.dpapi', 'mumu-ui.settings.json')
        $lines = $raw -split "`r?`n"

        # 1. A literal protected name never shares a line with a write verb.
        $nameLines = @($lines | Where-Object { $l = $_; @($protectNames | Where-Object { $l.Contains($_) }).Count -gt 0 })
        $nameLines.Count | Should -BeGreaterThan 0 -Because 'mumu-ui.settings.json must be named in the script'
        @($nameLines | Where-Object { $_ -match $writePattern }).Count | Should -Be 0 -Because 'a write line names a protected file'

        # 2. The settings path variable is written in Save-UiSettings only.
        $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:uiPath, [ref]$null, [ref]$errs)
        $saveFn = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Save-UiSettings' }, $true) | Select-Object -First 1
        $saveFn | Should -Not -BeNullOrEmpty -Because 'Save-UiSettings owns the settings write'
        $metaFn = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Save-InstanceMeta' }, $true) | Select-Object -First 1
        $metaFn | Should -Not -BeNullOrEmpty -Because 'Save-InstanceMeta stores per-instance notes and tags'
        $writeIdx = @()
        foreach ($m in [regex]::Matches($raw, '(?m)^.*\$script:SettingsFile.*$')) {
            if ($m.Value -match $writePattern) { $writeIdx += $m.Index }
        }
        $writeIdx.Count | Should -Be 2 -Because 'Save-UiSettings and Save-InstanceMeta may write the settings file'
        foreach ($wi in $writeIdx) {
            $inSave = ($wi -ge $saveFn.Extent.StartOffset -and $wi -lt $saveFn.Extent.EndOffset)
            $inMeta = ($wi -ge $metaFn.Extent.StartOffset -and $wi -lt $metaFn.Extent.EndOffset)
            ($inSave -or $inMeta) | Should -BeTrue -Because 'settings writes must stay inside Save-UiSettings or Save-InstanceMeta'
        }

        # 3. The update builders know nothing about the token or the settings.
        $updStart = $raw.IndexOf('function Get-UpdateCommand')
        $updEnd = $raw.IndexOf('function Show-AppSettingsWindow', $updStart)
        ($updStart -gt 0 -and $updEnd -gt $updStart) | Should -BeTrue -Because 'the update builder region was not found'
        $updRegion = $raw.Substring($updStart, $updEnd - $updStart)
        $updRegion | Should -Not -Match 'github-token'
        $updRegion | Should -Not -Match 'SettingsFile'
        $updRegion | Should -Not -Match 'mumu-ui\.settings'

        # 4. No updater argument names a protected file for any source.
        foreach ($src in @('github', 'cdn', 'gitflic', 'layero', 'unpkg')) {
            foreach ($step in @(Get-UpdateFallbackChain -UpdateSource $src -MenuPath $script:menuPath -BootstrapPath $script:bootstrapPath)) {
                ($step.Args -join ' ') | Should -Not -Match 'github-token|mumu-ui\.settings' -Because "the $src step must not pass a protected file"
            }
        }
    }

    It 'fallback chain for gitflic without bootstrap starts at cdn' {
        $missing = Join-Path $script:tempRoot 'no-bootstrap.ps1'
        $chain = @(Get-UpdateFallbackChain -UpdateSource 'gitflic' -MenuPath $script:menuPath -BootstrapPath $missing)
        $chain.Count | Should -Be 2
        $chain[0].Source | Should -Be 'cdn'
    }

    It 'Get-UpdateSourceLabel names every source and shows the GitLab host' {
        Get-UpdateSourceLabel -Source 'github' | Should -Be 'GitHub'
        Get-UpdateSourceLabel -Source 'cdn' | Should -Be 'CDN (jsDelivr)'
        Get-UpdateSourceLabel -Source 'gitflic' | Should -Be 'gitflic.ru'
        Get-UpdateSourceLabel -Source 'gitlab' -GitLabUrl 'https://gitlab.example.com' | Should -Be 'GitLab: gitlab.example.com'
        Get-UpdateSourceLabel -Source 'unpkg' | Should -Be 'unpkg.com'
    }

    It 'unpkg source runs bootstrap-update.ps1 -Source unpkg -Force' {
        $cmd = Get-UpdateCommand -UpdateSource 'unpkg' -MenuPath $script:menuPath -BootstrapPath $script:bootstrapPath
        $cmd.Updater | Should -Be $script:bootstrapPath
        ($cmd.Args -join ' ') | Should -Match '-Source\s+unpkg'
        ($cmd.Args -join ' ') | Should -Match '-Force'
    }

    It 'fallback chain for unpkg source tries unpkg, cdn, github, then layero' {
        $chain = @(Get-UpdateFallbackChain -UpdateSource 'unpkg' -MenuPath $script:menuPath -BootstrapPath $script:bootstrapPath)
        $chain.Count | Should -Be 4
        $chain[0].Source | Should -Be 'unpkg'
        $chain[1].Source | Should -Be 'cdn'
        $chain[2].Source | Should -Be 'github'
        $chain[3].Source | Should -Be 'layero'
    }

    It 'Get-UpdateStage names the current updater step from the log' {
        (Get-UpdateStage -Lines @()).Stage | Should -Be 'Проверка обновлений'
        (Get-UpdateStage -Lines @('  Cloning the GitFlic repository (gitflic.ru) ...')).Stage | Should -Be 'Клонирование репозитория GitFlic'
        (Get-UpdateStage -Lines @('  Downloading from GitLab (https://gl, project 1, ref main) ...')).Stage | Should -Be 'Загрузка с GitLab'
        (Get-UpdateStage -Lines @('  Verifying downloaded files:')).Stage | Should -Be 'Проверка скачанных файлов'
    }

    It 'Get-UpdateStage recognizes the Russian updater log (T output)' {
        $info = Get-UpdateStage -Lines @('  Скачивание mumu-ui.ps1 (3/13)...')
        $info.Stage | Should -Be 'Скачивание файлов'
        $info.Done | Should -Be 3
        $info.Total | Should -Be 13
        (Get-UpdateStage -Lines @('  Проверка скачанных файлов:')).Stage | Should -Be 'Проверка скачанных файлов'
        (Get-UpdateStage -Lines @('  Обновление завершено!')).Stage | Should -Be 'Установка завершена'
        (Get-UpdateStage -Lines @('  Восстановление: скачиваю набор файлов релиза (проверка по хешу).')).Stage | Should -Be 'Подготовка файлов'
    }

    It 'About window recognizes Russian and English updater outcomes' {
        $region = $script:aboutRegion
        $region | Should -Match 'Обновление завершено!'
        $region | Should -Match 'Восстановлено отсутствующих файлов'
        $region | Should -Match 'Up to date\|Актуально'
        $region | Should -Match 'Другое обновление уже выполняется'
        $region | Should -Match 'Другое обновление уже снимает'
        $region | Should -Match 'Пока снималась устаревшая блокировка'
        $region | Should -Match 'ZIP не найден'
        $region | Should -Match 'ZIP-архив не найден'
        $region | Should -Match 'Релизы на удалённом сервере не найдены'
        $region | Should -Not -Match "\`$out -match 'Up to date'"
    }

    It 'Get-UpdateStage recognizes every Russian progress line of a real v10.4.215 -> v10.4.216 update log' {
        (Get-UpdateStage -Lines @('  Тег закреплён на коммит cc0d0a7b - чтение устаревшего CDN невозможно')).Stage | Should -Be 'Подготовка файлов'
        (Get-UpdateStage -Lines @('    mumu-ui.ps1            хеш OK')).Stage | Should -Be 'Проверка скачанных файлов'
        (Get-UpdateStage -Lines @('    mumu-ui.ps1            НЕСОВПАДЕНИЕ ХЕША (ожидался 1234..., получен 5678...)')).Stage | Should -Be 'Проверка скачанных файлов'
        (Get-UpdateStage -Lines @('    mumu-ui.ps1            ОТСУТСТВУЕТ после скачивания')).Stage | Should -Be 'Проверка скачанных файлов'
        (Get-UpdateStage -Lines @('  Проверка установки против текущего тега релиза...')).Stage | Should -Be 'Проверка установки'
        (Get-UpdateStage -Lines @('  Автооткат выполнен: восстановлено из backup.')).Stage | Should -Be 'Восстановление из резервной копии'
        (Get-UpdateStage -Lines @('Восстановлено отсутствующих файлов: 2, скачано: 2, актуально (v10.4.216)')).Stage | Should -Be 'Установка завершена'
    }

    It 'Get-UpdateStage reads the download counter as a percent' {
        $info = Get-UpdateStage -Lines @('  Downloading mumu-ui.ps1 (3/13)...', '    mumu-ui.ps1 OK (120.4 KB)')
        $info.Stage | Should -Be 'Скачивание файлов'
        $info.Done | Should -Be 3
        $info.Total | Should -Be 13
        $info.Percent | Should -Be 15
        $info = Get-UpdateStage -Lines @('  Downloading mumu-ui.ps1 (1/4)...')
        $info.Percent | Should -Be 0
        $info = Get-UpdateStage -Lines @('  Downloading mumu-ui.ps1 (4/4)...')
        $info.Percent | Should -Be 75
    }

    It 'About window waits for the process before reading its log, and names the real source on a link error' {
        $region = $script:aboutRegion
        $wait = $region.IndexOf('$proc.Refresh()')
        $read = $region.IndexOf("`$out = ''")
        ($wait -gt 0 -and $read -gt $wait) | Should -BeTrue -Because 'the exit wait must run before the log is read'
        $region | Should -Match '\(L ''AboutNoConnection''\) -f \$triedLabel'
        $region | Should -Not -Match "'Нет связи с GitHub'"
    }

    It 'Get-UpdateStage returns English stage names when the UI language is en' {
        $script:CurrentLang = 'en'
        try {
            (Get-UpdateStage -Lines @()).Stage | Should -Be 'Checking for updates'
            (Get-UpdateStage -Lines @('  Downloading mumu-ui.ps1 (3/13)...')).Stage | Should -Be 'Downloading files'
            (Get-UpdateStage -Lines @('  Downloading from Layero (https://x) ...')).Stage | Should -Be 'Downloading from Layero'
            (Get-UpdateStage -Lines @('  Verifying downloaded files:')).Stage | Should -Be 'Verifying downloaded files'
            (Get-UpdateStage -Lines @('  Update complete!')).Stage | Should -Be 'Installation complete'
        } finally { $script:CurrentLang = 'ru' }
    }

    It 'About window captions exist in both languages' {
        $raw = [System.IO.File]::ReadAllText($script:uiPath)
        foreach ($k in @('AboutTitle', 'AboutVersion', 'AboutPingOk', 'AboutCheckUpdates', 'AboutUpdate', 'AboutUpdateLog', 'AboutWhatsNew', 'AboutNoConnection', 'AboutInstalledRestart', 'AboutUpdateFailed', 'AboutRetry', 'AboutCancelled')) {
            $n = ([regex]::Matches($raw, '(?m)^\s+' + $k + "\s*=\s*'")).Count
            $n | Should -Be 2 -Because "$k must be defined for ru and en"
        }
    }

    It 'About window uses localized strings for captions and statuses' {
        $region = $script:aboutRegion
        $region | Should -Match '\$dlg\.Title = L ''AboutTitle'''
        $region | Should -Match 'L ''AboutUpdateLog'''
        $region | Should -Match 'L ''AboutPingOk'''
        $region | Should -Match 'L ''AboutWhatsNewTitle'''
        $region | Should -Match 'L ''AboutInstalledRestart'''
        $region | Should -Match 'L ''AboutCheckUpdates'''
        $region | Should -Not -Match "'GitHub: доступен'"
        $region | Should -Not -Match "setState 'Проверяю"
    }

    It 'updater scripts write UTF-8 when the About window redirects their stdout' {
        $root = Split-Path -Parent $script:uiPath
        foreach ($name in @('mumu-menu.ps1', 'bootstrap-update.ps1')) {
            $raw = [System.IO.File]::ReadAllText((Join-Path $root $name))
            $raw | Should -Match 'IsOutputRedirected' -Because "$name must detect redirected stdout"
            $raw | Should -Match 'Console\]::OutputEncoding = New-Object System\.Text\.UTF8Encoding\(\$false\)' -Because "$name must switch the redirected stdout to UTF-8"
        }
    }

    It 'ConvertFrom-UiLogBytes decodes UTF-8, a mid-character tail, and the OEM code page' {
        $utf8 = [System.Text.Encoding]::UTF8.GetBytes('Проверка обновлений')
        ConvertFrom-UiLogBytes -Bytes $utf8 | Should -Be 'Проверка обновлений'
        ConvertFrom-UiLogBytes -Bytes ($utf8[1..($utf8.Length - 1)]) | Should -Be 'роверка обновлений'
        ConvertFrom-UiLogBytes -Bytes ([byte[]]@()) | Should -Be ''
        $oem = [System.Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage
        if ($oem -eq 866) {
            $cp866 = [System.Text.Encoding]::GetEncoding(866)
            ConvertFrom-UiLogBytes -Bytes ($cp866.GetBytes('Проверка обновлений')) | Should -Be 'Проверка обновлений'
        }
    }

    It 'About window decodes updater logs with ConvertFrom-UiLogBytes, not raw UTF-8' {
        $region = $script:aboutRegion
        $region | Should -Match 'ConvertFrom-UiLogBytes -Bytes \$buf'
        $region | Should -Not -Match 'Text\.Encoding\]::UTF8\.GetString'
        $region | Should -Not -Match 'new StreamReader\(\$fs'
    }
}


Describe 'mumu-ui.ps1 Save-InstanceMeta round-trip' {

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

        foreach ($fname in @('Write-UiError', 'Get-InstanceNote', 'Get-InstanceTags', 'Save-InstanceMeta')) {
            $fn = $ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $fname
            }, $true) | Select-Object -First 1
            if (-not $fn) { throw "$fname function not found" }
            . ([scriptblock]::Create($fn.Extent.Text))
        }

        $script:tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("mux-meta-" + [guid]::NewGuid())
        New-Item -ItemType Directory -Path $script:tempRoot -Force | Out-Null
        $script:SettingsFile = Join-Path $script:tempRoot 'mumu-ui.settings.json'
    }

    AfterAll {
        Remove-Item -LiteralPath $script:tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'does not throw and persists values when settings contain PSCustomObject Notes/Tags' {
        $json = '{"Language":"ru","Notes":{"0":"old note"},"Tags":{"0":["x"]}}'
        [System.IO.File]::WriteAllText($script:SettingsFile, $json, (New-Object System.Text.UTF8Encoding($false)))
        { Save-InstanceMeta -Index '0' -Note 'new note' -Tags @('a','b') } | Should -Not -Throw
        (Get-InstanceNote -Index '0') | Should -Be 'new note'
        @(Get-InstanceTags -Index '0') | Should -Be @('a','b')
    }

    It 'does not throw when Notes and Tags are null in settings' {
        $json = '{"Language":"ru","Notes":null,"Tags":null}'
        [System.IO.File]::WriteAllText($script:SettingsFile, $json, (New-Object System.Text.UTF8Encoding($false)))
        { Save-InstanceMeta -Index '1' -Note 'n1' -Tags @('t1') } | Should -Not -Throw
        (Get-InstanceNote -Index '1') | Should -Be 'n1'
        @(Get-InstanceTags -Index '1') | Should -Be @('t1')
    }

    It 'does not throw when settings file is missing' {
        Remove-Item -LiteralPath $script:SettingsFile -Force -ErrorAction SilentlyContinue
        { Save-InstanceMeta -Index '2' -Note 'n2' -Tags @() } | Should -Not -Throw
        (Get-InstanceNote -Index '2') | Should -Be 'n2'
    }
}
