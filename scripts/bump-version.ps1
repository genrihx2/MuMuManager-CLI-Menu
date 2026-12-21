#requires -Version 5.1
<#
.SYNOPSIS
    Bumps the release version in all version sources, then checks the result.

.DESCRIPTION
    Updates these files in one step:
      - .version                        (vX.Y.Z)
      - mumu-menu.ps1                   ($scriptVer = 'X.Y.Z')
      - relnotes.md                     (new ## vX.Y.Z section and table row)
      - README.md                       (new ### vX.Y.Z section and table row)
      - package.json                    (version)
      - package-lock.json               (root version and packages[""].version)
    Every file is read and validated before any write happens, so a missing
    marker stops the run without half-bumped files.

    After the writes the script runs tests/test-changelog-sync.ps1 with the
    same PowerShell engine and exits with its exit code.

.PARAMETER Version
    New version in X.Y.Z form (a leading v is accepted).

.PARAMETER Notes
    Short changelog line for the new release. It goes into README.md and
    relnotes.md. Must be one line.

.EXAMPLE
    pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/bump-version.ps1 -Version 10.4.138 -Notes "Fix: example change"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Version,

    [string]$Notes = 'Release.'
)

$ErrorActionPreference = 'Stop'

$Version = $Version.Trim()
if ($Version.StartsWith('v') -or $Version.StartsWith('V')) { $Version = $Version.Substring(1) }
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "Invalid version '$Version': expected X.Y.Z" }
if ($Notes -match '[\r\n]') { throw '-Notes must be a single line' }

$root = Split-Path -Parent $PSScriptRoot
$pathVersion = Join-Path $root '.version'
$pathMenu    = Join-Path $root 'mumu-menu.ps1'
$pathRel     = Join-Path $root 'relnotes.md'
$pathReadme  = Join-Path $root 'README.md'
$pathPkg     = Join-Path $root 'package.json'
$pathLock    = Join-Path $root 'package-lock.json'

foreach ($p in @($pathVersion, $pathMenu, $pathRel, $pathReadme, $pathPkg, $pathLock)) {
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "File not found: $p" }
}

