# Local emulation of the GitLab API (self-hosted) for offline update tests.
#
# Serves the small subset of the GitLab v4 API that bootstrap-update.ps1 uses:
#   GET /api/v4/projects/<id>                              -> { default_branch }
#   GET /api/v4/projects/<id>/repository/tags              -> [ { name } ]
#   GET /api/v4/projects/<id>/repository/files/<path>/raw  -> file bytes
#
# Data layout of -RepoDir:
#   tags.txt            optional, one tag per line, newest first
#   default_branch.txt  optional, branch name (default: main)
#   files/              repository content served for any ref
#
# -Token requires the PRIVATE-TOKEN header to match.
# Run: pwsh -NoProfile -File tests/mock-gitlab.ps1 -RepoDir <dir> -Port 8765
param(
    [Parameter(Mandatory = $true)][string]$RepoDir,
    [int]$Port = 0,
    [string]$PortFile = '',
    [string]$Token = '',
    [string]$Project = '',
    [int]$MaxRequests = 0
)

$ErrorActionPreference = 'Stop'
$filesDir = Join-Path $RepoDir 'files'
$tagFile = Join-Path $RepoDir 'tags.txt'
$branchFile = Join-Path $RepoDir 'default_branch.txt'

$tags = @()
if (Test-Path -LiteralPath $tagFile -PathType Leaf) {
    $tags = @(Get-Content -LiteralPath $tagFile | Where-Object { $_.Trim() } | ForEach-Object { $_.Trim() })
}
$defaultBranch = 'main'
if (Test-Path -LiteralPath $branchFile -PathType Leaf) {
    $defaultBranch = (Get-Content -LiteralPath $branchFile -Raw).Trim()
    if (-not $defaultBranch) { $defaultBranch = 'main' }
}

function Send-Response {
    param($Stream, [int]$Status, [string]$Reason, [byte[]]$Body, [string]$ContentType = 'application/json')
    $head = "HTTP/1.1 $Status $Reason`r`nContent-Type: $ContentType`r`nContent-Length: $($Body.Length)`r`nConnection: close`r`n`r`n"
    $headBytes = [System.Text.Encoding]::ASCII.GetBytes($head)
    $Stream.Write($headBytes, 0, $headBytes.Length)
    if ($Body.Length -gt 0) { $Stream.Write($Body, 0, $Body.Length) }
    $Stream.Flush()
}

$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $Port)
$listener.Start()
try {
    $actualPort = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
    if ($PortFile) { [System.IO.File]::WriteAllText($PortFile, [string]$actualPort) }
    Write-Host "mock-gitlab listening on http://127.0.0.1:$actualPort" # DevSkim: ignore DS162092
    $served = 0
    while ($true) {
        $client = $listener.AcceptTcpClient()
        try {
            $stream = $client.GetStream()
            $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::ASCII, $false, 4096, $true)
            $requestLine = $reader.ReadLine()
            if (-not $requestLine) { continue }
            $headers = @{}
            while ($true) {
                $line = $reader.ReadLine()
                if (-not $line) { break }
                $i = $line.IndexOf(':')
                if ($i -gt 0) { $headers[$line.Substring(0, $i).Trim().ToLowerInvariant()] = $line.Substring($i + 1).Trim() }
            }
            $json = { param($obj) ,([System.Text.Encoding]::UTF8.GetBytes(($obj | ConvertTo-Json -Depth 5 -Compress))) }
            $status = 200; $reason = 'OK'; $body = [byte[]]@(); $ctype = 'application/json'
            if ($Token -and ($headers['private-token'] -ne $Token)) {
                $status = 401; $reason = 'Unauthorized'
                $body = & $json @{ message = '401 Unauthorized' }
            } else {
                $parts = $requestLine -split ' '
                $target = if ($parts.Count -ge 2) { $parts[1] } else { '/' }
                $q = $target.IndexOf('?')
                if ($q -ge 0) { $target = $target.Substring(0, $q) }
                if ($target -match '^/api/v4/projects/([^/]+)(/.*)?$') {
                    $proj = [uri]::UnescapeDataString($Matches[1]).Trim('/')
                    $rest = if ($Matches[2]) { $Matches[2] } else { '' }
                    if ($Project -and ($proj -ne $Project.Trim('/'))) {
                        $status = 404; $reason = 'Not Found'
                        $body = & $json @{ message = '404 Project Not Found' }
                    } elseif ($rest -eq '' -or $rest -eq '/') {
                        $body = & $json @{ id = $proj; default_branch = $defaultBranch }
                    } elseif ($rest -eq '/repository/tags') {
                        $list = @($tags | ForEach-Object { @{ name = $_ } })
                        $body = & $json ([object[]]$list)
                    } elseif ($rest -match '^/repository/files/(.+)/raw/?$') {
                        $rel = [uri]::UnescapeDataString($Matches[1])
                        $full = [System.IO.Path]::GetFullPath((Join-Path $filesDir $rel))
                        $rootFull = [System.IO.Path]::GetFullPath($filesDir)
                        if ($full.StartsWith($rootFull, [System.StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $full -PathType Leaf)) {
                            $body = [System.IO.File]::ReadAllBytes($full)
                            $ctype = 'application/octet-stream'
                        } else {
                            $status = 404; $reason = 'Not Found'
                            $body = & $json @{ message = '404 File Not Found' }
                        }
                    } else {
                        $status = 404; $reason = 'Not Found'
                        $body = & $json @{ message = '404 Not Found' }
                    }
                } else {
                    $status = 404; $reason = 'Not Found'
                    $body = & $json @{ message = '404 Not Found' }
                }
            }
            Send-Response -Stream $stream -Status $status -Reason $reason -Body $body -ContentType $ctype
            $served++
            if ($MaxRequests -gt 0 -and $served -ge $MaxRequests) { break }
        } catch {
            Write-Host ("mock-gitlab request error: " + $_.Exception.Message)
        } finally {
            try { $client.Close() } catch { $null = $_ }
        }
    }
} finally {
    $listener.Stop()
}
