#requires -Version 5.1
<#
.SYNOPSIS
    Installs MuMuManager CLI Menu into a folder you choose.

.DESCRIPTION
    Downloads the release ZIP for a tag (or uses one on disk), checks it against
    the published SHA-256 sidecar, unpacks it into the target folder, and copies
    in the prebuilt mumu-menu-cmd.exe when the release carries that asset - so
    the CLI needs no Rust toolchain on the user's machine.

    Nothing is written outside the target folder: no registry keys, no PATH
    change, no service. To uninstall, delete the folder.

.PARAMETER Path
    Target folder. When omitted the script asks, with a default of
    %LOCALAPPDATA%\MuMuManager-CLI-Menu (no admin rights needed).

.PARAMETER Tag
    Release tag to install, for example v10.4.45. `latest` (the default)
    resolves the newest published release.

.PARAMETER ZipPath
    Install from a ZIP already on disk. Its `.sha256` sidecar must sit next to
    it.

.PARAMETER Repo
    owner/name of the GitHub repository.

.PARAMETER NoCli
    Do not fetch the prebuilt mumu-menu-cmd.exe asset.

.PARAMETER Force
    Install into a folder that is not empty.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File install.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File install.ps1 -Path D:\MuMuMenu -Tag v10.4.45

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File install.ps1 -Path $env:TEMP\mm -ZipPath .\MuMuManager-CLI-Menu-v10.4.45.zip
#>
param(
    [string]$Path = '',
    [string]$Tag = 'latest',
    [string]$ZipPath = '',
    [string]$Repo = 'genrihx2/MuMuManager-CLI-Menu',
    [switch]$NoCli,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
# Release bodies and file contents are UTF-8; the console otherwise writes the
# OEM code page when stdout is redirected.
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { $null = $_ }

function Write-Step { param([string]$Message) Write-Host "==> $Message" -ForegroundColor Cyan }
function Exit-Fail { param([string]$Message) Write-Host "ERROR: $Message" -ForegroundColor Red; exit 1 }

# Some Windows builds cannot verify certificate revocation offline and Schannel
# aborts the handshake (CRYPT_E_REVOCATION_OFFLINE, exit 35). When that happens
# the menu's main script flips to --ssl-no-revoke for its own process; mirror
# that behaviour here so the installer works on the same machines.
$script:CurlExtraArgs = @()

function Get-RemoteFile {
    param([string]$Url, [string]$Destination)
    # curl.exe ships with Windows 10/11; -L follows the release redirect, and
    # the exit code is the only reliable failure signal (5.1 turns native
    # stderr into ErrorRecords under $ErrorActionPreference='Stop').
    $baseArgs = @('-sSL', '--tlsv1.2', '--fail', '--connect-timeout', '30', '--retry', '2', '--retry-delay', '2') + $script:CurlExtraArgs + @('-o', $Destination, $Url) # DevSkim: ignore DS440001,DS440016 - force TLS 1.2 for Schannel on older Windows builds
    & curl.exe @baseArgs
    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $Destination -PathType Leaf)) { return $true }

    # Retry once with certificate-revocation checking disabled (exit 35 case).
    if ($script:CurlExtraArgs -notcontains '--ssl-no-revoke') {
        & curl.exe @('-sSL', '--tlsv1.2', '--ssl-no-revoke', '--fail', '--connect-timeout', '30', '--retry', '2', '--retry-delay', '2', '-o', $Destination, $Url) # DevSkim: ignore DS440001,DS440016 - force TLS 1.2 for Schannel on older Windows builds
        if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $Destination -PathType Leaf)) {
            $script:CurlExtraArgs = @('--ssl-no-revoke')
            return $true
        }
    }

    # Last resort for environments where curl.exe's schannel cannot connect at
    # all: use PowerShell's HTTP stack with TLS 1.2 forced.
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 # DevSkim: ignore DS440001,DS440016,DS440020 - PS 5.1 needs the explicit TLS 1.2 opt-in
        Invoke-WebRequest -Uri $Url -OutFile $Destination -UseBasicParsing -ErrorAction Stop | Out-Null
        return (Test-Path -LiteralPath $Destination -PathType Leaf)
    } catch {
        return $false
    }
}

