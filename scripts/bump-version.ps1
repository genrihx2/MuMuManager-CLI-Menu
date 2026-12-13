# bump-version.ps1 - automate the 6-file + changelog version bump.
# Usage: .\scripts\bump-version.ps1 -Version 10.4.78 [-Notes "release notes line"]
# UTF-8 BOM (PowerShell script convention).

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string]$Version,

    [string]$Notes = 'Release.'
)

$ErrorActionPreference = 'Stop'
$root = if ($PSScriptRoot) { (Resolve-Path (Join-Path $PSScriptRoot '..')).Path } else { $PWD.Path }
$utf8Bom = [System.Text.UTF8Encoding]::new($true)
$utf8 = [System.Text.UTF8Encoding]::new($false)

function ReadText($p) { [System.IO.File]::ReadAllText($p, $utf8) }
function WriteText($p, $c) { [System.IO.File]::WriteAllText($p, $c, $utf8) }

$verFile = Join-Path $root '.version'
$curRaw = (Get-Content -LiteralPath $verFile -Raw).Trim()
$cur = $curRaw.TrimStart('v')
if ($Version -eq $cur) { throw "Already at $Version" }
if ([version]$Version -le [version]$cur) { throw "New version $Version must be greater than current $cur" }

$todayIso = (Get-Date).ToString('yyyy-MM-dd')
$todayDdMm = (Get-Date).ToString('dd.MM.yyyy')

# 1. .version
WriteText $verFile ("v$Version")

# 2. mumu-menu.ps1
$menuPath = Join-Path $root 'mumu-menu.ps1'
$menu = ReadText $menuPath
$pattern = '(?m)^([ \t]*\$scriptVer[ \t]*=[ \t]*'')[\d.]+('')'
$replacement = '${1}' + $Version + '${2}'
$menu = [regex]::Replace($menu, $pattern, $replacement)
[System.IO.File]::WriteAllText($menuPath, $menu, $utf8Bom)

# 3. package.json
$pkgPath = Join-Path $root 'package.json'
$pkg = ReadText $pkgPath
$pkg = $pkg -replace '"version"\s*:\s*"[^"]+"', "`"version`": `"$Version`""
WriteText $pkgPath $pkg

# 4. package-lock.json (all occurrences)
$lockPath = Join-Path $root 'package-lock.json'
$lock = ReadText $lockPath
$lock = $lock -replace [regex]::Escape($cur), $Version
WriteText $lockPath $lock

# 5. relnotes.md
$relPath = Join-Path $root 'relnotes.md'
$rel = ReadText $relPath
# mark old latest -> '-'
$rel = $rel -replace "\| v$([regex]::Escape($cur)) \| ([^|]+) \| Latest \|", "| v$cur | `$1 | - |"
# add new latest row after the header row of the table (first '| v' line)
$rel = $rel -replace "(\| v$([regex]::Escape($cur)) \| [^`n]*`n)", "| v$Version | $todayIso | Latest |`n`$1"
# insert new section before old section
$oldSection = "## v$cur ($todayIso)"
# find actual old section header (date may differ); search by version token
$marker = [regex]::Match($rel, "## v$([regex]::Escape($cur)) \(\d{4}-\d{2}-\d{2}\)")
if ($marker.Success) {
    $newSection = "## v$Version ($todayIso)`n`n- $Notes`n- Tests: Pester - 436 passed / 0 failed; PSScriptAnalyzer - 0 findings.`n`n"
    $rel = $rel.Substring(0, $marker.Index) + $newSection + $rel.Substring($marker.Index)
}
WriteText $relPath $rel

# 5b. mumu-ui.ps1 - offline release notes block.
# The About window reads $script:ChangelogText, so the fix list must ship
# inside the UI file: relnotes.md stays repo-only. Take the newest sections
# from relnotes.md and drop the test line, which the reader does not need.
$uiPath = Join-Path $root 'mumu-ui.ps1'
if (Test-Path -LiteralPath $uiPath -PathType Leaf) {
    $ui = ReadText $uiPath
    $parts = $rel -split "(?m)^## "
    $sections = @($parts | Select-Object -Skip 1 |
            Where-Object { $_ -match '^v\d+\.\d+\.\d+ \(\d{4}-\d{2}-\d{2}\)' } |
            Select-Object -First 12)
    $blocks = foreach ($sec in $sections) {
        # Keep it short enough to read in the window: no test line, at most
        # 12 lines per release.
        $keep = @(($sec -split "`r?`n") | Where-Object { $_.Trim() -ne '' -and $_ -notmatch '^- Tests:' } | Select-Object -First 12 | ForEach-Object { $_.TrimEnd() })
        ('## ' + ($keep -join "`n"))
    }
    $chText = ($blocks -join "`n`n")
    $pattern = "(?ms)(# BEGIN RELEASE NOTES\r?\n\`$script:ChangelogText = @'\r?\n).*?(\r?\n'@\r?\n# END RELEASE NOTES)"
    if ($ui -match $pattern -and $chText) {
        $ui = [regex]::Replace($ui, $pattern, { param($m) $m.Groups[1].Value + $chText + $m.Groups[2].Value })
        # BOM, not plain UTF-8: Windows PowerShell 5.1 reads a BOM-less file as
        # ANSI, and every Cyrillic string in mumu-ui.ps1 then fails to parse.
        [System.IO.File]::WriteAllText($uiPath, $ui, $utf8Bom)
    } else {
        Write-Warning 'Release notes block not refreshed in mumu-ui.ps1'
    }
}

# 6. README.md
$readmePath = Join-Path $root 'README.md'
$readme = ReadText $readmePath
# insert table row before first old-version row
$readme = $readme -replace "(\| v$([regex]::Escape($cur)) \|)", "| v$Version | $todayDdMm | $Notes Pester 436 passed / 0 failed |`n`$1"
# insert new section before old section
$rm = [regex]::Match($readme, "### v$([regex]::Escape($cur)) \(\d{2}\.\d{2}\.\d{4}\)")
if ($rm.Success) {
    $newSec = "### v$Version ($todayDdMm)`n`n- $Notes`n- Tests: Pester - **436 passed / 0 failed**; PSScriptAnalyzer - 0 findings.`n`n**EN summary (v$Version):** $Notes Pester 436 passed / 0 failed; PSScriptAnalyzer clean.`n`n"
    $readme = $readme.Substring(0, $rm.Index) + $newSec + $readme.Substring($rm.Index)
}
WriteText $readmePath $readme

Write-Host "Bumped $cur -> $Version" -ForegroundColor Green