# Pure helpers used by verify-network-bridge-ui.ps1 and its Pester tests.

function Get-BridgeInstanceIndices {
    param(
        [switch]$All,
        [string]$Instances = '',
        [string]$Index = '1',
        [string]$MuMuRoot = 'C:\Program Files\Netease\MuMuPlayer'
    )

    if ($All) {
        $found = @()
        $vms = Join-Path $MuMuRoot 'vms'
        if (Test-Path -LiteralPath $vms) {
            foreach ($dir in (Get-ChildItem -LiteralPath $vms -Directory -ErrorAction SilentlyContinue)) {
                if ($dir.Name -match '-(\d+)$') { $found += $Matches[1] }
            }
        }
        return @($found | Sort-Object -Unique)
    }

    if ($Instances) {
        return @($Instances -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    }

    return @($Index)
}

function Format-BridgeReport {
    param([object[]]$Results)

    $lines = @()
    $lines += 'Instance | Toggle UI | Toggle config | Adapter match | Result'
    foreach ($r in $Results) {
        $adapterMatch = if ($r.UiCard -eq $r.CfgCard) { 'yes' } else { 'no' }
        $status = if ($r.Ok) { 'OK' } else { 'FAIL' }
        $lines += ("{0} | {1} | {2} | {3} | {4}" -f $r.Index, $r.UiOpened, $r.CfgOpened, $adapterMatch, $status)
    }
    return $lines
}

function Get-BridgeExitCode {
    param([object[]]$Results)

    if (@($Results | Where-Object { -not $_.Ok }).Count -gt 0) { return 1 }
    return 0
}