function Get-SidecarHash {
    param([string]$SidecarPath)
    if (-not (Test-Path -LiteralPath $SidecarPath -PathType Leaf)) { return '' }
    $first = (Get-Content -LiteralPath $SidecarPath -TotalCount 1) -as [string]
    if ($first -match '^([0-9a-fA-F]{64})\b') { return $Matches[1].ToLower() }
    return ''
}

# ── 1. Where to install ───────────────────────────────────────────────
if (-not $Path) {
    $defaultPath = Join-Path $env:LOCALAPPDATA 'MuMuManager-CLI-Menu'
    $answer = Read-Host "Install folder [$defaultPath]"
    $Path = if ($answer) { $answer.Trim('"').Trim() } else { $defaultPath }
}
try { $target = [System.IO.Path]::GetFullPath($Path) } catch { Exit-Fail "not a valid path: $Path" }

$existing = @(Get-ChildItem -LiteralPath $target -Force -ErrorAction SilentlyContinue)
if ($existing.Count -gt 0 -and -not $Force) {
    Exit-Fail "folder is not empty: $target - pass -Force to install into it anyway"
}
Write-Step "Install folder: $target"

# ── 2. Resolve the tag and the asset list ─────────────────────────────
# A local ZIP names its own tag. Do not resolve "latest" when one is given,
# or the optional CLI asset would be looked up under the wrong release.
if ($Tag -eq 'latest' -and $ZipPath) {
    $m = [regex]::Match([System.IO.Path]::GetFileName($ZipPath), '^MuMuManager-CLI-Menu-(v\d+\.\d+\.\d+)\.zip$')
    if ($m.Success) { $Tag = $m.Groups[1].Value }
}

# One API call gives the tag (for "latest") and the asset names, so the script
# can tell a missing CLI asset without probing it with curl (a 404 there is
# noise, and 5.1 turns redirected native stderr into ErrorRecords).
$assetNames = @()
$tmpRelease = Join-Path ([System.IO.Path]::GetTempPath()) ('mm-release-' + [Guid]::NewGuid().ToString('N') + '.json')
try {
    $apiUrl = if ($Tag -eq 'latest') {
        "https://api.github.com/repos/$Repo/releases/latest"
    } else {
        "https://api.github.com/repos/$Repo/releases/tags/$Tag"
    }
    if (Get-RemoteFile -Url $apiUrl -Destination $tmpRelease) {
        $rel = Get-Content -LiteralPath $tmpRelease -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($Tag -eq 'latest') {
            if (-not $rel.tag_name) { Exit-Fail "the latest release of $Repo has no tag" }
            $Tag = [string]$rel.tag_name
        }
        $assetNames = @($rel.assets | ForEach-Object { [string]$_.name })
    } elseif ($Tag -eq 'latest') {
        Exit-Fail "cannot read the latest release of $Repo (no network, or the API answered with an error). Check your connection/proxy, or pass -ZipPath to a locally downloaded release ZIP."
    }
} finally {
    Remove-Item -LiteralPath $tmpRelease -Force -ErrorAction SilentlyContinue
}
Write-Step "Release: $Tag"

