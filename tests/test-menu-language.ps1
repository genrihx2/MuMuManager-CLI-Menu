# Pester tests for the console menu language layer (mumu-menu.ps1):
# T / Get-MenuLanguage and Russian captions of the main menu screen.
Describe 'mumu-menu.ps1 language layer' {
    BeforeAll {
        $candidates = @()
        if ($PSScriptRoot) { $candidates += (Join-Path (Split-Path -Parent $PSScriptRoot) 'mumu-menu.ps1') }
        $candidates += (Join-Path (Get-Location).Path 'mumu-menu.ps1')
        $script:menuPath = $null
        foreach ($cand in $candidates) {
            if ($cand -and (Test-Path -LiteralPath $cand)) { $script:menuPath = (Resolve-Path -LiteralPath $cand).Path; break }
        }
        if (-not $script:menuPath) { throw 'mumu-menu.ps1 not found' }

        $script:src = [System.IO.File]::ReadAllText($script:menuPath)
        $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($script:src, [ref]$null, [ref]$errs)
        if ($errs -and $errs.Count) { throw "mumu-menu.ps1 has syntax errors: $($errs[0].Message)" }

        foreach ($fname in @('Get-MenuLanguage', 'T')) {
            $fn = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fname }, $true) | Select-Object -First 1
            if (-not $fn) { throw "$fname function not found" }
            . ([scriptblock]::Create($fn.Extent.Text))
        }
        $m = [regex]::Match($script:src, '(?ms)^\$script:MenuRuPairs = @\((.*?)^\)')
        if (-not $m.Success) { throw 'MenuRuPairs list not found' }
        $script:MenuRu = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::Ordinal)
        $script:MenuRuKeys = New-Object 'System.Collections.Generic.List[string]'
        foreach ($p in [regex]::Matches($m.Groups[1].Value, "(?m)^\s*@\('((?:[^']|'')*)', '((?:[^']|'')*)'\)\s*(?:#.*)?$")) {
            $key = $p.Groups[1].Value.Replace("''", "'")
            $script:MenuRu[$key] = $p.Groups[2].Value.Replace("''", "'")
            $script:MenuRuKeys.Add($key)
        }
        if ($script:MenuRu.Count -lt 200) { throw 'MenuRu dictionary is too small' }
        $script:duplicateKeys = @($script:MenuRuKeys | Group-Object -CaseSensitive | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name })

        $script:tempRoot = Join-Path ([IO.Path]::GetTempPath()) "menu-lang-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $script:tempRoot -Force | Out-Null
    }

    AfterAll {
        Remove-Item -LiteralPath $script:tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'Get-MenuLanguage reads en from the UI settings file' {
        $f = Join-Path $script:tempRoot 'en.json'
        [IO.File]::WriteAllText($f, '{"Language":"en"}')
        Get-MenuLanguage -SettingsPath $f -SystemLocale 'ru-RU' | Should -Be 'en'
    }

    It 'Get-MenuLanguage returns ru for ru, a missing file and broken JSON with a Russian locale' {
        $f = Join-Path $script:tempRoot 'ru.json'
        [IO.File]::WriteAllText($f, '{"Language":"ru"}')
        Get-MenuLanguage -SettingsPath $f -SystemLocale 'en-US' | Should -Be 'ru'
        Get-MenuLanguage -SettingsPath (Join-Path $script:tempRoot 'missing.json') -SystemLocale 'ru-RU' | Should -Be 'ru'
        $bad = Join-Path $script:tempRoot 'bad.json'
        [IO.File]::WriteAllText($bad, '{not json')
        Get-MenuLanguage -SettingsPath $bad -SystemLocale 'ru-RU' | Should -Be 'ru'
    }

    It 'Get-MenuLanguage follows the Windows locale when settings are absent' {
        $missing = Join-Path $script:tempRoot 'no-settings.json'
        Get-MenuLanguage -SettingsPath $missing -SystemLocale 'ru-RU' | Should -Be 'ru'
        Get-MenuLanguage -SettingsPath $missing -SystemLocale 'ru' | Should -Be 'ru'
        Get-MenuLanguage -SettingsPath $missing -SystemLocale 'en-US' | Should -Be 'en'
        Get-MenuLanguage -SettingsPath $missing -SystemLocale 'de-DE' | Should -Be 'en'
        Get-MenuLanguage -SettingsPath $missing -SystemLocale '' | Should -BeIn @('ru', 'en')
    }

    It 'T translates in Russian mode and passes English and unknown text through' {
        $script:MenuLang = 'ru'
        T 'Emulator Control' | Should -Be 'Управление эмулятором'
        T 'No such caption' | Should -Be 'No such caption'
        $script:MenuLang = 'en'
        T 'Emulator Control' | Should -Be 'Emulator Control'
        $script:MenuLang = 'ru'
    }

    It 'T keeps leading and trailing spaces and the original for unknown text' {
        $script:MenuLang = 'ru'
        T "    ● Creating instance..." | Should -Be '    ● Создаю инстанс...'
        T '  Some unknown line  ' | Should -Be '  Some unknown line  '
        ((T 'instance {0}') -f 2) | Should -Be 'инстанс 2'
        ((T 'Instance {0}') -f 2) | Should -Be 'Инстанс 2'
        $script:MenuLang = 'ru'
    }

    It 'screens for launch, apps, settings, restore and backups have Russian captions' {
        $script:MenuLang = 'ru'
        T 'Launch emulator:' | Should -Be 'Запуск эмулятора:'
        T 'ALREADY RUNNING ✓' | Should -Be 'УЖЕ ЗАПУЩЕН ✓'
        T 'ALREADY STOPPED ○' | Should -Be 'УЖЕ ОСТАНОВЛЕН ○'
        T 'Emulator is not running. Start it now? (Y/n)' | Should -Be 'Эмулятор не запущен. Запустить сейчас? (Y/n)'
        T 'Installed apps' | Should -Be 'Установленные приложения'
        T 'Writable settings' | Should -Be 'Настройки для записи'
        T 'Restored customer_config.json from backup.' | Should -Be 'customer_config.json восстановлен из резервной копии.'
        T 'Auto (recommended)' | Should -Be 'Авто (рекомендуется)'
        T 'Yes' | Should -Be 'Yes'
    }

    It 'Write-Host wrapper exists, delegates to the real cmdlet and translates through T' {
        $ast2 = [System.Management.Automation.Language.Parser]::ParseInput($script:src, [ref]$null, [ref]$null)
        $fn = $ast2.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Write-Host' }, $true) | Select-Object -First 1
        $fn | Should -Not -BeNullOrEmpty
        $fn.Extent.Text | Should -Match 'Microsoft\.PowerShell\.Utility\\Write-Host'
        $fn.Extent.Text | Should -Match 'T \$Object'
        $script:MenuLang = 'ru'
        T 'Shutdown emulator:' | Should -Be 'Остановка эмулятора:'
    }

    It 'every T literal in mumu-menu.ps1 has a dictionary pair' {
        $missing = @()
        foreach ($pat in @(
            "(?<![A-Za-z0-9_\$])T\s+'((?:[^']|'')*)'",
            '(?<![A-Za-z0-9_$])T\s+"((?:[^"]|"")*)"'
        )) {
            foreach ($m in [regex]::Matches($script:src, $pat)) {
                $key = $m.Groups[1].Value
                if ($pat -match "'") { $key = $key -replace "''", "'" } else { $key = $key -replace '""', '"' }
                if (-not $script:MenuRu.ContainsKey($key)) { $missing += $key }
            }
        }
        $missing = @($missing | Sort-Object -Unique)
        if ($missing.Count -gt 0) {
            Write-Host "MISSING DICTIONARY PAIRS:" -ForegroundColor Red
            $missing | ForEach-Object { Write-Host "  $_" -ForegroundColor Red }
        }
        $missing.Count | Should -Be 0 -Because 'every T literal must have a dictionary pair'
    }

    It 'no static UI string is written without T' {
        $unwrapped = @()
        foreach ($pat in @(
            "Write-Host\s+'([^']+)'",
            "Read-Host\s+'([^']+)'",
            'Write-Host\s+"([^"]+)"',
            'Read-Host\s+"([^"]+)"'
        )) {
            foreach ($m in [regex]::Matches($script:src, $pat)) {
                $s = $m.Groups[1].Value
                if ($s.Trim() -eq '') { continue }
                # Dynamic (variable) double-quoted strings are not flagged here:
                # they are the remaining manual-translation work, not a regression.
                if ($pat -match '"' -and $s -match '\$') { continue }
                $unwrapped += $s
            }
        }
        $unwrapped = @($unwrapped | Sort-Object -Unique)
        if ($unwrapped.Count -gt 0) {
            Write-Host "UNWRAPPED UI STRINGS:" -ForegroundColor Red
            $unwrapped | ForEach-Object { Write-Host "  $_" -ForegroundColor Red }
        }
        $unwrapped.Count | Should -Be 0 -Because 'static UI strings must be wrapped in T'
    }

    It 'MenuRuPairs has no duplicate keys' {
        if ($script:duplicateKeys.Count -gt 0) {
            Write-Host "DUPLICATE DICTIONARY KEYS:" -ForegroundColor Red
            $script:duplicateKeys | ForEach-Object { Write-Host "  $_" -ForegroundColor Red }
        }
        $script:duplicateKeys.Count | Should -Be 0 -Because 'a duplicate key silently overwrites the earlier translation'
    }

    It 'MenuRuPairs has no empty translations' {
        $empty = @($script:MenuRu.Keys | Where-Object { $_.Trim() -ne '' -and ([string]$script:MenuRu[$_]).Trim() -eq '' } | Sort-Object)
        if ($empty.Count -gt 0) {
            Write-Host "EMPTY TRANSLATIONS:" -ForegroundColor Red
            $empty | ForEach-Object { Write-Host "  $_" -ForegroundColor Red }
        }
        $empty.Count | Should -Be 0 -Because 'an empty translation makes the menu show a blank line'
    }

    It 'every main menu item and group title has a Russian caption' {
        $start = $script:src.IndexOf('function Show-Menu {')
        $end = $script:src.IndexOf('function ', $start + 10)
        $region = if ($end -gt $start) { $script:src.Substring($start, $end - $start) } else { $script:src.Substring($start) }
        $script:MenuLang = 'ru'
        $missing = @()
        foreach ($m in [regex]::Matches($region, "'\[[^\]]+\]\s+([^']+)'")) {
            $cap = $m.Groups[1].Value
            if ((T $cap) -eq $cap) { $missing += $cap }
        }
        foreach ($m in [regex]::Matches($region, "Title = '([^']+)'")) {
            $cap = $m.Groups[1].Value
            if ((T $cap) -eq $cap) { $missing += $cap }
        }
        $missing.Count | Should -Be 0 -Because ('no Russian caption for: ' + ($missing -join '; '))
    }
}
