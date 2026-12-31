#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

Describe 'mumu-ui.ps1 localization completeness' {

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

        $script:raw = [System.IO.File]::ReadAllText($script:uiPath)

        # Used keys: L 'Key' / L "Key"
        $used = [System.Collections.Generic.SortedSet[string]]::new()
        foreach ($m in [regex]::Matches($script:raw, "\bL\s+['""]([^'""]+)['""]")) {
            [void]$used.Add($m.Groups[1].Value)
        }
        # Used keys passed to Add-DeviceLog -Key 'Key'
        foreach ($m in [regex]::Matches($script:raw, "Add-DeviceLog[^)]*-Key\s+['""]([^'""]+)['""]")) {
            [void]$used.Add($m.Groups[1].Value)
        }
        $script:usedKeys = $used

        $ruStart = $script:raw.IndexOf('  ru = @{')
        $enStart = $script:raw.IndexOf('  en = @{')
        $lFunc   = $script:raw.IndexOf('function global:L {')
        if ($lFunc -lt 0) { $lFunc = $script:raw.IndexOf('function L {') }
        $ruBlock = $script:raw.Substring($ruStart, $enStart - $ruStart)
        $enBlock = $script:raw.Substring($enStart, $lFunc - $enStart)

        function Get-DefinedKeys($block) {
            $keys = [System.Collections.Generic.SortedSet[string]]::new()
            foreach ($line in ($block -split "`n")) {
                if ($line -match '^\s{4}([A-Za-z0-9_]+)\s*=\s*') {
                    [void]$keys.Add($Matches[1])
                }
            }
            return $keys
        }
        $script:ruKeys = Get-DefinedKeys $ruBlock
        $script:enKeys = Get-DefinedKeys $enBlock
    }

    It 'every key used via L() or Add-DeviceLog -Key exists in ru' {
        $missing = @($script:usedKeys | Where-Object { -not $script:ruKeys.Contains($_) })
        $missing | Should -BeNullOrEmpty
    }

    It 'every key used via L() or Add-DeviceLog -Key exists in en' {
        $missing = @($script:usedKeys | Where-Object { -not $script:enKeys.Contains($_) })
        $missing | Should -BeNullOrEmpty
    }

    It 'ru and en define the same key set' {
        $onlyRu = @($script:ruKeys | Where-Object { -not $script:enKeys.Contains($_) })
        $onlyEn = @($script:enKeys | Where-Object { -not $script:ruKeys.Contains($_) })
        ($onlyRu.Count + $onlyEn.Count) | Should -Be 0
    }

    It 'ru and en have no empty translation values' {
        $empty = @()
        foreach ($pair in @(@('ru', $ruBlock), @('en', $enBlock))) {
            foreach ($m in [regex]::Matches($pair[1], "(?m)^\s{4}([A-Za-z0-9_]+)\s*=\s*(.*)$")) {
                $val = $m.Groups[2].Value.Trim()
                if ($val -eq "''" -or $val -eq '""' -or $val -eq "' '" -or $val -eq '" "') {
                    $empty += ("{0}.{1}" -f $pair[0], $m.Groups[1].Value)
                }
            }
        }
        $empty | Should -BeNullOrEmpty -Because 'an empty translation makes the UI show a blank label'
    }

    It 'new hardcoded visible UI strings are not added' {
        $found = [System.Collections.Generic.SortedSet[string]]::new()
        foreach ($m in [regex]::Matches($script:raw, '\b(?:Text|Content|Header|ToolTip)="([^"{][^"]*\p{L}[^"]*)"')) {
            [void]$found.Add($m.Groups[1].Value)
        }
        foreach ($pat in @(
            '\.(?:Text|Content|Header|ToolTip|Title)\s*=\s*([''"])([^''"]*\p{L}[^''"]*)\1',
            'MessageBox\]::Show\(\s*([''"])(.*?)\1',
            '(?:Add-DeviceLog(?:\s+-Text)?|Set-Status)\s+([''"])([^''"]*\p{L}[^''"]*)\1'
        )) {
            foreach ($m in [regex]::Matches($script:raw, $pat)) {
                [void]$found.Add($m.Groups[2].Value)
            }
        }

        $baselinePath = Join-Path $PSScriptRoot 'localization-ui-hardcoded-baseline.json'
        if (-not (Test-Path -LiteralPath $baselinePath -PathType Leaf)) {
            throw "Hardcoded-string baseline not found: $baselinePath"
        }
        $baseline = @((Get-Content -LiteralPath $baselinePath -Raw -Encoding UTF8 | ConvertFrom-Json).uiHardcoded)
        $new = @($found | Where-Object { $baseline -notcontains $_ } | Sort-Object -Unique)
        if ($new.Count -gt 0) {
            Write-Host 'NEW HARDCODED UI STRINGS (use L and add a LangStrings key):' -ForegroundColor Red
            $new | ForEach-Object { Write-Host ("  $_") -ForegroundColor Red }
        }
        $new | Should -BeNullOrEmpty -Because 'visible UI text must come from LangStrings through L'
    }
}