# ── 3. Fetch the ZIP and its sidecar ──────────────────────────────────
$work = Join-Path ([System.IO.Path]::GetTempPath()) ('mm-install-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work -Force | Out-Null

try {
    $zipName = "MuMuManager-CLI-Menu-$Tag.zip"
    if ($ZipPath) {
        if (-not (Test-Path -LiteralPath $ZipPath -PathType Leaf)) { Exit-Fail "ZIP not found: $ZipPath" }
        $zip = (Resolve-Path -LiteralPath $ZipPath).Path
        Write-Step "Using local ZIP: $zip"
    } else {
        $zip = Join-Path $work $zipName
        $baseUrl = "https://github.com/$Repo/releases/download/$Tag/$zipName"
        Write-Step "Downloading $zipName"
        if (-not (Get-RemoteFile -Url $baseUrl -Destination $zip)) { Exit-Fail "download failed: $baseUrl" }
        $null = Get-RemoteFile -Url "$baseUrl.sha256" -Destination "$zip.sha256"
    }

    # ── 4. Check the archive against its published hash ──────────────
    $expected = Get-SidecarHash -SidecarPath "$zip.sha256"
    if (-not $expected) { Exit-Fail "no usable SHA-256 sidecar next to $([System.IO.Path]::GetFileName($zip)); refusing to install" }
    $actual = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLower()
    if ($actual -ne $expected) {
        Exit-Fail "SHA-256 mismatch: archive $actual, sidecar $expected - do not install this file"
    }
    Write-Step "SHA-256 OK: $actual"

    # ── 5. Unpack ────────────────────────────────────────────────────
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
    New-Item -ItemType Directory -Path $target -Force | Out-Null
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $target)
    if (-not (Test-Path -LiteralPath (Join-Path $target 'mumu-menu.ps1') -PathType Leaf)) {
        Exit-Fail "the archive did not contain mumu-menu.ps1 - nothing usable was installed"
    }
    $installedVer = ''
    $verFile = Join-Path $target '.version'
    if (Test-Path -LiteralPath $verFile -PathType Leaf) {
        $installedVer = ((Get-Content -LiteralPath $verFile -Raw) -as [string]).Trim()
    }
    Write-Step "Unpacked $(@(Get-ChildItem -LiteralPath $target -File).Count) files ($installedVer)"

    # ── 6. Optional prebuilt CLI (no Rust needed) ────────────────────
    if (-not $NoCli) {
        $exeName = "mumu-menu-cmd-$Tag-windows-x64.exe"
        $exeUrl = "https://github.com/$Repo/releases/download/$Tag/$exeName"
        $exeDst = Join-Path $target $exeName
        if ($assetNames -notcontains $exeName) {
            Write-Host "  note: release $Tag has no $exeName asset - the CLI is not included" -ForegroundColor DarkGray
        } elseif (Get-RemoteFile -Url $exeUrl -Destination $exeDst) {
            $exeOk = $true
            if (Get-RemoteFile -Url "$exeUrl.sha256" -Destination "$exeDst.sha256") {
                $exeExpected = Get-SidecarHash -SidecarPath "$exeDst.sha256"
                $exeActual = (Get-FileHash -LiteralPath $exeDst -Algorithm SHA256).Hash.ToLower()
                if ($exeExpected -and $exeActual -ne $exeExpected) {
                    Remove-Item -LiteralPath $exeDst -Force -ErrorAction SilentlyContinue
                    $exeOk = $false
                    Write-Host "  WARNING: CLI hash mismatch - the exe was removed" -ForegroundColor Yellow
                }
            }
            if ($exeOk) { Write-Step "CLI ready: $exeName" }
        } else {
            Write-Host "  note: could not download $exeName - the CLI is not included" -ForegroundColor Yellow
        }
    }

    # ── 7. What to do next ───────────────────────────────────────────
    Write-Host ''
    Write-Host "Installed MuMuManager CLI Menu $installedVer" -ForegroundColor Green
    Write-Host "  folder: $target"
    Write-Host ''
    Write-Host '  start the menu:' -ForegroundColor Cyan
    Write-Host "    powershell -NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $target 'mumu-menu.ps1')`""
    Write-Host '  start the UI:' -ForegroundColor Cyan
    Write-Host "    `"$(Join-Path $target 'mumu-ui.cmd')`""
    Write-Host '  update later: menu item [U], or bootstrap-update.ps1 in the same folder'
    Write-Host '  uninstall: delete the folder (nothing else was written)'
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
