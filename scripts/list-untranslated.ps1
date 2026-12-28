<#
.SYNOPSIS
    Lists dynamic UI strings in mumu-menu.ps1 that are not yet wrapped in T.

.DESCRIPTION
    Dynamic strings contain variables ($). They cannot be auto-checked like
    static strings, so this script prints them for manual translation.
    Each line is a candidate Write-Host/Read-Host string. Wrap it with
    T '... {0}' -f ... and add a dictionary pair.

.EXAMPLE
    pwsh -NoProfile -File scripts/list-untranslated.ps1
#>
[CmdletBinding()]
param(
    [string]$Path = (Join-Path (Split-Path -Parent $PSScriptRoot) 'mumu-menu.ps1')
)

$ErrorActionPreference = 'Stop'
$text = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)

$pattern = '(?m)(?:Write-Host|Read-Host)\s+"([^"]*\$[^"]*)"'
$matches = [regex]::Matches($text, $pattern)

$items = $matches |
    ForEach-Object { $_.Groups[1].Value } |
    Sort-Object -Unique

Write-Host "Untranslated dynamic UI strings: $($items.Count)"
$items | ForEach-Object { Write-Host $_ }