function Read-Utf8Text {
    param([string]$Path)
    return [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
}

function Test-HasBom {
    param([string]$Path)
    $b = [System.IO.File]::ReadAllBytes($Path)
    return ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
}

function Write-Utf8Text {
    param([string]$Path, [string]$Text, [bool]$Bom)
    $enc = New-Object System.Text.UTF8Encoding -ArgumentList $Bom
    [System.IO.File]::WriteAllText($Path, $Text, $enc)
}

function Get-Newline {
    param([string]$Text)
    if ($Text.Contains("`r`n")) { return "`r`n" }
    return "`n"
}

$curRaw = (Read-Utf8Text $pathVersion).Trim()
if ($curRaw -notmatch '^v?(\d+\.\d+\.\d+)$') { throw "Unexpected content in .version: '$curRaw'" }
$cur = $Matches[1]
if ($Version -eq $cur) { throw "Already at $Version" }
if ([version]$Version -le [version]$cur) { throw "New version $Version must be greater than current $cur" }

$todayIso  = (Get-Date).ToString('yyyy-MM-dd')
$todayDot  = (Get-Date).ToString('dd.MM.yyyy')

# --- 1. mumu-menu.ps1 ($scriptVer) ---
$menuText = Read-Utf8Text $pathMenu
$rxMenu = New-Object System.Text.RegularExpressions.Regex ('(?m)^([ \t]*\$scriptVer[ \t]*=[ \t]*'')[0-9]+\.[0-9]+\.[0-9]+('')')
if (-not $rxMenu.IsMatch($menuText)) { throw "mumu-menu.ps1: no `$scriptVer = 'X.Y.Z' line found" }
$menuNew = $rxMenu.Replace($menuText, '${1}' + $Version + '${2}', 1)
$menuBom = Test-HasBom $pathMenu

# --- 2. package.json ---
$pkgText = Read-Utf8Text $pathPkg
$rxPkg = New-Object System.Text.RegularExpressions.Regex ('"version"\s*:\s*"' + [regex]::Escape($cur) + '"')
if (-not $rxPkg.IsMatch($pkgText)) { throw "package.json: no `"version`": `"$cur`" field found" }
$pkgNew = $rxPkg.Replace($pkgText, '"version": "' + $Version + '"', 1)

# --- 3. package-lock.json (top-level version + packages[""].version) ---
$lockText = Read-Utf8Text $pathLock
$rxLock = New-Object System.Text.RegularExpressions.Regex ('"version"\s*:\s*"' + [regex]::Escape($cur) + '"')
if ($rxLock.Matches($lockText).Count -lt 2) {
    throw "package-lock.json: expected at least 2 `"version`": `"$cur`" fields (root and packages[""`"])"
}
$lockNew = $rxLock.Replace($lockText, '"version": "' + $Version + '"', 2)

# --- 4. README.md (### vX.Y.Z section + changelog table row) ---
$readmeText = Read-Utf8Text $pathReadme
$nlReadme = Get-Newline $readmeText
$rxReadmeRow = New-Object System.Text.RegularExpressions.Regex ('(?m)^\|\s*v' + [regex]::Escape($cur) + '\s*\|')
$rxReadmeSec = New-Object System.Text.RegularExpressions.Regex ('(?m)^###\s+v' + [regex]::Escape($cur) + '\b')
$mRow = $rxReadmeRow.Match($readmeText)
$mSec = $rxReadmeSec.Match($readmeText)
if (-not $mRow.Success) { throw "README.md: no changelog table row for v$cur" }
if (-not $mSec.Success) { throw "README.md: no changelog section for v$cur (### v$cur)" }
$tableNotes = $Notes.Replace('|', '\|')
$rowLine = '| v' + $Version + ' | ' + $todayDot + ' | ' + $tableNotes + ' |' + $nlReadme
$sectionReadme = '### v' + $Version + ' (' + $todayDot + ')' + $nlReadme + $nlReadme +
    '- ' + $Notes + $nlReadme + $nlReadme +
    '**EN summary (v' + $Version + '):** ' + $Notes + $nlReadme + $nlReadme
# Insert at the larger offset first so the smaller offset stays valid.
$readmeNew = $readmeText
if ($mSec.Index -ge $mRow.Index) {
    $readmeNew = $readmeNew.Insert($mSec.Index, $sectionReadme)
    $readmeNew = $readmeNew.Insert($mRow.Index, $rowLine)
} else {
    $readmeNew = $readmeNew.Insert($mRow.Index, $rowLine)
    $readmeNew = $readmeNew.Insert($mSec.Index, $sectionReadme)
}
$readmeBom = Test-HasBom $pathReadme

# --- 5. relnotes.md (## vX.Y.Z section + table row) ---
$relText = Read-Utf8Text $pathRel
$nlRel = Get-Newline $relText
$rxRelRow = New-Object System.Text.RegularExpressions.Regex ('(?m)^\|\s*v' + [regex]::Escape($cur) + '\s*\|')
$rxRelSec = New-Object System.Text.RegularExpressions.Regex ('(?m)^##\s+v' + [regex]::Escape($cur) + '\b')
$mRelSec = $rxRelSec.Match($relText)
if (-not $mRelSec.Success) { throw "relnotes.md: no section for v$cur (## v$cur)" }
$sectionRel = '## v' + $Version + ' (' + $todayIso + ')' + $nlRel + $nlRel + '- ' + $Notes + $nlRel + $nlRel
$relNew = $relText
$mRelSec = $rxRelSec.Match($relNew)
$relNew = $relNew.Insert($mRelSec.Index, $sectionRel)
# Keep the top table in sync: demote an old "Latest" cell and add the new row.
$rxRelTableRow = New-Object System.Text.RegularExpressions.Regex ('(?m)^\|\s*v\d+\.\d+\.\d+\s*\|')
$mRelRow = $rxRelTableRow.Match($relNew)
if ($mRelRow.Success) {
    $rxLatest = New-Object System.Text.RegularExpressions.Regex ('\|\s*Latest\s*\|')
    $relNew = $rxLatest.Replace($relNew, '| - |')
    $mRelRow = $rxRelTableRow.Match($relNew)
    $relNew = $relNew.Insert($mRelRow.Index, '| v' + $Version + ' | ' + $todayIso + ' | Latest |' + $nlRel)
}
$relBom = Test-HasBom $pathRel

# --- All checks passed: write the files ---
$utf8NoBom = New-Object System.Text.UTF8Encoding -ArgumentList $false
[System.IO.File]::WriteAllText($pathVersion, "v$Version`n", $utf8NoBom)
Write-Utf8Text $pathMenu $menuNew $menuBom
Write-Utf8Text $pathPkg $pkgNew $false
Write-Utf8Text $pathLock $lockNew $false
Write-Utf8Text $pathReadme $readmeNew $readmeBom
Write-Utf8Text $pathRel $relNew $relBom

Write-Host "Bumped $cur -> $Version in .version, mumu-menu.ps1, relnotes.md, README.md, package.json, package-lock.json" -ForegroundColor Green

# --- 6. Run the changelog consistency check with the same engine ---
$checkPath = Join-Path $root 'tests/test-changelog-sync.ps1'
if (-not (Test-Path -LiteralPath $checkPath -PathType Leaf)) { throw "Check script not found: $checkPath" }
$engine = (Get-Process -Id $PID).Path
$engineArgs = @('-NoProfile')
if ($PSVersionTable.PSEdition -ne 'Core') { $engineArgs += @('-ExecutionPolicy', 'Bypass') }
$engineArgs += @('-File', $checkPath)
& $engine @engineArgs
$checkExit = $LASTEXITCODE
if ($checkExit -ne 0) {
    Write-Host "Changelog sync check FAILED (exit $checkExit). Review the files before commit." -ForegroundColor Red
    exit $checkExit
}
Write-Host 'Version bump complete and changelog sync check passed.' -ForegroundColor Green
exit 0
