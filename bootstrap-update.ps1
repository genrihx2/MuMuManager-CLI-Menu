# Bootstrap Update Script - Run this SEPARATELY from PowerShell
# Downloads the latest mumu-menu.ps1 and replaces the old one.
# Use when the [U] menu option is broken (e.g. after a failed update).
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File bootstrap-update.ps1
#   powershell -ExecutionPolicy Bypass -File bootstrap-update.ps1 -TargetDir "C:\MyPath"
#   powershell -ExecutionPolicy Bypass -File bootstrap-update.ps1 -Force
#   powershell -ExecutionPolicy Bypass -File bootstrap-update.ps1 -LogDir "D:\logs"
#   powershell -ExecutionPolicy Bypass -File bootstrap-update.ps1 -VerifyHash
#   powershell -ExecutionPolicy Bypass -File bootstrap-update.ps1 -WhatIf
#
# Dry-run: -WhatIf prints the update plan (action, files, verification,
# backup, journal) and exits - nothing is downloaded, no lock, no backup,
# no writes. Use it to preview what a real run would do.
#
# Post-download verification (parity with the [U] updater): after each
# successful download the file is re-hashed and compared with the expected
# SHA-256 computed from the release tag content. A mismatch fails the update
# like a failed download. Skip with -NoVerify.
#   powershell -ExecutionPolicy Bypass -File bootstrap-update.ps1 -VerifyZip "MuMuManager-CLI-Menu-v1.19.6.zip"
#
# Update journal: every completed run appends one event to
# update-journal.log (same file the menu [U] updater uses). Override the
# location with -LogDir (e.g. when the install dir is read-only).
#
# Self-refresh: bootstrap-update.ps1 updates ITSELF on every run - the new
# copy is downloaded as .new and applied at the end of a successful run
# (PowerShell has parsed the file by then), keeping a safety .old copy only
# until the apply succeeds. If the file is busy, the menu applies the
# pending .new at startup.
#
# What this script touches on disk (it is an updater, so it looks like one):
#   * downloads the release file set into -TargetDir, staging each file as
#     .tmp/.new before it replaces anything;
#   * appends one event to update-journal.log and keeps a dated backup folder;
#   * re-signs mumu-menu.ps1 with a CodeSigning certificate that ALREADY
#     exists in Cert:\CurrentUser\My. It never creates or imports a
#     certificate and never writes to the Root/CA/AuthRoot stores - the
#     signature is the only thing that changes.
# Every downloaded file is hashed and compared with the tag content before it
# is applied (-NoVerify is the only way past that, -WhatIf writes nothing).
# Downloads are HTTPS-only: --proto pins the first request and --proto-redir
# every redirect -L may follow, so a release file cannot be downgraded to
# plain http.

param(
    [string]$TargetDir = $PSScriptRoot,
    [string]$LogDir = '',
    [switch]$Force,
    [string]$VerifyZip = '',
    [string]$ZipTag = '',
    [switch]$NoVerify,
    [switch]$Verify,
    [switch]$NoAuth,
    [switch]$Diagnose,
    [string]$Source = "",
    [string]$GitLabUrl = '',
    [string]$GitLabProject = '',
    [string]$GitLabToken = '',
    [switch]$WhatIf
)

if (-not $TargetDir) { $TargetDir = $PWD.Path }

$ErrorActionPreference = 'Stop'
# The About window captures this script's stdout to a log and reads it as
# UTF-8. With redirected stdout PowerShell otherwise writes host output in
# the console OEM code page (CP866 on Russian Windows), so Cyrillic lines
# arrive as mojibake. Only touch the encoding when stdout is redirected.
try {
    if ([Console]::IsOutputRedirected) { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) }
} catch { Write-Debug "Console output encoding set failed: $($_.Exception.Message)" }
# Self-hosted GitLab settings: parameters first, then
# environment variables, then mumu-ui.settings.json.
$script:GitLabBaseUrl = ''
$script:GitLabProjectId = ''
$script:GitLabToken = ''
if (-not $Source) {
    $settingsPath = Join-Path $PSScriptRoot 'mumu-ui.settings.json'
    if (Test-Path -LiteralPath $settingsPath -PathType Leaf) {
        try {
            $sj = Get-Content -LiteralPath $settingsPath -Raw | ConvertFrom-Json
            if ($sj.UpdateSource -eq 'cdn') { $Source = 'cdn' }
            elseif ($sj.UpdateSource -eq 'gitflic') { $Source = 'gitflic' }
            elseif ($sj.UpdateSource -eq 'gitlab') { $Source = 'gitlab' }
            elseif ($sj.UpdateSource -eq 'layero') { $Source = 'layero' }
            elseif ($sj.UpdateSource -eq 'unpkg') { $Source = 'unpkg' }
            elseif ($sj.UpdateSource -eq 'github') { $Source = 'github' }
            else { $Source = 'layero' }
            if ($sj.GitLabUrl) { $script:GitLabBaseUrl = ([string]$sj.GitLabUrl).Trim() }
            if ($sj.GitLabProject) { $script:GitLabProjectId = ([string]$sj.GitLabProject).Trim() }
            if ($sj.GitLabToken) { $script:GitLabToken = ([string]$sj.GitLabToken).Trim() }
        } catch { $Source = 'layero' }
    } else { $Source = 'layero' }
}
if ($GitLabUrl) { $script:GitLabBaseUrl = $GitLabUrl.Trim() }
if ($GitLabProject) { $script:GitLabProjectId = $GitLabProject.Trim() }
if ($GitLabToken) { $script:GitLabToken = $GitLabToken.Trim() }
if ($env:GITLAB_URL) { $script:GitLabBaseUrl = $env:GITLAB_URL.Trim() }
if ($env:GITLAB_PROJECT) { $script:GitLabProjectId = $env:GITLAB_PROJECT.Trim() }
if ($env:GITLAB_TOKEN) { $script:GitLabToken = $env:GITLAB_TOKEN.Trim() }
# Default GitLab repository (the project's GitLab mirror) when nothing is set.
if (-not $script:GitLabBaseUrl) { $script:GitLabBaseUrl = 'https://gitlab.com' }
if (-not $script:GitLabProjectId) { $script:GitLabProjectId = 'mumumanager-cli/mumu-manager-cli-menu' }
# Layero static host that serves the built release file set (dist/).
if (-not (Test-Path variable:script:LayeroBaseUrl)) { $script:LayeroBaseUrl = 'https://mumumanager-cli-menu.layero.app' }
# unpkg npm CDN: serves the published mumu-manager-cli-menu package files.
if (-not (Test-Path variable:script:UnpkgBaseUrl)) { $script:UnpkgBaseUrl = 'https://unpkg.com' }
if (-not (Test-Path variable:script:UnpkgPackage)) { $script:UnpkgPackage = '@mumu-manager/cli-menu' }
$script:PreferredSource = $Source
# Resolve the curl executable once: Windows ships curl.exe (Schannel), Linux
# runners (Linux CI) only have `curl`. Production stays on curl.exe because
# Schannel handles the SSL-revocation probe; the test harness runs on file://
# URLs where the transport does not matter.
if (-not (Test-Path variable:script:CurlExe)) {
    $script:CurlExe = if (Get-Command curl.exe -ErrorAction SilentlyContinue) { 'curl.exe' }
                      elseif (Get-Command curl -CommandType Application -ErrorAction SilentlyContinue) { 'curl' }
                      else { 'curl.exe' }
}

# ── TLS ──────────────────────────────────────────────────────────────
try {
    [Net.ServicePointManager]::SecurityProtocol = ([Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12) # DevSkim: ignore DS440020,DS440001 - PS 5.1 requires an explicit TLS 1.2 opt-in; PS 7 negotiates it by OS default
} catch {
    Write-Host "  Warning: Could not force TLS 1.2 ($($_.Exception.Message))" -ForegroundColor Yellow # DevSkim: ignore DS440001 - prose mention, not a protocol setting
}

# ── Config ───────────────────────────────────────────────────────────
$repo       = 'genrihx2/MuMuManager-CLI-Menu'
$apiBase    = "https://api.github.com/repos/$repo"
$files      = @('mumu-menu.ps1', 'mumu-menu.cjs', 'SKILL.md', 'README.md', 'bootstrap-update.ps1', 'Watch-MumuConnections.ps1', 'Test-MumuTunnelAB.ps1', 'Diag-MumuNx.ps1', 'mmor-run.ps1', 'mumu-f11-probe.ps1', 'mumu-token-manager.ps1', 'mumu-ui.ps1', 'mumu-ui.cmd', 'bootstrap-update.cmd')
$maxRetries = 1
$retryDelay = 1   # seconds between retries

# Retry flags for curl calls that build cmd strings. curl's own --retry
# ignores TLS handshake failures (exit 35) - the flaky-network class behind
# failed update checks. --retry-all-errors makes it retry transport-level
# errors too, but the option exists only since curl 7.71 and older builds
# abort on unknown options - probe once, degrade to plain --retry.
# No -w probe variant: PS 5.1 drops empty-string args ("no URL specified").
# Returns $true when the given curl accepts --retry-all-errors (curl >= 7.71).
# An unknown option makes curl exit 2 before any network activity; any other
# outcome (success or a network error) means the option was accepted. A curl
# that cannot start -> catch -> $false, degrading callers to plain --retry.
function Test-CurlCapability {
    param([string]$CurlExe = 'curl.exe', [string]$ProbeUrl = 'https://api.github.com/')
    try {
        # Native stderr is NEVER redirected anywhere in this script. Under
        # Windows PowerShell 5.1 with $ErrorActionPreference='Stop' a redirected
        # native stderr is marshaled as ErrorRecords, so the first curl error
        # line (e.g. 'curl: (22) ... returned error: 401') becomes a TERMINATING
        # RemoteException and kills the whole run - pwsh 7 has no such quirk.
        # Unredirected, curl's terse -sS error text is plain console text on
        # both engines and can never terminate anything (v10.2.0 field report).
        $null = & $CurlExe -s --retry-all-errors --connect-timeout 10 --max-time 15 -o NUL $ProbeUrl
        return ($LASTEXITCODE -ne 2)
    } catch {
        return $false
    }
}
# Known GitHub API addresses, used when the local DNS answer for
# api.github.com is wrong. Field case: the name resolved to 217.60.179.6 (a
# foreign address), curl exited with
#   'curl: (35) schannel: failed to receive handshake, SSL/TLS connection failed'
# and the bootstrap gave up. The fallback keeps the URL, SNI and the
# certificate check on api.github.com, so a wrong address can only fail the
# handshake - it can never impersonate GitHub. Mirrors mumu-menu.ps1.
$script:GitHubApiIps = @('140.82.121.6', '140.82.114.6', '140.82.112.6', '140.82.113.6')
# $true = the plain name answered on this run, $false = it did not, $null = not tried yet.
$script:GitHubApiDirectOk = $null

# Runs curl and, when a request to api.github.com fails at the transport level,
# retries the same argv against the known addresses with --resolve. Only
# transport failures (DNS, connect, TLS, send/recv) trigger the fallback: an
# HTTP answer such as 404 or 401 means the name works and the reply is real.
# Returns @{ Code; Out } so callers keep their exit-code and body checks.
function Invoke-CurlWithApiFallback {
    # [object[]], not [string[]]: a $null element (an unset --retry flag list)
    # must drop out of the splat. A typed array turns it into '' and curl then
    # stops with 'option : blank argument where content is expected'.
    param([object[]]$CurlArgs, [string]$Url)
    if (-not $script:CurlExe) {
        $script:CurlExe = if (Get-Command curl.exe -ErrorAction SilentlyContinue) { 'curl.exe' }
                          elseif (Get-Command curl -CommandType Application -ErrorAction SilentlyContinue) { 'curl' }
                          else { 'curl.exe' }
    }
    $CurlArgs = @($CurlArgs | Where-Object { $null -ne $_ })
    $script:GitHubApiIps = @('140.82.121.6', '140.82.114.6', '140.82.112.6', '140.82.113.6')
    if (-not (Test-Path variable:script:GitHubApiWorkingIp)) { $script:GitHubApiWorkingIp = $null }
    $hostName = ''
    try { $hostName = ([Uri]$Url).Host } catch { Write-Debug "curl URL parse failed: $($_.Exception.Message)" }
    if ($hostName -ne 'api.github.com') {
        $plain = & $script:CurlExe @CurlArgs
        return [pscustomobject]@{ Code = $LASTEXITCODE; Out = $plain }
    }
    $transportCodes = @(6, 7, 28, 35, 52, 55, 56)
    # A failed attempt leaves a partial -o file behind: clear it before a retry.
    $outPath = ''
    for ($i = 0; $i -lt ($CurlArgs.Count - 1); $i++) { if ($CurlArgs[$i] -eq '-o') { $outPath = $CurlArgs[$i + 1] } }
    if ($script:GitHubApiWorkingIp) {
        if ($outPath) { Remove-Item -LiteralPath $outPath -Force -ErrorAction SilentlyContinue }
        $tryArgs = @('--resolve', "api.github.com:443:$($script:GitHubApiWorkingIp)") + $CurlArgs
        $last = & $script:CurlExe @tryArgs
        $lastCode = $LASTEXITCODE
        if ($lastCode -eq 0) { return [pscustomobject]@{ Code = 0; Out = $last } }
        if ($transportCodes -notcontains $lastCode) { return [pscustomobject]@{ Code = $lastCode; Out = $last } }
        $script:GitHubApiWorkingIp = $null
    }
    if ($script:GitHubApiDirectOk -ne $false) {
        $plain = & $script:CurlExe @CurlArgs
        $code = $LASTEXITCODE
        if ($code -eq 0) { $script:GitHubApiDirectOk = $true; return [pscustomobject]@{ Code = 0; Out = $plain } }
        if ($transportCodes -notcontains $code) { $script:GitHubApiDirectOk = $true; return [pscustomobject]@{ Code = $code; Out = $plain } }
        $script:GitHubApiDirectOk = $false
        Write-Host "  api.github.com did not answer on the resolved address (curl exit $code) - retrying on the known GitHub addresses..." -ForegroundColor DarkGray
    }
    $last = $null
    $lastCode = 0
    foreach ($ip in $script:GitHubApiIps) {
        if ($outPath) { Remove-Item -LiteralPath $outPath -Force -ErrorAction SilentlyContinue }
        $tryArgs = @('--resolve', "api.github.com:443:$ip") + $CurlArgs
        $last = & $script:CurlExe @tryArgs
        $lastCode = $LASTEXITCODE
        if ($lastCode -eq 0) { $script:GitHubApiWorkingIp = $ip; return [pscustomobject]@{ Code = 0; Out = $last } }
        if ($transportCodes -notcontains $lastCode) { return [pscustomobject]@{ Code = $lastCode; Out = $last } }
    }
    # Transport-only CDN fallback: if every known IP failed, try jsDelivr mirror
    # for contents-API URLs (same pinned commit, anonymous, no token).
    if ($Url -match '^https://api\.github\.com/repos/([^/]+/[^/]+)/contents/(.+)\?ref=([^&]+)$') {
        $cdnUrl = "https://raw.githubusercontent.com/$($Matches[1])/$($Matches[3])/$($Matches[2])"
        $cdnArgs = @('-sS', '--fail', '--proto', '=https', '--proto-redir', '=https') + $script:CurlRetryArgs + @('--connect-timeout', '5', '--max-time', '15', $cdnUrl)
        $cdnOut = & $script:CurlExe @cdnArgs
        $cdnCode = $LASTEXITCODE
        if ($cdnCode -eq 0) { return [pscustomobject]@{ Code = 0; Out = $cdnOut } }
        if ($transportCodes -notcontains $cdnCode) { return [pscustomobject]@{ Code = $cdnCode; Out = $cdnOut } }
    }
    return [pscustomobject]@{ Code = $lastCode; Out = $last }
}

# Download path state for this run.
$script:ApiQuotaExhausted = $false   # api.github.com answers 403 (quota used up)
$script:MirrorFirstNotice = $false   # the one-line notice was printed
$script:MirrorFirstDownloads = $false # start each file at the CDN mirror

$script:CurlRetryStr = ' --retry 3 --retry-delay 2'
$script:CurlRetryArgs = @('--retry', '2', '--retry-delay', '1')
if (Test-CurlCapability) {
    $script:CurlRetryStr += ' --retry-all-errors'
    $script:CurlRetryArgs += '--retry-all-errors'
}

# ── Update journal (shared with the menu [U] updater) ────────────────
# Tab-separated UTF-8, one event per line:
#   timestamp<TAB>actor<TAB>event<TAB>from<TAB>to<TAB>detail
# Rotates at 256 KB keeping a single .old generation. Journal writes are
# best-effort: a logging failure must never break the update itself.
$journalFile = if ($LogDir) { Join-Path $LogDir 'update-journal.log' } else { Join-Path $TargetDir 'update-journal.log' }

function Write-UpdateJournal {
    param([string]$EventType, [string]$From = '', [string]$To = '', [string]$Detail = '')
    try {
        $oldPath = "$journalFile.old"
        if ((Test-Path -LiteralPath $journalFile -PathType Leaf) -and (Get-Item -LiteralPath $journalFile).Length -gt 256KB) {
            Move-Item -LiteralPath $journalFile -Destination $oldPath -Force
        }
        $line = "{0}`t{1}`t{2}`t{3}`t{4}`t{5}" -f @(
            (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), 'bootstrap', $EventType, $From, $To,
            ($Detail -replace "`t", ' ' -replace "`r?`n", ' | ')
        )
        [System.IO.File]::AppendAllText($journalFile, $line + [Environment]::NewLine, [System.Text.Encoding]::UTF8)
    } catch {
        Write-Debug "Update journal write failed: $($_.Exception.Message)"
    }
}

# ── Self-refresh: apply a pending bootstrap-update.ps1.new ───────────
# The updater cannot safely overwrite itself while running, so the fresh
# copy is downloaded as .new and applied afterwards. If the copy is
# blocked (file lock), the .new stays and the menu applies it at startup.
function Apply-PendingUpdater {
    param([string]$Dir, [string]$From = '', [string]$To = '')
    $newPath = Join-Path $Dir 'bootstrap-update.ps1.new'
    $curPath = Join-Path $Dir 'bootstrap-update.ps1'
    if (-not (Test-Path -LiteralPath $newPath -PathType Leaf)) { return $false }
    try {
        $oldPath = $curPath + '.old'
        if (Test-Path -LiteralPath $curPath -PathType Leaf) {
            Remove-Item -LiteralPath $oldPath -Force -ErrorAction SilentlyContinue
            Copy-Item -LiteralPath $curPath -Destination $oldPath -Force
        }
        Copy-Item -LiteralPath $newPath -Destination $curPath -Force
        Remove-Item -LiteralPath $newPath -Force -ErrorAction SilentlyContinue
        # Application succeeded - the safety copy has served its purpose and
        # would otherwise linger forever (the menu only sweeps its own
        # mumu-menu.ps1.old). Removal is best-effort: if the .old is held by
        # an antivirus/backup scanner it stays and is swept by the menu at
        # the next startup.
        if (Test-Path -LiteralPath $oldPath -PathType Leaf) {
            Remove-Item -LiteralPath $oldPath -Force -ErrorAction SilentlyContinue
        }
        Write-UpdateJournal -EventType 'updater-refresh' -From $From -To $To -Detail 'bootstrap-update.ps1 updated from .new'
        return $true
    } catch {
        Write-Debug "Updater self-apply failed: $($_.Exception.Message)"
        return $false
    }
}

# ── Single-flight update lock (issue #24) ─────────────────────────────
# The menu's [U] updater and this script write the same files; a concurrent
# run could corrupt state or double-apply. The lock is a .update-lock file
# created with CreateNew - the create call itself is the atomic test-and-
# set, so two processes can never both win. Content: PID + timestamp.
# A lock older than 10 minutes is treated as the leftover of a crashed
# process and is broken. Always released in finally, including Ctrl+C.
# (Same implementation as mumu-menu.ps1; both scripts run standalone.)
$script:UpdateLockStaleMinutes = 10
$script:UpdateLockHangMinutes = 2

function Test-UpdateLockStale {
    param([string]$LockPath)
    $limit = if ($script:UpdateLockStaleMinutes) { [int]$script:UpdateLockStaleMinutes } else { 10 }
    try {
        if (-not (Test-Path -LiteralPath $LockPath -PathType Leaf)) { return $false }
        $itemLwt = [System.IO.File]::GetLastWriteTime($LockPath)
        $age = ((Get-Date) - $itemLwt).TotalMinutes
        if ($age -gt $limit) { return $true }
        if ($age -lt 0.25) { return $false }
        $line = ''
        try { $line = Get-Content -LiteralPath $LockPath -TotalCount 1 -ErrorAction Stop } catch { Write-Debug "Lock owner read failed: $($_.Exception.Message)" }
        if (-not ($line -match '^PID (\d+) started ')) { return $false }
        $ownerPid = [int]$Matches[1]
        if ($ownerPid -eq $PID) { return $false }
        $owner = Get-Process -Id $ownerPid -ErrorAction SilentlyContinue
        if (-not $owner) { return $true }
        if ($owner.ProcessName -notmatch 'powershell|pwsh') { return $true }
        try {
            if ($owner.StartTime -gt $itemLwt.AddSeconds(5)) { return $true }
        } catch { Write-Debug "Lock owner start time failed: $($_.Exception.Message)" }
        $hangLimit = if ($script:UpdateLockHangMinutes) { [int]$script:UpdateLockHangMinutes } else { 2 }
        if ($age -gt $hangLimit) {
            try {
                $cpu1 = $owner.TotalProcessorTime
                Start-Sleep -Milliseconds 300
                $owner2 = Get-Process -Id $ownerPid -ErrorAction Stop
                $cpu2 = $owner2.TotalProcessorTime
                if ($cpu1 -eq $cpu2) { return $true }
            } catch { Write-Debug "Lock owner hang check failed: $($_.Exception.Message)" }
        }
        try {
            $cmdLine = (Get-CimInstance -ClassName Win32_Process -Filter "ProcessId = $ownerPid" -ErrorAction Stop).CommandLine
            if ($cmdLine -and ($cmdLine -notmatch 'bootstrap-update|mumu-menu')) { return $true }
        } catch { Write-Debug "Lock owner command line check failed: $($_.Exception.Message)" }
        return $false
    } catch {
        Write-Debug "Lock staleness check failed: $($_.Exception.Message)"
        return $false
    }
}

function Get-LatestOfflineBackup {
    # Find the newest backup directory that contains every file in $Files.
    # Returns the full path or $null when none is complete.
    param([string]$TargetDir, [string[]]$Files)
    $backupRoot = Join-Path $TargetDir 'backup'
    if (-not (Test-Path -LiteralPath $backupRoot -PathType Container)) { return $null }
    $dirs = Get-ChildItem -LiteralPath $backupRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending
    foreach ($d in $dirs) {
        $allPresent = $true
        foreach ($f in $Files) {
            if (-not (Test-Path -LiteralPath (Join-Path $d.FullName $f) -PathType Leaf)) { $allPresent = $false; break }
        }
        if ($allPresent) { return $d.FullName }
    }
    return $null
}

function Get-UpdateLockMessage {
    param([string]$LockPath)
    $owner = ''
    try {
        if (Test-Path -LiteralPath $LockPath -PathType Leaf) {
            $owner = (Get-Content -LiteralPath $LockPath -TotalCount 1 -ErrorAction SilentlyContinue)
        }
    } catch { Write-Debug "Lock owner read failed: $($_.Exception.Message)" }
    $limit = if ($script:UpdateLockStaleMinutes) { [int]$script:UpdateLockStaleMinutes } else { 10 }
    $age = ''
    try {
        if (Test-Path -LiteralPath $LockPath -PathType Leaf) {
            $mins = [math]::Round(((Get-Date) - (Get-Item -LiteralPath $LockPath).LastWriteTime).TotalMinutes, 1)
            $age = ", age ${mins} min"
        }
    } catch { Write-Debug "Lock age read failed: $($_.Exception.Message)" }
    return ("held by {0}{1}. Close that updater or wait; if it crashed, the lock expires after {2} minutes." -f $owner, $age, $limit)
}

function New-UpdateLock {
    # Atomically claim the update lock. Returns $true if WE hold it now.
    # Handles the stale case (break + retry once, create-then-break to close
    # the classic break/recreate race window) and rethrows anything else.
    param([string]$Dir)
    $lockPath = Join-Path $Dir '.update-lock'
    $now = Get-Date
    $payload = "PID $PID started $($now.ToString('yyyy-MM-dd HH:mm:ss'))"
    try {
        $s = [System.IO.File]::Open($lockPath, 'CreateNew', 'Write', 'None')
        $w = [System.IO.StreamWriter]::new($s)
        $w.Write($payload)
        $w.Flush(); $w.Dispose(); $s.Dispose()
        return $true
    } catch [System.IO.IOException] {
        if (-not (Test-UpdateLockStale -LockPath $lockPath)) {
            Write-Host ''
            Write-Host '  Another update is already running:' -ForegroundColor Yellow
            Write-Host ("  " + (Get-UpdateLockMessage -LockPath $lockPath)) -ForegroundColor Yellow
            Write-UpdateJournal -EventType 'update-skipped' -Detail '.update-lock held by another process'
            return $false
        }
        # Stale lock: create-then-break. Only the process that successfully
        # creates .update-lock.new may delete and re-create the lock, so two
        # racers cannot both end up holding it.
        $claimPath = "$lockPath.new"
        try {
            $c = [System.IO.File]::Open($claimPath, 'CreateNew', 'Write', 'None')
            $cw = [System.IO.StreamWriter]::new($c)
            $cw.Write("stale-break by PID $PID")
            $cw.Flush(); $cw.Dispose(); $c.Dispose()
        } catch {
            Write-Host '  Another update is already breaking a stale lock.' -ForegroundColor Yellow
            Write-UpdateJournal -EventType 'update-skipped' -Detail '.update-lock stale-break race lost'
            return $false
        }
        try {
            Remove-Item -LiteralPath $lockPath -Force
            Remove-Item -LiteralPath $claimPath -Force -ErrorAction SilentlyContinue
            Write-Host '  Removed a stale update lock (leftover of a crashed updater).' -ForegroundColor DarkGray
            $s2 = [System.IO.File]::Open($lockPath, 'CreateNew', 'Write', 'None')
            $w2 = [System.IO.StreamWriter]::new($s2)
            $w2.Write($payload)
            $w2.Flush(); $w2.Dispose(); $s2.Dispose()
            return $true
        } catch {
            Remove-Item -LiteralPath $claimPath -Force -ErrorAction SilentlyContinue
            Write-Host '  Another update started while the stale lock was being broken.' -ForegroundColor Yellow
            Write-UpdateJournal -EventType 'update-skipped' -Detail '.update-lock lost stale-break race'
            return $false
        }
    }
}

function Remove-UpdateLock {
    param([string]$Dir)
    try { Remove-Item -LiteralPath (Join-Path $Dir '.update-lock') -Force -ErrorAction SilentlyContinue } catch { Write-Debug "Lock removal failed: $($_.Exception.Message)" }
    try { Remove-Item -LiteralPath (Join-Path $Dir '.update-lock.new') -Force -ErrorAction SilentlyContinue } catch { Write-Debug "Lock claim cleanup failed: $($_.Exception.Message)" }
}

# ── Diagnose: findings report without the menu (issue #29) ───────────
# The entry point when mumu-menu.ps1 itself is broken: prints the same
# classes of findings as the menu's [DIAG] screen - marker vs the scriptVer
# parsed from (possibly unparseable) menu content, update-lock states,
# journal health, MuMu path, disk space. No network, no mutations.
# Exit 0 = no error/warn findings, exit 1 = problems (scriptable).
function Get-ScriptVerFromText {
    # Reads $scriptVer out of raw menu text - works even when the file
    # cannot be parsed as PowerShell (that is the point of -Diagnose).
    param([string]$Text)
    foreach ($line in ($Text -split "`n" | Select-Object -First 320)) {
        if ($line -match "\`$scriptVer\s*=\s*'([0-9]+\.[0-9]+\.[0-9]+)'") { return $Matches[1] }
    }
    return ''
}
function Get-BootstrapFindings {
    # Subset of the menu's Get-ProblemFindings, implementable without the
    # menu. Returns the same shape: severity, area, message objects.
    param(
        [string]$Dir,
        [string]$MenuPath,
        [string]$VersionFile,
        [string]$JournalFile
    )
    $findings = New-Object System.Collections.Generic.List[object]
    $add = { param($sev, $area, $msg) $findings.Add([pscustomobject]@{ severity = $sev; area = $area; message = $msg }) }

    if (-not (Test-Path -LiteralPath $Dir -PathType Container)) {
        & $add 'error' 'install' "install directory not found: $Dir"
        return $findings.ToArray()
    }

    # Marker vs the content's own version claim (wedge detector)
    $marker = ''
    if (Test-Path -LiteralPath $VersionFile -PathType Leaf) {
        try { $marker = (Get-Content -LiteralPath $VersionFile -Raw).Trim() } catch { Write-Debug "marker read failed: $($_.Exception.Message)" }
    }
    $fileVer = ''
    if (Test-Path -LiteralPath $MenuPath -PathType Leaf) {
        try { $fileVer = Get-ScriptVerFromText -Text ([System.IO.File]::ReadAllText($MenuPath)) } catch { Write-Debug "menu read failed: $($_.Exception.Message)" }
    } else {
        & $add 'error' 'install' "mumu-menu.ps1 missing from the install directory"
    }
    if (-not $marker) {
        & $add 'info' 'install' "no .version marker yet - the install has never recorded an update"
    }
    if ($marker -and $fileVer) {
        try {
            $mv = [version]($marker.TrimStart('v'))
            $fv = [version]$fileVer
            if ($mv -gt $fv) {
                & $add 'error' 'install' "marker ($marker) is AHEAD of the installed content ($fileVer) - wedged heal; run bootstrap-update.ps1 -Force to repair"
            } elseif ($mv -lt $fv) {
                & $add 'warn' 'install' "installed content ($fileVer) is newer than the marker ($marker) - an update may have been interrupted"
            }
        } catch {
            & $add 'warn' 'install' "cannot compare marker '$marker' with content version '$fileVer'"
        }
    } elseif ($marker -and -not $fileVer) {
        & $add 'warn' 'install' "could not read a scriptVer from mumu-menu.ps1 - the file may be corrupted"
    }

    # Update lock states
    $lockPath = Join-Path $Dir '.update-lock'
    if (Test-Path -LiteralPath $lockPath -PathType Leaf) {
        if (Test-UpdateLockStale -LockPath $lockPath) {
            & $add 'info' 'lock' ("stale update lock (leftover of a crashed updater) - will be broken on the next update: " + (Get-UpdateLockMessage -LockPath $lockPath))
        } else {
            & $add 'warn' 'lock' ("update lock held right now: " + (Get-UpdateLockMessage -LockPath $lockPath))
        }
    }
    if (Test-Path -LiteralPath "$lockPath.new" -PathType Leaf) {
        & $add 'info' 'lock' "claim residue .update-lock.new found - a stale lock was being broken; harmless"
    }

    # Journal health
    if (-not (Test-Path -LiteralPath $JournalFile -PathType Leaf)) {
        & $add 'info' 'journal' "no update journal yet - no updates have been performed"
    } else {
        $jLines = @()
        try { $jLines = @(Get-Content -LiteralPath $JournalFile -ErrorAction Stop) } catch { $jLines = @() }
        $bad = 0; $fails = 0; $skips = 0
        foreach ($jl in $jLines) {
            if (-not $jl) { continue }
            $p = $jl -split "`t", 6
            if ($p.Count -lt 6) { $bad++; continue }
            switch ($p[2]) {
                'update-fail' { $fails++ }
                'update-skipped' { $skips++ }
            }
        }
        if ($bad -gt 0) { & $add 'warn' 'journal' "$bad malformed journal line(s) - the journal may be truncated" }
        if ($fails -gt 0) { & $add 'warn' 'journal' "$fails failed update event(s) - inspect with [J] option 3 or read $JournalFile" }
        if ($skips -gt 0) { & $add 'info' 'journal' "$skips update-skipped event(s) - concurrent runs refused while one was active" }
        if ((Get-Item -LiteralPath $JournalFile).Length -gt 256KB) { & $add 'info' 'journal' "journal over 256 KB - it will rotate to .old on the next update" }
    }

    # MuMu path (existence only - the emulator probe needs the menu)
    $mumu = $null
    foreach ($p in @('C:\Program Files\Netease\MuMuPlayer\nx_main\MuMuManager.exe', 'C:\Program Files (x86)\Netease\MuMuPlayer\nx_main\MuMuManager.exe')) {
        if (Test-Path $p) { $mumu = $p; break }
    }
    if (-not $mumu) {
        & $add 'error' 'mumu' "MuMuManager.exe not found - emulator functions will not work"
    }

    # Disk space
    try {
        $drive = (Get-Item -LiteralPath $Dir).PSDrive
        $freeGB = [Math]::Round($drive.Free / 1GB, 1)
        if ($freeGB -lt 2) { & $add 'warn' 'disk' "only $freeGB GB free on $($drive.Name): - updates and backups need headroom" }
    } catch { Write-Debug "disk check failed: $($_.Exception.Message)" }

    return $findings.ToArray()
}

if ($Diagnose) {
    Write-Host ''
    Write-Host "=== Problem diagnostics: $TargetDir ===" -ForegroundColor Cyan
    Write-Host '  (read-only, local-only - no network, nothing is changed)' -ForegroundColor DarkGray
    $f = Get-BootstrapFindings -Dir $TargetDir -MenuPath (Join-Path $TargetDir 'mumu-menu.ps1') -VersionFile (Join-Path $TargetDir '.version') -JournalFile $journalFile
    $icons = @{ error = '[ERROR]'; warn = '[WARN]'; info = '[info]' }
    $colors = @{ error = 'Red'; warn = 'Yellow'; info = 'DarkGray' }
    if (@($f).Count -eq 0) {
        Write-Host '  No problems detected.' -ForegroundColor Green
        Write-Host '  Problems found: 0' -ForegroundColor Green
        exit 0
    }
    foreach ($x in $f) { Write-Host "  $($icons[$x.severity]) $($x.message)" -ForegroundColor $colors[$x.severity] }
    $errCount = @($f | Where-Object { $_.severity -eq 'error' }).Count
    $warnCount = @($f | Where-Object { $_.severity -eq 'warn' }).Count
    $infoCount = @($f | Where-Object { $_.severity -eq 'info' }).Count
    # v1.22.6 parity with the menu [DIAG]: info-only findings are a healthy
    # install - they no longer read as "Problems found: N".
    if ($errCount -eq 0 -and $warnCount -eq 0) {
        Write-Host "  Status: healthy ($infoCount info note(s) - nothing to fix)" -ForegroundColor Green
    } else {
        $color = if ($errCount -gt 0) { 'Red' } else { 'Yellow' }
        Write-Host "  Problems found: $errCount error(s), $warnCount warning(s), $infoCount info" -ForegroundColor $color
    }
    if ($errCount -gt 0 -or $warnCount -gt 0) { exit 1 } else { exit 0 }
}

# ── Release ZIP self-test (issue #19) ────────────────────────────────
# Mirrors the CI checks (release.yml) on the client, before any install:
#   1. the ZIP's SHA-256 equals the .sha256 sidecar
#   2. the archive contains exactly the release file set (no extras)
#   3. mumu-menu.ps1's $scriptVer matches the release tag
# Release ZIPs are flat (files at the archive root, git archive output).
# Returns a report object so tests can assert the logic without IO side
# effects beyond reading the archive.
function Test-ReleaseZip {
    param(
        [Parameter(Mandatory = $true)] [string]$ZipPath,
        [Parameter(Mandatory = $true)] [string]$ExpectedTag,
        [string]$SidecarPath = "$ZipPath.sha256"
    )
    $expectedFiles = @('mumu-menu.ps1', 'mumu-menu.cjs', 'SKILL.md', 'README.md', 'bootstrap-update.ps1', '.version', 'Watch-MumuConnections.ps1', 'Test-MumuTunnelAB.ps1', 'Diag-MumuNx.ps1', 'mmor-run.ps1', 'mumu-f11-probe.ps1', 'mumu-token-manager.ps1', 'mumu-ui.ps1', 'mumu-ui.cmd', 'bootstrap-update.cmd')
    $checks = @()
    $ok = $true
    $zipVer = ''
    $names = @()

    if (-not (Test-Path -LiteralPath $ZipPath -PathType Leaf)) {
        return [pscustomobject]@{ Ok = $false; ZipHash = ''; SidecarHash = ''; Checks = @("zip: MISSING ($ZipPath)"); EntryNames = @(); ZipVersion = '' }
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue

    # Check 1: ZIP hash vs sidecar
    $zipHash = ''
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $stream = [System.IO.File]::OpenRead($ZipPath)
        try { $zipHash = ([BitConverter]::ToString($sha.ComputeHash($stream)) -replace '-', '').ToLower() } finally { $stream.Dispose() }
    } finally { $sha.Dispose() }
    $sidecarHash = ''
    if (Test-Path -LiteralPath $SidecarPath -PathType Leaf) {
        $first = (Get-Content -LiteralPath $SidecarPath -TotalCount 1) -as [string]
        if ($first -match '^([0-9a-fA-F]{64})\b') { $sidecarHash = $Matches[1].ToLower() }
    }
    $sidecarOk = ($sidecarHash -ne '') -and ($sidecarHash -eq $zipHash)
    if ($sidecarOk) {
        $checks += "sha256: OK (match with sidecar)"
    } else {
        $sidecarShown = if ($sidecarHash) { $sidecarHash.Substring(0, [Math]::Min(16, $sidecarHash.Length)) + '...' } else { 'MISSING' }
        $checks += "sha256: MISMATCH (zip=$($zipHash.Substring(0, 16))... sidecar=$sidecarShown)"
        $ok = $false
    }

    # Checks 2 + 3: archive contents
    $zip = $null
    try { $zip = [System.IO.Compression.ZipFile]::OpenRead($ZipPath) } catch {
        $checks += "archive: unreadable ($($_.Exception.Message))"
        $ok = $false
    }
    if ($zip) {
        try {
            # Contract: Test-ReleaseZip never throws - a corrupt central
            # directory / local file header must surface as Ok=$false with a
            # check line, not as a terminating error in -VerifyZip.
            try {
            $names = @($zip.Entries | ForEach-Object { $_.FullName } | Where-Object { $_ -and ($_ -notmatch '/$') } | ForEach-Object { $_ -replace '^\./', '' -replace '^.*[/\\]', '' } | Sort-Object -Unique)
            $missing = @($expectedFiles | Where-Object { $names -notcontains $_ })
            $extras = @($names | Where-Object { $expectedFiles -notcontains $_ })
            if (($missing.Count -eq 0) -and ($extras.Count -eq 0)) {
                $checks += "file set: OK ($($expectedFiles.Count) files)"
            } else {
                $parts = @()
                if ($missing.Count -gt 0) { $parts += "missing: $($missing -join ', ')" }
                if ($extras.Count -gt 0) { $parts += "unexpected: $($extras -join ', ')" }
                $checks += "file set: MISMATCH ($($parts -join '; '))"
                $ok = $false
            }

            $menuEntry = $zip.Entries | Where-Object { (($_.FullName -replace '^\./', '') -replace '^.*[/\\]', '') -eq 'mumu-menu.ps1' } | Select-Object -First 1
            if ($menuEntry) {
                $reader = New-Object System.IO.StreamReader($menuEntry.Open(), [System.Text.Encoding]::UTF8)
                try {
                    for ($i = 0; ($i -lt 320) -and (-not $reader.EndOfStream); $i++) {
                        $line = $reader.ReadLine()
                        if ($line -match "^\s*\`$scriptVer\s*=\s*'([0-9]+\.[0-9]+\.[0-9]+)'") { $zipVer = $Matches[1]; break }
                    }
                } finally { $reader.Dispose() }
            }
            $expectedVer = $ExpectedTag -replace '^v', ''
            if ($zipVer -and ($zipVer -eq $expectedVer)) {
                $checks += "scriptVer: OK ($zipVer matches $ExpectedTag)"
            } else {
                $checks += "scriptVer: MISMATCH (zip=$(if ($zipVer) { $zipVer } else { 'NOT FOUND' }) expected=$expectedVer)"
                $ok = $false
            }
            } catch {
                # Corrupt local file header / central directory threw mid-scan.
                $checks += "archive: corrupt ($($_.Exception.Message))"
                $ok = $false
            }
        } finally { $zip.Dispose() }
    }

    [pscustomobject]@{ Ok = $ok; ZipHash = $zipHash; SidecarHash = $sidecarHash; Checks = $checks; EntryNames = $names; ZipVersion = $zipVer }
}

# ── Verify-only mode: check a release ZIP + sidecar and exit (#19) ────
if ($VerifyZip) {
    $zipPath = $VerifyZip
    $zipTag = if ($ZipTag) { $ZipTag } else {
        if ([IO.Path]::GetFileName($zipPath) -match '(v[0-9]+\.[0-9]+\.[0-9]+)') { $Matches[1] } else { '' }
    }
    if (-not $zipTag) {
        Write-Host "ERROR: cannot infer the release tag from the file name - pass -ZipTag vX.Y.Z" -ForegroundColor Red
        exit 1
    }
    Write-Host ''
    Write-Host "=== Verify release ZIP: $([IO.Path]::GetFileName($zipPath)) ($zipTag) ===" -ForegroundColor Cyan
    $r = Test-ReleaseZip -ZipPath $zipPath -ExpectedTag $zipTag
    foreach ($c in $r.Checks) {
        Write-Host "  $c" -ForegroundColor $(if ($c -match ': OK') { 'Green' } else { 'Red' })
    }
    if ($r.Ok) {
        Write-Host "ZIP: OK ($($r.EntryNames.Count) files, sha256 match)" -ForegroundColor Green
        Write-UpdateJournal -EventType 'zip-verify-ok' -From '' -To $zipTag -Detail "sha256 match; $($r.EntryNames.Count) files"
        exit 0
    } else {
        Write-Host "ZIP: FAILED - do not install from this archive" -ForegroundColor Red
        Write-UpdateJournal -EventType 'zip-verify-fail' -From '' -To $zipTag -Detail ($r.Checks -join '; ')
        exit 1
    }
}

Write-Host ''
Write-Host '=== Bootstrap Update ===' -ForegroundColor Cyan
Write-Host "  Target: $TargetDir" -ForegroundColor DarkGray
Write-Host ''

# ── Validate target directory ────────────────────────────────────────
if (-not (Test-Path -LiteralPath $TargetDir -PathType Container)) {
    Write-Host "ERROR: Target directory does not exist: $TargetDir" -ForegroundColor Red
    exit 1
}

# ── GitHub token (DPAPI-encrypted) ──────────────────────────────────
# The token is used only for API calls (release JSON, checks). File
# downloads always run anonymously - public content needs no auth, so a
# rejected or expired token cannot break an update. With -NoAuth the
# token stays unread at all.
$script:token = $null
$tokenFile = Join-Path $TargetDir '.github-token.dpapi'
if ($NoAuth) {
    Write-Host "  Token: not used (-NoAuth)" -ForegroundColor DarkGray
} elseif (Test-Path -LiteralPath $tokenFile) {
    try {
        $raw = (Get-Content -LiteralPath $tokenFile -Raw).Trim()
        $sec = $raw | ConvertTo-SecureString -ErrorAction Stop
        $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
        try { $script:token = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr).Trim() }
        finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
    } catch {
        Write-Host "  Warning: Cannot decrypt token: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

if ($script:token) {
    # Probe once, now that the saved token is the real value: an expired or
    # revoked token would answer 401/403 on every request, so the run goes
    # anonymous at once instead of printing the same rejection five times.
    # -o NUL and no --fail: the HTTP status comes from -w, so the message can
    # name it (curl exit 22 only says 'a 4xx happened'). A transport failure
    # leaves the token alone - a bad line says nothing about the token.
    $probeArgs = @('-sS', '--retry', '1', '--connect-timeout', '5', '--max-time', '15',
        '-o', 'NUL', '-w', '%{http_code}', '-H', 'Accept: application/vnd.github.v3+json',
        '-H', ("Authorization: token $script:token"), 'https://api.github.com/rate_limit')
    $probe = Invoke-CurlWithApiFallback -CurlArgs $probeArgs -Url 'https://api.github.com/rate_limit'
    $probeCode = ("$($probe.Out)".Trim())
    if ($probe.Code -eq 0 -and $probeCode -match '^(401|403)$') {
        Write-Host "  Saved token rejected (HTTP $probeCode) - disabled for this run; re-save via mumu-menu [K]." -ForegroundColor DarkGray
        $script:token = $null
    }
}
if ($script:token) {
    Write-Host "  Token: loaded" -ForegroundColor DarkGray
} else {
    Write-Host "  Token: not found (60 req/hr limit)" -ForegroundColor DarkGray
}
# Anonymous quota gate. With 0 requests left every api.github.com download
# answers 403, and curl prints one error line per file - the field report had
# six of them before the mirror took over. Ask once, then start each file at
# the mirror. -s keeps curl quiet: no -S, so an expected 403 prints nothing.
if (-not $script:token) {
    $quotaFile = Join-Path ([System.IO.Path]::GetTempPath()) ('gh_quota_' + [Guid]::NewGuid().ToString('N') + '.json')
    $null = & $script:CurlExe -s --max-time 10 -o $quotaFile 'https://api.github.com/rate_limit'
    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $quotaFile -PathType Leaf)) {
        try {
            $quota = (Get-Content -LiteralPath $quotaFile -Raw | ConvertFrom-Json)
            if ($quota.rate -and [int]$quota.rate.remaining -le 0) {
                $script:ApiQuotaExhausted = $true
                Write-Host '  Anonymous GitHub API quota is used up - downloads go through the CDN mirror.' -ForegroundColor DarkGray
            }
        } catch {
            Write-Debug "Quota probe parse failed: $($_.Exception.Message)"
        }
        Remove-Item -LiteralPath $quotaFile -Force -ErrorAction SilentlyContinue
    }
}
# The 'cdn' source asks for the mirror on every file, whether or not the
# GitHub API answers. One flag drives the download path.
$script:MirrorFirstDownloads = $script:ApiQuotaExhausted
if ($script:PreferredSource -eq 'cdn') {
    $script:MirrorFirstDownloads = $true
}
if ($script:PreferredSource -eq 'cdn' -and -not $script:ApiQuotaExhausted) {
    Write-Host '  Source cdn - downloads start at the CDN mirror.' -ForegroundColor DarkGray
}
Write-Host ''

# ── Helper: curl GET with retry and auth fallback ───────────────────
function Invoke-CurlGet {
    param([string]$Url)
    # -sS prints every 4xx as a curl line. While the anonymous quota is used
    # up that is one expected 403 per call, so the run goes quiet (-s) and the
    # caller reports the outcome itself.
    $quietFlag = if ($script:ApiQuotaExhausted) { '-s' } else { '-sS' }
    for ($attempt = 1; $attempt -le $maxRetries; $attempt++) {
        $curlArgs = @($quietFlag, '--fail') + $script:CurlRetryArgs + @('--connect-timeout', '5', '--max-time', '15', '-H', 'Accept: application/vnd.github.v3+json')
        if ($script:token) { $curlArgs += @('-H', "Authorization: token $script:token") }
        $curlArgs += $Url
        $r = Invoke-CurlWithApiFallback -CurlArgs $curlArgs -Url $Url
        $result = $r.Out
        if ($r.Code -eq 0 -and $result) {
            $resultStr = @($result) | Out-String
            # Bad credentials fallback — retry without token
            if ($script:token -and $resultStr -match '"message"\s*:\s*"Bad credentials"') {
                Write-Host "  Token rejected — retrying without auth..." -ForegroundColor Yellow
                # One-time disable at SCRIPT scope: a plain assignment inside
                # a function only shadows the script variable, so the next
                # request re-attached the rejected token and repeated the
                # round-trip (v1.22.43 field report: one line per request).
                $script:token = $null
                Write-Host "  Saved token disabled for this run - re-save via mumu-menu [K] (DPAPI) or use -NoAuth." -ForegroundColor DarkGray
                $noAuthArgs = @($quietFlag, '--fail') + $script:CurlRetryArgs + @('--connect-timeout', '5', '--max-time', '15', '-H', 'Accept: application/vnd.github.v3+json', $Url)
                $r2 = Invoke-CurlWithApiFallback -CurlArgs $noAuthArgs -Url $Url
                $result2 = $r2.Out
                if ($r2.Code -eq 0 -and $result2) {
                    return (@($result2) | Out-String)
                }
                return $null
            }
            return $resultStr
        }
        # --fail suppresses the HTTP-error body, so a real 401 never reaches
        # the 'Bad credentials' check above: curl exits 22 with no output.
        # Retry the SAME URL once WITHOUT auth - if anonymous succeeds, the
        # attached token is the problem: disable it for the run. A genuine
        # 404/5xx fails anonymously too, so a valid token is never blamed.
        if ($script:token -and $r.Code -eq 22) {
            Write-Host "  HTTP error with token attached (curl exit 22) - retrying without auth..." -ForegroundColor Yellow
            $noAuthArgs = @($quietFlag, '--fail') + $script:CurlRetryArgs + @('--connect-timeout', '5', '--max-time', '15', '-H', 'Accept: application/vnd.github.v3+json', $Url)
            $r2 = Invoke-CurlWithApiFallback -CurlArgs $noAuthArgs -Url $Url
            $result2 = $r2.Out
            if ($r2.Code -eq 0 -and $result2) {
                $script:token = $null
                Write-Host "  Saved token rejected - disabled for this run; re-save via mumu-menu [K] (DPAPI) or use -NoAuth." -ForegroundColor DarkGray
                return (@($result2) | Out-String)
            }
        }
        if ($attempt -lt $maxRetries) {
            Write-Host "  Attempt $attempt failed (curl exit $($r.Code)) - retrying in ${retryDelay}s..." -ForegroundColor Yellow
            Start-Sleep -Seconds $retryDelay
        }
    }
    return $null
}

# Latest published GitHub release tag, used as the version floor for the
# Layero, GitFlic and GitLab mirrors. A mirror can lag main; installing an older
# release from it would silently downgrade the install. Only the GitHub
# release endpoint is authoritative here: the CDN .version can name the
# next release before that release is published. Returns '' when GitHub
# cannot answer - callers then warn and continue without the check.
function Get-LatestGitHubTag {
    $tag = ''
    $json = Invoke-CurlGet "$apiBase/releases/latest"
    if ($json) {
        try {
            $release = $json | ConvertFrom-Json
            if ($release.tag_name) { $tag = [string]$release.tag_name }
        } catch { Write-Debug "Latest release parse failed: $($_.Exception.Message)" }
    }
    return $tag
}

function Test-MirrorIsBehind {
    # True only when both tags parse and the mirror is older than the
    # latest release. Unknown tags never block an update on their own.
    param([string]$MirrorTag, [string]$LatestTag)
    if (-not $MirrorTag -or -not $LatestTag) { return $false }
    try {
        $m = [version]($MirrorTag.Trim().TrimStart([char[]]@('v', 'V')))
        $l = [version]($LatestTag.Trim().TrimStart([char[]]@('v', 'V')))
        return ($m -lt $l)
    } catch {
        Write-Debug "Version compare failed ($MirrorTag vs $LatestTag): $($_.Exception.Message)"
        return $false
    }
}

# ── Helper: mirror download (jsDelivr first, then raw) ──────────────
# Same pinned commit, byte-identical bodies. -s without -S keeps curl quiet:
# a 403 here (.cmd files are refused by jsDelivr) is expected and handled by
# the next URL, so it must not print anything. Native stderr is never
# redirected: under PS 5.1 with ErrorActionPreference=Stop that is a
# terminating error, so -s (silent) is the way to keep the console quiet.
function Save-FromMirror {
    param([string[]]$Urls, [string]$Dest)
    foreach ($u in $Urls) {
        if (Test-Path -LiteralPath $Dest) { Remove-Item -LiteralPath $Dest -Force -ErrorAction SilentlyContinue }
        $a = @('-s', '--fail', '--proto', '=https', '--proto-redir', '=https') + $script:CurlRetryArgs + @('--connect-timeout', '5', '--max-time', '20', '-o', $Dest, $u)
        $null = & $script:CurlExe @a
        if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $Dest -PathType Leaf) -and (Get-Item -LiteralPath $Dest).Length -gt 0) {
            return $true
        }
    }
    return $false
}

# Ordered mirror URLs for a contents-API URL: cdn.jsdelivr.net first, then
# raw.githubusercontent.com (jsDelivr answers 403 for some extensions).
function Get-MirrorUrls {
    param([string]$Url)
    $list = @()
    if ($Url -match '^https://api\.github\.com/repos/([^/]+/[^/]+)/contents/(.+)\?ref=([^&]+)$') {
        $mRepo = $Matches[1]
        $mPath = $Matches[2]
        $mRef = $Matches[3]
        $mPath = $mPath -replace '(^|/)\./', '$1'
        $list += "https://cdn.jsdelivr.net/gh/$mRepo@$mRef/$mPath"
        $list += "https://raw.githubusercontent.com/$mRepo/$mRef/$mPath"
    }
    return $list
}

# ── Helper: Download file with curl and auth fallback ───────────────
function Download-File {
    param([string]$Url, [string]$Dest)
    if (-not $script:CurlExe) {
        $script:CurlExe = if (Get-Command curl.exe -ErrorAction SilentlyContinue) { 'curl.exe' }
                          elseif (Get-Command curl -CommandType Application -ErrorAction SilentlyContinue) { 'curl' }
                          else { 'curl.exe' }
    }
    for ($attempt = 1; $attempt -le $maxRetries; $attempt++) {
        $tmpFile = $Dest + '.tmp'
        # HTTPS only: --proto pins the first request, --proto-redir every hop
        # curl follows with -L, so a redirect cannot downgrade a release file
        # to plain http. Non-https URLs (the file:// fixtures used by
        # tests/test-bootstrap-update.ps1) get no flags, so the hardening
        # leaves the offline harness untouched.
        $protoArgs = if ($Url -match '^https://') { @('--proto', '=https', '--proto-redir', '=https') } else { @() }
        # Public content: a download never carries the token. The GitHub token
        # stays on the API calls (release JSON, rate-limit probe), so a
        # rejected token cannot break an update.
        $dlArgs = @('-sS', '--fail') + $protoArgs + $script:CurlRetryArgs + @('--connect-timeout', '5', '--max-time', '15', '-L', '-H', 'Accept: application/vnd.github.v3.raw', '-o', $tmpFile)
        $dlArgs += $Url
        $mirrorUrls = @(Get-MirrorUrls -Url $Url)
        if ($mirrorUrls.Count -gt 0 -and $script:MirrorFirstDownloads) {
            # Mirror first: either the source is 'cdn', or the api call can
            # only answer 403 (quota used up). Skipping it means no curl error
            # per file. Content is public; the token is never attached.
            if ($script:MirrorFirstNotice -ne $true) {
                Write-Host '  Downloads start at the CDN mirror.' -ForegroundColor DarkGray
                $script:MirrorFirstNotice = $true
            }
            $haveBody = Save-FromMirror -Urls $mirrorUrls -Dest $tmpFile
        } else {
            $dl = Invoke-CurlWithApiFallback -CurlArgs $dlArgs -Url $Url
            $haveBody = ($dl.Code -eq 0 -and (Test-Path -LiteralPath $tmpFile) -and (Get-Item -LiteralPath $tmpFile).Length -gt 0)
            # curl exit 22 is an HTTP error: 403 means the anonymous quota ran
            # out mid-run, so later files start at the mirror instead of
            # repeating the failing api call.
            if (-not $haveBody -and $dl.Code -eq 22 -and $mirrorUrls.Count -gt 0) {
                # 403 = quota used up: later files start at the mirror.
                $script:ApiQuotaExhausted = $true
                $script:MirrorFirstDownloads = $true
            }
        }
        if (-not $haveBody) {
            # Mirror fallback for the same pinned commit: cdn.jsdelivr.net
            # first, then raw.githubusercontent.com. A stale GitHub edge
            # cannot serve the wrong blob by construction, and the
            # post-download SHA-256 gate below still validates every byte.
            # No -L: the mirror answers directly, and redirects must not lead
            # to an unexpected host (project invariant, v1.13.3).
            if (Test-Path -LiteralPath $tmpFile) { Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue }
            if ($mirrorUrls.Count -gt 0) {
                Write-Host '  api.github.com failed - retrying via the CDN mirror...' -ForegroundColor DarkGray
                $haveBody = Save-FromMirror -Urls $mirrorUrls -Dest $tmpFile
            }
            # Last resort: the saved token. Anonymous stays the default, so a
            # rejected token cannot break an update; a valid one still rescues
            # an IP whose 60/hour anon quota is exhausted.
            if (-not $haveBody -and $script:token) {
                Write-Host '  anonymous download failed - retrying with the saved token...' -ForegroundColor DarkGray
                $tokenDl = @('-sS', '--fail') + $protoArgs + $script:CurlRetryArgs + @('--connect-timeout', '5', '--max-time', '15', '-L', '-H', 'Accept: application/vnd.github.v3.raw', '-o', $tmpFile, '-H', ("Authorization: token $script:token"), $Url)
                $dl3 = Invoke-CurlWithApiFallback -CurlArgs $tokenDl -Url $Url
                $haveBody = ($dl3.Code -eq 0 -and (Test-Path -LiteralPath $tmpFile) -and (Get-Item -LiteralPath $tmpFile).Length -gt 0)
                if (-not $haveBody -and (Test-Path -LiteralPath $tmpFile)) { Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue }
            }
            if (-not $haveBody -and $attempt -lt $maxRetries) {
                Write-Host "  Attempt $attempt failed - retrying in ${retryDelay}s..." -ForegroundColor Yellow
                Start-Sleep -Seconds $retryDelay
            }
        }
        if ($haveBody) {
            $size = (Get-Item -LiteralPath $tmpFile).Length
            # Validate: detect JSON error or metadata instead of raw content.
            # JSON checks apply ONLY when the body actually starts with '{':
            # raw scripts legitimately contain JSON-looking strings, and an
            # unanchored match false-positived on mumu-menu.ps1 itself.
            try {
                $body = [System.IO.File]::ReadAllText($tmpFile)
                $isJsonBody = $body.TrimStart().StartsWith('{')
                if ($isJsonBody -and $body -match '"message"\s*:\s*"Bad credentials"') {
                    # Anonymous downloads cannot legitimately see this body; a
                    # private repo is the only way, and this tool's repo is public.
                    Remove-Item -LiteralPath $tmpFile -Force
                    return 0
                }
                if ($isJsonBody -and $body -match '"message"\s*:\s*"') {
                    $errMsg = if ($body -match '"message"\s*:\s*"([^"]+)"') { $Matches[1] } else { 'API error' }
                    # Rate-limited / auth error body: try the mirror before failing.
                    $bodyMirrors = @(Get-MirrorUrls -Url $Url)
                    if ($bodyMirrors.Count -gt 0) {
                        Write-Host "  api.github.com failed ($errMsg) - retrying via the CDN mirror..." -ForegroundColor DarkGray
                        Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue
                        if (Save-FromMirror -Urls $bodyMirrors -Dest $tmpFile) {
                            Move-Item -LiteralPath $tmpFile -Destination $Dest -Force
                            return (Get-Item -LiteralPath $Dest).Length
                        }
                    }
                    Remove-Item -LiteralPath $tmpFile -Force
                    Write-Host "  Error: $errMsg" -ForegroundColor Red
                    return 0
                }
                if ($isJsonBody -and $body -match '"encoding"\s*:\s*"base64"') {
                    Remove-Item -LiteralPath $tmpFile -Force
                    Write-Host "  Error: Received JSON metadata instead of raw file" -ForegroundColor Red
                    return 0
                }
                if ($isJsonBody -and $body -match '"name"\s*:\s*"' -and $body -match '"_links"') {
                    Remove-Item -LiteralPath $tmpFile -Force
                    Write-Host "  Error: Received JSON metadata instead of raw file" -ForegroundColor Red
                    return 0
                }
            } catch {
                Write-Debug "Validation failed: $($_.Exception.Message)"
            }
            Move-Item -LiteralPath $tmpFile -Destination $Dest -Force
            return $size
        }
        if (Test-Path -LiteralPath $tmpFile) { Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue }
    }
    return 0
}

# ── Post-download SHA-256 verification (parity with [U], issue #20) ──
# Same hashing rules as mumu-menu.ps1's Get-ContentHash: CR stripped, BOM
# stripped, trailing whitespace trimmed (mirrors Invoke-CurlGet, which
# Out-Strings the response body without the blob's trailing newline).
function Get-ContentHash {
    param([string]$Text)
    $norm = $Text -replace "`r", ''
    $norm = $norm.TrimStart([char]0xFEFF).TrimEnd()
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        ([BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($norm))) -replace '-', '')
    } finally {
        $sha.Dispose()
    }
}

# Raw byte-exact fetch for hashing. Invoke-CurlGet (used for release JSON)
# captures output through cmd /c, which decodes in the console OEM codepage -
# any non-ASCII content (the README/SKILL are largely Cyrillic) would be
# mangled and produce garbage reference hashes (caught live in v1.20.2).
# Mirrors the menu's Invoke-GitHubGet: curl writes to a temp file, bytes are
# read and decoded as UTF-8. Returns the decoded string or $null.
function Invoke-CurlGetRaw {
    param([string]$Url)
    $tmpFile = Join-Path $env:TEMP ('gh_raw_' + [Guid]::NewGuid().ToString('N') + '.bin')
    try {
        # Same HTTPS pin as Download-File: this call also writes a file.
        $protoArgs = if ($Url -match '^https://') { @('--proto', '=https', '--proto-redir', '=https') } else { @() }
        # Quiet while the anonymous quota is used up: the 403 is expected.
        $quietFlag = if ($script:ApiQuotaExhausted) { '-s' } else { '-sS' }
        $curlArgs = @($quietFlag, '--fail') + $protoArgs + $script:CurlRetryArgs + @('--connect-timeout', '5', '--max-time', '15', '-H', 'Accept: application/vnd.github.raw', '-o', $tmpFile)
        if ($script:token) { $curlArgs += @('-H', "Authorization: token $script:token") }
        $curlArgs += $Url
        $r = Invoke-CurlWithApiFallback -CurlArgs $curlArgs -Url $Url
        if ($r.Code -eq 0 -and (Test-Path -LiteralPath $tmpFile -PathType Leaf) -and (Get-Item -LiteralPath $tmpFile).Length -gt 0) {
            return ([System.Text.Encoding]::UTF8.GetString([System.IO.File]::ReadAllBytes($tmpFile))).TrimEnd()
        }
        return $null
    } catch {
        Write-Debug "Raw fetch failed: $($_.Exception.Message)"
        return $null
    } finally {
        Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue
    }
}

# Issue #22: a 40-hex SHA gate. The contents API resolves ?ref=<tag> at
# fetch time, so a CDN edge can serve the previous commit's blob after a
# tag push. A commit SHA is immutable - requests through a pinned URL are
# immune by construction.
function Test-GitSha {
    param([string]$S)
    return ($S -match '^[0-9a-fA-F]{40}$')
}

# Expected SHA-256 per file, from the tag content via the contents API
# (bodies that start with '{' are API errors/rate limits - skipped, never
# treated as content; a missing entry means 'unknown', not 'zero').
# The tag URL is pinned to the tag's commit SHA first (issue #22): the
# contents API resolves ?ref=<tag> at fetch time, so an edge can serve the
# previous commit's blob minutes after the tag push. A commit SHA is
# immutable - a stale read is impossible by construction.
function Get-ExpectedHashes {
    param([string]$Tag, [string[]]$Names)
    $result = @{}
    $ref = $Tag
    if ($Tag -and -not (Test-GitSha $Tag)) {
        try {
            $r = Invoke-CurlGetRaw "https://api.github.com/repos/$repo/git/ref/tags/$Tag"
            $t = if ($r) { $r.Trim() } else { '' }
            if ($t -and -not ($t.StartsWith('{') -and $t -match '"message"\s*:\s*')) {
                $obj = ($t | ConvertFrom-Json).object
                if ($obj -and $obj.sha -and (Test-GitSha $obj.sha)) {
                    $ref = $obj.sha
                    if ($obj.type -eq 'tag') {
                        $r2 = Invoke-CurlGetRaw "https://api.github.com/repos/$repo/git/tags/$($obj.sha)"
                        $t2 = if ($r2) { $r2.Trim() } else { '' }
                        if ($t2 -and -not ($t2.StartsWith('{') -and $t2 -match '"message"\s*:\s*')) {
                            $obj2 = ($t2 | ConvertFrom-Json).object
                            if ($obj2 -and $obj2.sha -and (Test-GitSha $obj2.sha)) { $ref = $obj2.sha }
                        }
                    }
                }
            }
        } catch {
            Write-Debug "Ref resolve failed for ${Tag}: $($_.Exception.Message)"
        }
    }
    foreach ($n in $Names) {
        Write-Host "    $n" -ForegroundColor DarkGray -NoNewline
        try {
            $remote = Invoke-CurlGetRaw "https://api.github.com/repos/$repo/contents/$n`?ref=$ref"
            if (-not $remote) { Write-Host " (skip)" -ForegroundColor DarkGray; continue }
            $t = $remote.TrimEnd()
            if ($t.StartsWith('{') -and $t -match '"message"\s*:\s*"') { Write-Host " (skip)" -ForegroundColor DarkGray; continue }
            $result[$n] = Get-ContentHash $t
            Write-Host " OK" -ForegroundColor DarkGray
        } catch {
            Write-Debug "Expected hash fetch failed for ${n}: $($_.Exception.Message)"
            Write-Host " (skip)" -ForegroundColor DarkGray
        }
    }
    return $result
}

# ── Shared install steps (used by both update sources) ───────────────
# The GitHub path ends the same way: back up what is
# there, then place every new file. Keeping both steps here stops the two
# sources from drifting apart.
function Get-UpdateDestination {
    param([string]$Name, [string]$TargetDir)
    $dest = Join-Path $TargetDir $Name
    # The updater itself goes to .new: never overwrite the running script.
    if ($Name -eq 'bootstrap-update.ps1') { $dest = "$dest.new" }
    return $dest
}

function Install-UpdateFile {
    param([string]$Source, [string]$Name, [string]$TargetDir)
    $dest = Get-UpdateDestination -Name $Name -TargetDir $TargetDir
    $dir = Split-Path -Parent $dest
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $tmp = Join-Path $dir ('.' + [System.IO.Path]::GetFileName($dest) + '.' + [Guid]::NewGuid().ToString('N') + '.tmp')
    Copy-Item -LiteralPath $Source -Destination $tmp -Force
    if (Test-Path -LiteralPath $dest -PathType Leaf) { Remove-Item -LiteralPath $dest -Force -ErrorAction Stop }
    Move-Item -LiteralPath $tmp -Destination $dest -Force -ErrorAction Stop
    return $dest
}

# Copies the current files into backup\<timestamp> before anything is
# replaced. Returns the backup path, or $null when nothing existed yet
# (a fresh install has nothing to back up).
function Backup-UpdateFiles {
    param([string[]]$UpdateFiles, [string]$TargetDir)
    $dir = Join-Path $TargetDir ("backup\" + (Get-Date -Format 'yyyyMMdd_HHmmss'))
    $copied = $false
    foreach ($f in $UpdateFiles) {
        $src = Join-Path $TargetDir $f
        if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { continue }
        if (-not $copied) {
            New-Item -Path $dir -ItemType Directory -Force | Out-Null
            Write-Host "  Backup: $dir" -ForegroundColor DarkGray
            $copied = $true
        }
        Copy-Item -LiteralPath $src -Destination (Join-Path $dir $f) -Force
    }
    if ($copied) { Write-Host ''; return $dir }
    return $null
}

function Get-FileSha256 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

# ── GitFlic source ───────────────────────────────────────────────────
# The "gitflic.ru" option in the settings window installs from
# https://gitflic.ru/project/kinfe331/mumumanager-cli-menu by cloning it
# (branch master). GitFlic serves no anonymous raw-file HTTP (every path
# redirects to the login page), but an anonymous git clone works, so the
# clone IS the download. The clone is gated before anything is installed:
# every shipped file must be present, .version must be well-formed and
# match mumu-menu.ps1's own $scriptVer, and when the synced repository
# carries update-bundle.sha256 every file must also match it byte for
# byte (same manifest format as the Layero bundle). Without a manifest the
# integrity proof is TLS to gitflic.ru plus git's own object hashing
# during checkout. Anonymous clone first; the saved deploy token ([GF]
# store type deploy-token, or GITFLIC_DEPLOY_TOKEN) is only a rescue
# attempt. GitFlic does NOT accept a personal API token for HTTPS git
# operations (docs.gitflic.ru: the access token works against the REST
# API only; git push over HTTPS needs an SSH key, and the HTTPS token
# form is the project deploy token with username = token creator alias.
# Verified live: three API-token URL forms all failed with
# 'Authentication failed'). Anything missing falls back to the GitHub
# path - never to an unverified install.
function Find-GitExe {
    $cmd = Get-Command -Name 'git' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd -and $cmd.Source) { return $cmd.Source }
    $candidates = @((Join-Path $env:ProgramFiles 'Git\cmd\git.exe'), (Join-Path ${env:ProgramFiles(x86)} 'Git\cmd\git.exe'), (Join-Path $env:LOCALAPPDATA 'Programs\Git\cmd\git.exe'), 'C:\Tools\Git\cmd\git.exe')
    if ($env:GIT_EXE) { $candidates = @($env:GIT_EXE) + $candidates }
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return $c }
    }
    return ''
}

# ── Self-hosted GitLab helpers ──────────────────────────────────────
function Get-GitLabApiBase {
    # https for any host; plain http only for loopback (local emulation).
    param([string]$BaseUrl = $script:GitLabBaseUrl)
    if (-not $BaseUrl) { return '' }
    $b = $BaseUrl.Trim().TrimEnd('/')
    if ($b -match '^https://[^\s''"<>]+$') { return $b }
    if ($b -match '^http://(localhost|127\.0\.0\.1|\[::1\])(:\d+)?$') { return $b } # DevSkim: ignore DS137138,DS162092
    return ''
}
function Invoke-GitLabApiGet {
    # GET a GitLab API URL with curl. The token travels in a header, never in
    # the URL. Returns @{ Code; Out }.
    param([string]$ApiUrl, [string]$Token = $script:GitLabToken, [string]$OutFile = '')
    $curlArgs = @('-sS', '--fail', '--connect-timeout', '10', '--max-time', '30') + @($script:CurlRetryArgs)
    if ($ApiUrl -match '^https://') { $curlArgs += @('--proto', '=https', '--proto-redir', '=https') }
    if ($Token) { $curlArgs += @('--header', "PRIVATE-TOKEN: $Token") }
    if ($OutFile) { $curlArgs += @('-o', $OutFile) }
    # Wrap curl in try/catch: on pwsh, a non-zero exit with --fail raises a
    # terminating NativeCommandError under $ErrorActionPreference = 'Stop'.
    # Stderr stays unredirected (5.1 guard); $LASTEXITCODE carries curl's code.
    $out = $null
    try {
        $out = & $script:CurlExe @curlArgs -- $ApiUrl
    } catch {
        # Swallow NativeCommandError; $LASTEXITCODE already holds curl's code.
        Write-Debug "Invoke-GitLabApiGet: $($_.Exception.Message)"
    }
    return [pscustomobject]@{ Code = $LASTEXITCODE; Out = (($out | Out-String).Trim()) }
}

function Get-GitLabTokenForUpdate {
    # Saved GitLab token from the built-in [GL] DPAPI store in mumu-menu.ps1
    # (AST extraction, like the GitFlic rescue path). Env and settings are
    # already checked by the caller; nothing is written to disk or logged.
    if ($env:GITLAB_TOKEN) { return $env:GITLAB_TOKEN }
    $menuFile = Join-Path $PSScriptRoot 'mumu-menu.ps1'
    if (-not (Test-Path -LiteralPath $menuFile -PathType Leaf)) { return '' }
    try {
        $tokens = $null; $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($menuFile, [ref]$tokens, [ref]$errs)
        $names = @('Get-GitLabTokenStorePath', 'Protect-GitLabBytes', 'Unprotect-GitLabBytes', 'Save-GitLabTokenStore', 'Load-GitLabTokenStore', 'Get-GitLabToken')
        foreach ($fn in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
            if ($names -contains $fn.Name) { & ([ScriptBlock]::Create($fn.Extent.Text)) }
        }
        foreach ($assign in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)) {
            if ($assign.Left.Extent.Text -match 'GitLabTokenMetadata') { & ([ScriptBlock]::Create($assign.Extent.Text)) }
        }
        $t = Get-GitLabToken -Type 'api-token' -ErrorAction SilentlyContinue
        if ($t) { return $t }
    } catch { Write-Debug "GitLab token store read failed: $($_.Exception.Message)" }
    return ''
}

# Downloads the release file set through the GitLab API (repository tags +
# raw files) of any self-hosted GitLab. Returns @{ Dir; Version } or $null.
function Get-GitLabUpdateBundle {
    param([string[]]$Files, [string]$BaseUrl = $script:GitLabBaseUrl, [string]$Project = $script:GitLabProjectId, [string]$Token = $script:GitLabToken)
    if (-not $Token) {
        $Token = $script:GitLabToken
        if (-not $Token -and (Get-Command Get-GitLabTokenForUpdate -ErrorAction SilentlyContinue)) {
            $storedToken = Get-GitLabTokenForUpdate
            if ($storedToken) { $Token = $storedToken }
        }
    }
    $base = Get-GitLabApiBase -BaseUrl $BaseUrl
    if (-not $base) {
        Write-Host '  GitLab URL is missing or not https (http is allowed only for localhost) - rejected.' -ForegroundColor Yellow # DevSkim: ignore DS162092
        return $null
    }
    if (-not $Project) {
        Write-Host '  GitLab project is not set - fill it in the settings window.' -ForegroundColor Yellow
        return $null
    }
    $proj = [uri]::EscapeDataString($Project.Trim('/'))
    $api = "$base/api/v4/projects/$proj"
    $ref = ''
    $tags = Invoke-GitLabApiGet -ApiUrl "$api/repository/tags?per_page=1&order_by=updated&sort=desc" -Token $Token
    if ($tags.Code -eq 0 -and $tags.Out) {
        try {
            $parsed = $tags.Out | ConvertFrom-Json
            $first = @($parsed) | Select-Object -First 1
            if ($first -and $first.name) { $ref = [string]$first.name }
        } catch { Write-Debug "GitLab tags parse failed: $($_.Exception.Message)" }
    }
    if (-not $ref) {
        $projInfo = Invoke-GitLabApiGet -ApiUrl $api -Token $Token
        if ($projInfo.Code -eq 0 -and $projInfo.Out) {
            try {
                $pi = $projInfo.Out | ConvertFrom-Json
                if ($pi.default_branch) { $ref = [string]$pi.default_branch }
            } catch { Write-Debug "GitLab project parse failed: $($_.Exception.Message)" }
        }
    }
    if (-not $ref) {
        Write-Host '  GitLab API gave no tag and no default branch - check URL, project and token.' -ForegroundColor Yellow
        return $null
    }
    $workDir = Join-Path $env:TEMP ('mumu-gitlab-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $workDir -Force | Out-Null
    try {
        Write-Host "  Downloading from GitLab ($base, project $Project, ref $ref) ..." -ForegroundColor DarkGray
        $wanted = @($Files) + @('.version', 'update-bundle.sha256')
        foreach ($f in $wanted) {
            $dest = Join-Path $workDir $f
            $encFile = [uri]::EscapeDataString($f)
            $rawUrl = "$api/repository/files/$encFile/raw?ref=" + [uri]::EscapeDataString($ref)
            $r = Invoke-GitLabApiGet -ApiUrl $rawUrl -Token $Token -OutFile $dest
            if ($r.Code -ne 0) { Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue }
        }
        $missing = @($Files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $workDir $_) -PathType Leaf) })
        if ($missing.Count -gt 0) {
            Write-Host ('  GitLab bundle incomplete (missing: ' + ($missing -join ', ') + ') - rejected.') -ForegroundColor Yellow
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
            return $null
        }
        $ver = ''
        if (Test-Path -LiteralPath (Join-Path $workDir '.version') -PathType Leaf) {
            $ver = (Get-Content -LiteralPath (Join-Path $workDir '.version') -Raw).Trim()
        }
        if ($ver -notmatch '^v[0-9]+\.[0-9]+\.[0-9]+$') {
            Write-Host "  GitLab .version is malformed ('$ver') - rejected." -ForegroundColor Red
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
            return $null
        }
        $menuText = [System.IO.File]::ReadAllText((Join-Path $workDir 'mumu-menu.ps1'))
        $cloneVer = ''
        foreach ($line in ($menuText -split "`n" | Select-Object -First 320)) {
            if ($line -match "\`$scriptVer\s*=\s*'([0-9]+\.[0-9]+\.[0-9]+)'") { $cloneVer = $Matches[1]; break }
        }
        if (-not $cloneVer -or (('v' + $cloneVer) -ne $ver)) {
            Write-Host "  GitLab content version ($cloneVer) does not match its .version marker ($ver) - rejected." -ForegroundColor Red
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
            return $null
        }
        $manifest = Join-Path $workDir 'update-bundle.sha256'
        if (-not (Test-Path -LiteralPath $manifest -PathType Leaf)) {
            Write-Host '  GitLab bundle rejected: update-bundle.sha256 missing.' -ForegroundColor Red
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
            return $null
        }
        $expected = @{}
        foreach ($line in (Get-Content -LiteralPath $manifest)) {
            if ($line -match '^([0-9a-fA-F]{64})\s+\*?(.+)$') { $expected[$matches[2].Trim()] = $matches[1].ToLowerInvariant() }
        }
        $bad = @()
        foreach ($f in @($Files) + @('.version')) {
            if (-not $expected.ContainsKey($f)) { $bad += "$f not in manifest"; continue }
            if ((Get-FileSha256 -Path (Join-Path $workDir $f)) -ne $expected[$f]) { $bad += "$f hash mismatch" }
        }
        if ($bad.Count -gt 0) {
            Write-Host ('  GitLab bundle rejected: ' + ($bad -join ', ')) -ForegroundColor Red
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
            return $null
        }
        return @{ Dir = $workDir; Version = $ver }
    } catch {
        Write-Host "  GitLab bundle fetch failed: $($_.Exception.Message)" -ForegroundColor Yellow
        Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
        return $null
    }
}

function Get-GitFlicTokenForUpdate {
    # Deploy-token rescue credential (see the GitFlic source note above).
    # Env first (CI / one-off runs), then the built-in [GF] DPAPI store in
    # mumu-menu.ps1. The store functions are extracted by AST (never dot-source
    # the whole menu - it would start the interactive loop).
    if ($env:GITFLIC_DEPLOY_TOKEN) { return $env:GITFLIC_DEPLOY_TOKEN }
    $menuFile = Join-Path $PSScriptRoot 'mumu-menu.ps1'
    if (-not (Test-Path -LiteralPath $menuFile -PathType Leaf)) { return '' }
    try {
        $tokens = $null; $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($menuFile, [ref]$tokens, [ref]$errs)
        $names = @('Get-GitFlicTokenStorePath', 'Protect-GitFlicBytes', 'Unprotect-GitFlicBytes', 'Save-GitFlicTokenStore', 'Load-GitFlicTokenStore', 'Get-GitFlicToken')
        foreach ($fn in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
            if ($names -contains $fn.Name) { & ([ScriptBlock]::Create($fn.Extent.Text)) }
        }
        foreach ($assign in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)) {
            if ($assign.Left.Extent.Text -match 'GitFlicTokenMetadata') { & ([ScriptBlock]::Create($assign.Extent.Text)) }
        }
        $t = Get-GitFlicToken -Type 'deploy-token' -ErrorAction SilentlyContinue
        if ($t) { return $t }
    } catch { Write-Debug "GitFlic token store read failed: $($_.Exception.Message)" }
    return ''
}

# Returns @{ Dir = <cloned repo>; Version = <.version> } or $null.
function Get-GitFlicUpdateBundle {
    param([string[]]$Files)
    $gitExe = Find-GitExe
    if (-not $gitExe) {
        Write-Host '  git CLI not found - install Git for Windows or put git.exe on PATH (or set GIT_EXE).' -ForegroundColor Yellow
        return $null
    }
    $gitUrl = 'https://gitflic.ru/project/kinfe331/mumumanager-cli-menu.git'
    $workDir = Join-Path $env:TEMP ('mumu-gitflic-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    try {
        Write-Host '  Cloning the GitFlic repository (gitflic.ru) ...' -ForegroundColor DarkGray
        $null = & $gitExe clone --depth 1 --branch master --quiet -- $gitUrl $workDir
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $workDir '.version') -PathType Leaf)) {
            # Rescue attempt ONLY: anonymous stays the default, so a missing
            # or rejected token can never break the update.
            $gfToken = Get-GitFlicTokenForUpdate
            if ($gfToken) {
                Write-Host '  Anonymous clone failed - retrying with the saved GitFlic deploy token...' -ForegroundColor DarkGray
                Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
                # Documented HTTPS form (docs.gitflic.ru deploy token):
                # username = alias of the user who created the deploy
                # token, password = the deploy token itself. Env override
                # for the username: GITFLIC_TOKEN_USER.
                $gfUser = if ($env:GITFLIC_TOKEN_USER) { $env:GITFLIC_TOKEN_USER } elseif ($env:GITFLIC_USERNAME) { $env:GITFLIC_USERNAME } else { 'kinfe331' }
                $tokenUrl = 'https://' + $gfUser + ':' + $gfToken + '@gitflic.ru/project/kinfe331/mumumanager-cli-menu.git'
                $null = & $gitExe clone --depth 1 --branch master --quiet -- $tokenUrl $workDir
            }
            if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $workDir '.version') -PathType Leaf)) {
                Write-Host '  GitFlic clone failed or the repository has no .version yet - rejected.' -ForegroundColor Yellow
                Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
                return $null
            }
        }
        $missing = @($Files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $workDir $_) -PathType Leaf) })
        if ($missing.Count -gt 0) {
            Write-Host ('  GitFlic bundle incomplete (missing: ' + ($missing -join ', ') + ') - the GitFlic repository is not synced yet; rejected.') -ForegroundColor Yellow
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
            return $null
        }
        $ver = (Get-Content -LiteralPath (Join-Path $workDir '.version') -Raw).Trim()
        if ($ver -notmatch '^v[0-9]+\.[0-9]+\.[0-9]+$') {
            Write-Host "  GitFlic .version is malformed ('$ver') - rejected." -ForegroundColor Red
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
            return $null
        }
        $menuText = [System.IO.File]::ReadAllText((Join-Path $workDir 'mumu-menu.ps1'))
        $cloneVer = ''
        foreach ($line in ($menuText -split "`n" | Select-Object -First 320)) {
            if ($line -match "\`$scriptVer\s*=\s*'([0-9]+\.[0-9]+\.[0-9]+)'") { $cloneVer = $Matches[1]; break }
        }
        if (-not $cloneVer -or (('v' + $cloneVer) -ne $ver)) {
            Write-Host "  GitFlic content version ($cloneVer) does not match its .version marker ($ver) - rejected." -ForegroundColor Red
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
            return $null
        }
        $manifest = Join-Path $workDir 'update-bundle.sha256'
        if (Test-Path -LiteralPath $manifest -PathType Leaf) {
            $expected = @{}
            foreach ($line in (Get-Content -LiteralPath $manifest)) {
                if ($line -match '^([0-9a-fA-F]{64})\s+\*?(.+)$') { $expected[$matches[2].Trim()] = $matches[1].ToLowerInvariant() }
            }
            $bad = @()
            foreach ($f in @($Files) + @('.version')) {
                if (-not $expected.ContainsKey($f)) { $bad += "$f not in manifest"; continue }
                if ((Get-FileSha256 -Path (Join-Path $workDir $f)) -ne $expected[$f]) { $bad += "$f hash mismatch" }
            }
            if ($bad.Count -gt 0) {
                Write-Host ('  GitFlic bundle rejected: ' + ($bad -join ', ')) -ForegroundColor Red
                Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
                return $null
            }
        }
        return @{ Dir = $workDir; Version = $ver }
    } catch {
        Write-Host "  GitFlic bundle fetch failed: $($_.Exception.Message)" -ForegroundColor Yellow
        Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
        return $null
    }
}

# ── Layero source ────────────────────────────────────────────────────
# The "layero" option installs the release file set from the project's
# static site on Layero (https://mumumanager-cli-menu.layero.app).
# The site is built from the repository by `npm run build` (layero.json):
# dist/ holds the shipped files, .version and update-bundle.sha256. Same
# gates as the GitLab bundle: every file present, .version == $scriptVer,
# manifest match when update-bundle.sha256 is served.
function Get-LayeroBaseUrl {
    # https for any host; plain http only for loopback (local emulation).
    param([string]$BaseUrl = $script:LayeroBaseUrl)
    if (-not $BaseUrl) { return '' }
    $b = $BaseUrl.Trim().TrimEnd('/')
    if ($b -match '^https://[^\s''"<>]+$') { return $b }
    if ($b -match '^http://(localhost|127\.0\.0\.1|\[::1\])(:\d+)?(/[^\s''"<>]*)?$') { return $b } # DevSkim: ignore DS137138,DS162092
    return ''
}

function Get-LayeroUpdateBundle {
    param([string[]]$Files, [string]$BaseUrl = $script:LayeroBaseUrl)
    $base = Get-LayeroBaseUrl -BaseUrl $BaseUrl
    if (-not $base) {
        Write-Host '  Layero URL is missing or not https (http is allowed only for localhost) - rejected.' -ForegroundColor Yellow # DevSkim: ignore DS162092
        return $null
    }
    $workDir = Join-Path $env:TEMP ('mumu-layero-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $workDir -Force | Out-Null
    try {
        Write-Host "  Downloading from Layero ($base) ..." -ForegroundColor DarkGray
        $wanted = @($Files) + @('.version', 'update-bundle.sha256')
        foreach ($f in $wanted) {
            $dest = Join-Path $workDir $f
            $url = "$base/$f"
            $curlArgs = @('-sS', '--fail', '--connect-timeout', '10', '--max-time', '30') + @($script:CurlRetryArgs)
            if ($url -match '^https://') { $curlArgs += @('--proto', '=https', '--proto-redir', '=https') }
            $curlArgs += @('-o', $dest)
            $null = & $script:CurlExe @curlArgs -- $url
            if ($LASTEXITCODE -ne 0) { Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue }
        }
        $missing = @($Files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $workDir $_) -PathType Leaf) })
        if ($missing.Count -gt 0) {
            Write-Host ('  Layero bundle incomplete (missing: ' + ($missing -join ', ') + ') - rejected.') -ForegroundColor Yellow
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
            return $null
        }
        $ver = ''
        if (Test-Path -LiteralPath (Join-Path $workDir '.version') -PathType Leaf) {
            $ver = (Get-Content -LiteralPath (Join-Path $workDir '.version') -Raw).Trim()
        }
        if ($ver -notmatch '^v[0-9]+\.[0-9]+\.[0-9]+$') {
            Write-Host "  Layero .version is malformed ('$ver') - rejected." -ForegroundColor Red
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
            return $null
        }
        $menuText = [System.IO.File]::ReadAllText((Join-Path $workDir 'mumu-menu.ps1'))
        $cloneVer = ''
        foreach ($line in ($menuText -split "`n" | Select-Object -First 320)) {
            if ($line -match "\`$scriptVer\s*=\s*'([0-9]+\.[0-9]+\.[0-9]+)'") { $cloneVer = $Matches[1]; break }
        }
        if (-not $cloneVer -or (('v' + $cloneVer) -ne $ver)) {
            Write-Host "  Layero content version ($cloneVer) does not match its .version marker ($ver) - rejected." -ForegroundColor Red
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
            return $null
        }
        $manifest = Join-Path $workDir 'update-bundle.sha256'
        if (-not (Test-Path -LiteralPath $manifest -PathType Leaf)) {
            Write-Host '  Layero bundle rejected: update-bundle.sha256 missing.' -ForegroundColor Red
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
            return $null
        }
        $expected = @{}
        foreach ($line in (Get-Content -LiteralPath $manifest)) {
            if ($line -match '^([0-9a-fA-F]{64})\s+\*?(.+)$') { $expected[$matches[2].Trim()] = $matches[1].ToLowerInvariant() }
        }
        $bad = @()
        foreach ($f in @($Files) + @('.version')) {
            if (-not $expected.ContainsKey($f)) { $bad += "$f not in manifest"; continue }
            if ((Get-FileSha256 -Path (Join-Path $workDir $f)) -ne $expected[$f]) { $bad += "$f hash mismatch" }
        }
        if ($bad.Count -gt 0) {
            Write-Host ('  Layero bundle rejected: ' + ($bad -join ', ')) -ForegroundColor Red
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
            return $null
        }
        return @{ Dir = $workDir; Version = $ver }
    } catch {
        Write-Host "  Layero bundle fetch failed: $($_.Exception.Message)" -ForegroundColor Yellow
        Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
        return $null
    }
}

# ── unpkg source ────────────────────────────────────────────────────
# The "unpkg" option installs the release file set from the npm package
# mumu-manager-cli-menu (published from this repository) through the
# unpkg.com CDN: https://unpkg.com/@mumu-manager/cli-menu@latest/<file>.
# Same gates as the Layero bundle: every file present, .version must match
# mumu-menu.ps1's $scriptVer, and update-bundle.sha256 when served.
function Get-UnpkgBaseUrl {
    # https for any host; plain http only for loopback (local emulation).
    param([string]$BaseUrl = $script:UnpkgBaseUrl)
    if (-not $BaseUrl) { return '' }
    $b = $BaseUrl.Trim().TrimEnd('/')
    if ($b -match '^https://[^\s''"<>]+$') { return $b }
    if ($b -match '^http://(localhost|127\.0\.0\.1|\[::1\])(:\d+)?(/[^\s''"<>]*)?$') { return $b } # DevSkim: ignore DS137138,DS162092
    return ''
}

function Get-UnpkgUpdateBundle {
    param([string[]]$Files, [string]$BaseUrl = $script:UnpkgBaseUrl, [string]$Package = $script:UnpkgPackage)
    $base = Get-UnpkgBaseUrl -BaseUrl $BaseUrl
    if (-not $base) {
        Write-Host '  unpkg URL is missing or not https (http is allowed only for localhost) - rejected.' -ForegroundColor Yellow # DevSkim: ignore DS162092
        return $null
    }
    $pkg = ([string]$Package).Trim()
    if (-not $pkg) {
        Write-Host '  unpkg package name is missing - rejected.' -ForegroundColor Yellow
        return $null
    }
    $pkgPath = $pkg -replace '/', '%2F'
    $workDir = Join-Path $env:TEMP ('mumu-unpkg-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $workDir -Force | Out-Null
    try {
        Write-Host "  Downloading from unpkg ($base/$pkg@latest) ..." -ForegroundColor DarkGray
        $wanted = @($Files) + @('.version', 'update-bundle.sha256')
        foreach ($f in $wanted) {
            $dest = Join-Path $workDir $f
            $url = "$base/$pkgPath@latest/$f"
            # -L: unpkg redirects @latest to the exact published version.
            $curlArgs = @('-sS', '--fail', '-L', '--connect-timeout', '10', '--max-time', '30') + @($script:CurlRetryArgs)
            if ($url -match '^https://') { $curlArgs += @('--proto', '=https', '--proto-redir', '=https') }
            $curlArgs += @('-o', $dest)
            $null = & $script:CurlExe @curlArgs -- $url
            if ($LASTEXITCODE -ne 0) { Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue }
        }
        $missing = @($Files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $workDir $_) -PathType Leaf) })
        if ($missing.Count -gt 0) {
            Write-Host ('  unpkg bundle incomplete (missing: ' + ($missing -join ', ') + ') - rejected.') -ForegroundColor Yellow
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
            return $null
        }
        $manifest = Join-Path $workDir 'update-bundle.sha256'
        if (-not (Test-Path -LiteralPath $manifest -PathType Leaf)) {
            Write-Host '  unpkg bundle rejected: update-bundle.sha256 missing.' -ForegroundColor Red
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
            return $null
        }
        $ver = ''
        if (Test-Path -LiteralPath (Join-Path $workDir '.version') -PathType Leaf) {
            $ver = (Get-Content -LiteralPath (Join-Path $workDir '.version') -Raw).Trim()
        }
        if ($ver -notmatch '^v[0-9]+\.[0-9]+\.[0-9]+$') {
            Write-Host "  unpkg .version is malformed ('$ver') - rejected." -ForegroundColor Red
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
            return $null
        }
        $menuText = [System.IO.File]::ReadAllText((Join-Path $workDir 'mumu-menu.ps1'))
        $cloneVer = ''
        foreach ($line in ($menuText -split "`n" | Select-Object -First 320)) {
            if ($line -match "\`$scriptVer\s*=\s*'([0-9]+\.[0-9]+\.[0-9]+)'") { $cloneVer = $Matches[1]; break }
        }
        if (-not $cloneVer -or (('v' + $cloneVer) -ne $ver)) {
            Write-Host "  unpkg content version ($cloneVer) does not match its .version marker ($ver) - rejected." -ForegroundColor Red
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
            return $null
        }
                $manifest = Join-Path $workDir 'update-bundle.sha256'
        $expected = @{}
        foreach ($line in (Get-Content -LiteralPath $manifest)) {
            if ($line -match '^([0-9a-fA-F]{64})\s+\*?(.+)$') { $expected[$matches[2].Trim()] = $matches[1].ToLowerInvariant() }
        }
        $bad = @()
        foreach ($f in @($Files) + @('.version')) {
            if (-not $expected.ContainsKey($f)) { $bad += "$f not in manifest"; continue }
            if ((Get-FileSha256 -Path (Join-Path $workDir $f)) -ne $expected[$f]) { $bad += "$f hash mismatch" }
        }
        if ($bad.Count -gt 0) {
            Write-Host ('  unpkg bundle rejected: ' + ($bad -join ', ')) -ForegroundColor Red
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
            return $null
        }

        return @{ Dir = $workDir; Version = $ver }
    } catch {
        Write-Host "  unpkg bundle fetch failed: $($_.Exception.Message)" -ForegroundColor Yellow
        Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
        return $null
    }
}

if ($PreferredSource -eq 'unpkg') {
    $versionPath = Join-Path $TargetDir '.version'
    $localVerEarly = ''
    if (Test-Path -LiteralPath $versionPath -PathType Leaf) {
        try { $localVerEarly = (Get-Content -LiteralPath $versionPath -Raw).Trim() } catch { Write-Debug "Version file read failed: $($_.Exception.Message)" }
    }
    $unpkgBundle = $null
    if ($NoVerify) {
        Write-Host '  -NoVerify does not apply to the unpkg source (download + version check is the check) - using GitHub.' -ForegroundColor Yellow
    } else {
        $unpkgBundle = Get-UnpkgUpdateBundle -Files $files
    }
    if ($unpkgBundle) {
        $latestTag = Get-LatestGitHubTag
        if (-not $latestTag) {
            Write-Host '  Could not check the latest GitHub release - installing the unpkg bundle without a freshness check.' -ForegroundColor Yellow
        } elseif (Test-MirrorIsBehind -MirrorTag $unpkgBundle.Version -LatestTag $latestTag) {
            Write-Host "  unpkg bundle is $($unpkgBundle.Version), but the latest GitHub release is $latestTag." -ForegroundColor Yellow
            Write-Host '  Refusing to install an older version - using GitHub instead.' -ForegroundColor Yellow
            Remove-Item -LiteralPath $unpkgBundle.Dir -Recurse -Force -ErrorAction SilentlyContinue
            $unpkgBundle = $null
        }
    }
    if (-not $unpkgBundle) {
        Write-Host '  unpkg source unavailable - using GitHub instead.' -ForegroundColor Yellow
    } else {
        $unpkgTag = $unpkgBundle.Version
        $unpkgMissing = @($files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $TargetDir $_) -PathType Leaf) })
        if ($WhatIf) {
            Write-Host ''
            Write-Host '=== Dry-run: unpkg update plan (nothing was downloaded or changed) ===' -ForegroundColor Cyan
            Write-Host "  Action:    $localVerEarly -> $unpkgTag" -ForegroundColor White
            Write-Host "  Target:    $TargetDir"
            Write-Host "  Files:     $($files -join ', ')"
            Write-Host "  Source:    unpkg npm package ($script:UnpkgPackage via $script:UnpkgBaseUrl), completeness + version consistency checked" -ForegroundColor DarkGray
            Write-Host "  .version:  would be set to $unpkgTag" -ForegroundColor DarkGray
            Write-Host ''
            Write-Host 'Run without -WhatIf to apply.' -ForegroundColor Green
            Remove-Item -LiteralPath $unpkgBundle.Dir -Recurse -Force -ErrorAction SilentlyContinue
            exit 0
        }
        if ($unpkgTag -eq $localVerEarly -and -not $Force -and $unpkgMissing.Count -eq 0) {
            Write-Host "  Up to date ($localVerEarly) - nothing to download." -ForegroundColor Green
            Write-Host '  Use -Force to re-download anyway.' -ForegroundColor DarkGray
            Remove-Item -LiteralPath $unpkgBundle.Dir -Recurse -Force -ErrorAction SilentlyContinue
            exit 0
        }
        if (-not (New-UpdateLock -Dir $TargetDir)) { exit 1 }
        try {
            $null = Backup-UpdateFiles -UpdateFiles $files -TargetDir $TargetDir
            Write-Host "  Local:  $localVerEarly" -ForegroundColor DarkGray
            Write-Host "  unpkg:  $unpkgTag" -ForegroundColor Green
            $unpkgOk = 0
            foreach ($f in $files) {
                $null = Install-UpdateFile -Source (Join-Path $unpkgBundle.Dir $f) -Name $f -TargetDir $TargetDir
                Write-Host "  $f" -ForegroundColor Yellow -NoNewline
                Write-Host '  OK  (unpkg package verified)' -ForegroundColor Green
                $unpkgOk++
            }
            [System.IO.File]::WriteAllText($versionPath, $unpkgTag, (New-Object System.Text.UTF8Encoding($false)))
            try { [System.IO.File]::WriteAllText((Join-Path $TargetDir '.update-pending'), $unpkgTag, (New-Object System.Text.UTF8Encoding($false))) } catch { Write-Debug "pending marker write failed: $($_.Exception.Message)" }
            Write-UpdateJournal -EventType 'update-ok' -From $localVerEarly -To $unpkgTag -Detail "$unpkgOk file(s) from unpkg ($script:UnpkgBaseUrl)"
            if (Apply-PendingUpdater -Dir $TargetDir -From $localVerEarly -To $unpkgTag) {
                Write-Host "  Updater refreshed: bootstrap-update.ps1 now matches $unpkgTag." -ForegroundColor Green
            } elseif (Test-Path -LiteralPath (Join-Path $TargetDir 'bootstrap-update.ps1.new')) {
                Write-Host '  Updater .new saved (file busy) - the menu will apply it at startup.' -ForegroundColor Yellow
            }
            Write-Host "Done: $unpkgOk file(s) updated to $unpkgTag (source: unpkg.com)" -ForegroundColor Green
            Write-Host 'Restart the menu to use the new version.' -ForegroundColor Green
        } finally {
            Remove-UpdateLock -Dir $TargetDir
            Remove-Item -LiteralPath $unpkgBundle.Dir -Recurse -Force -ErrorAction SilentlyContinue
        }
        exit 0
    }
}

if ($PreferredSource -eq 'layero') {
    $versionPath = Join-Path $TargetDir '.version'
    $localVerEarly = ''
    if (Test-Path -LiteralPath $versionPath -PathType Leaf) {
        try { $localVerEarly = (Get-Content -LiteralPath $versionPath -Raw).Trim() } catch { Write-Debug "Version file read failed: $($_.Exception.Message)" }
    }
    $layeroBundle = $null
    if ($NoVerify) {
        Write-Host '  -NoVerify does not apply to the Layero source (download + version check is the check) - using GitHub.' -ForegroundColor Yellow
    } else {
        $layeroBundle = Get-LayeroUpdateBundle -Files $files
    }
    if ($layeroBundle) {
        $latestTag = Get-LatestGitHubTag
        if (-not $latestTag) {
            Write-Host '  Could not check the latest GitHub release - installing the Layero bundle without a freshness check.' -ForegroundColor Yellow
        } elseif (Test-MirrorIsBehind -MirrorTag $layeroBundle.Version -LatestTag $latestTag) {
            Write-Host "  Layero bundle is $($layeroBundle.Version), but the latest GitHub release is $latestTag." -ForegroundColor Yellow
            Write-Host '  Refusing to install an older version - using GitHub instead.' -ForegroundColor Yellow
            Remove-Item -LiteralPath $layeroBundle.Dir -Recurse -Force -ErrorAction SilentlyContinue
            $layeroBundle = $null
        }
    }
    if (-not $layeroBundle) {
        Write-Host '  Layero source unavailable - using GitHub instead.' -ForegroundColor Yellow
    } else {
        $layeroTag = $layeroBundle.Version
        $layeroMissing = @($files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $TargetDir $_) -PathType Leaf) })
        if ($WhatIf) {
            Write-Host ''
            Write-Host '=== Dry-run: Layero update plan (nothing was downloaded or changed) ===' -ForegroundColor Cyan
            Write-Host "  Action:    $localVerEarly -> $layeroTag" -ForegroundColor White
            Write-Host "  Target:    $TargetDir"
            Write-Host "  Files:     $($files -join ', ')"
            Write-Host "  Source:    Layero static site ($script:LayeroBaseUrl), completeness + version consistency checked" -ForegroundColor DarkGray
            Write-Host "  .version:  would be set to $layeroTag" -ForegroundColor DarkGray
            Write-Host ''
            Write-Host 'Run without -WhatIf to apply.' -ForegroundColor Green
            Remove-Item -LiteralPath $layeroBundle.Dir -Recurse -Force -ErrorAction SilentlyContinue
            exit 0
        }
        if ($layeroTag -eq $localVerEarly -and -not $Force -and $layeroMissing.Count -eq 0) {
            Write-Host "  Up to date ($localVerEarly) - nothing to download." -ForegroundColor Green
            Write-Host '  Use -Force to re-download anyway.' -ForegroundColor DarkGray
            Remove-Item -LiteralPath $layeroBundle.Dir -Recurse -Force -ErrorAction SilentlyContinue
            exit 0
        }
        if (-not (New-UpdateLock -Dir $TargetDir)) { exit 1 }
        try {
            $null = Backup-UpdateFiles -UpdateFiles $files -TargetDir $TargetDir
            Write-Host "  Local:  $localVerEarly" -ForegroundColor DarkGray
            Write-Host "  Layero: $layeroTag" -ForegroundColor Green
            $layeroOk = 0
            foreach ($f in $files) {
                $null = Install-UpdateFile -Source (Join-Path $layeroBundle.Dir $f) -Name $f -TargetDir $TargetDir
                Write-Host "  $f" -ForegroundColor Yellow -NoNewline
                Write-Host '  OK  (Layero site verified)' -ForegroundColor Green
                $layeroOk++
            }
            [System.IO.File]::WriteAllText($versionPath, $layeroTag, (New-Object System.Text.UTF8Encoding($false)))
            try { [System.IO.File]::WriteAllText((Join-Path $TargetDir '.update-pending'), $layeroTag, (New-Object System.Text.UTF8Encoding($false))) } catch { Write-Debug "pending marker write failed: $($_.Exception.Message)" }
            Write-UpdateJournal -EventType 'update-ok' -From $localVerEarly -To $layeroTag -Detail "$layeroOk file(s) from the Layero site ($script:LayeroBaseUrl)"
            if (Apply-PendingUpdater -Dir $TargetDir -From $localVerEarly -To $layeroTag) {
                Write-Host "  Updater refreshed: bootstrap-update.ps1 now matches $layeroTag." -ForegroundColor Green
            } elseif (Test-Path -LiteralPath (Join-Path $TargetDir 'bootstrap-update.ps1.new')) {
                Write-Host '  Updater .new saved (file busy) - the menu will apply it at startup.' -ForegroundColor Yellow
            }
            Write-Host "Done: $layeroOk file(s) updated to $layeroTag (source: layero)" -ForegroundColor Green
            Write-Host 'Restart the menu to use the new version.' -ForegroundColor Green
        } finally {
            Remove-UpdateLock -Dir $TargetDir
            Remove-Item -LiteralPath $layeroBundle.Dir -Recurse -Force -ErrorAction SilentlyContinue
        }
        exit 0
    }
}

if ($PreferredSource -eq 'gitlab') {
    $versionPath = Join-Path $TargetDir '.version'
    $localVerEarly = ''
    if (Test-Path -LiteralPath $versionPath -PathType Leaf) {
        try { $localVerEarly = (Get-Content -LiteralPath $versionPath -Raw).Trim() } catch { Write-Debug "Version file read failed: $($_.Exception.Message)" }
    }
    $gitlabBundle = $null
    if ($NoVerify) {
        Write-Host '  -NoVerify does not apply to the GitLab source (API download + version check is the check) - using GitHub.' -ForegroundColor Yellow
    } else {
        $gitlabBundle = Get-GitLabUpdateBundle -Files $files
    }
    if ($gitlabBundle) {
        $latestTag = Get-LatestGitHubTag
        if (-not $latestTag) {
            Write-Host '  Could not check the latest GitHub release - installing the GitLab bundle without a freshness check.' -ForegroundColor Yellow
        } elseif (Test-MirrorIsBehind -MirrorTag $gitlabBundle.Version -LatestTag $latestTag) {
            Write-Host "  GitLab bundle is $($gitlabBundle.Version), but the latest GitHub release is $latestTag." -ForegroundColor Yellow
            Write-Host '  Refusing to install an older version - using GitHub instead.' -ForegroundColor Yellow
            Remove-Item -LiteralPath $gitlabBundle.Dir -Recurse -Force -ErrorAction SilentlyContinue
            $gitlabBundle = $null
        }
    }
    if (-not $gitlabBundle) {
        Write-Host '  GitLab source unavailable - using GitHub instead.' -ForegroundColor Yellow
    } else {
        $gitlabTag = $gitlabBundle.Version
        $gitlabMissing = @($files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $TargetDir $_) -PathType Leaf) })
        if ($WhatIf) {
            Write-Host ''
            Write-Host '=== Dry-run: GitLab update plan (nothing was downloaded or changed) ===' -ForegroundColor Cyan
            Write-Host "  Action:    $localVerEarly -> $gitlabTag" -ForegroundColor White
            Write-Host "  Target:    $TargetDir"
            Write-Host "  Files:     $($files -join ', ')"
            Write-Host "  Source:    GitLab API ($script:GitLabBaseUrl, project $script:GitLabProjectId), completeness + version consistency checked" -ForegroundColor DarkGray
            Write-Host "  .version:  would be set to $gitlabTag" -ForegroundColor DarkGray
            Write-Host ''
            Write-Host 'Run without -WhatIf to apply.' -ForegroundColor Green
            Remove-Item -LiteralPath $gitlabBundle.Dir -Recurse -Force -ErrorAction SilentlyContinue
            exit 0
        }
        if ($gitlabTag -eq $localVerEarly -and -not $Force -and $gitlabMissing.Count -eq 0) {
            Write-Host "  Up to date ($localVerEarly) - nothing to download." -ForegroundColor Green
            Write-Host '  Use -Force to re-download anyway.' -ForegroundColor DarkGray
            Remove-Item -LiteralPath $gitlabBundle.Dir -Recurse -Force -ErrorAction SilentlyContinue
            exit 0
        }
        if (-not (New-UpdateLock -Dir $TargetDir)) { exit 1 }
        try {
            $null = Backup-UpdateFiles -UpdateFiles $files -TargetDir $TargetDir
            Write-Host "  Local:  $localVerEarly" -ForegroundColor DarkGray
            Write-Host "  GitLab: $gitlabTag" -ForegroundColor Green
            $gitlabOk = 0
            foreach ($f in $files) {
                $null = Install-UpdateFile -Source (Join-Path $gitlabBundle.Dir $f) -Name $f -TargetDir $TargetDir
                Write-Host "  $f" -ForegroundColor Yellow -NoNewline
                Write-Host '  OK  (GitLab API verified)' -ForegroundColor Green
                $gitlabOk++
            }
            [System.IO.File]::WriteAllText($versionPath, $gitlabTag, (New-Object System.Text.UTF8Encoding($false)))
            try { [System.IO.File]::WriteAllText((Join-Path $TargetDir '.update-pending'), $gitlabTag, (New-Object System.Text.UTF8Encoding($false))) } catch { Write-Debug "pending marker write failed: $($_.Exception.Message)" }
            Write-UpdateJournal -EventType 'update-ok' -From $localVerEarly -To $gitlabTag -Detail "$gitlabOk file(s) from the GitLab API ($script:GitLabBaseUrl)"
            if (Apply-PendingUpdater -Dir $TargetDir -From $localVerEarly -To $gitlabTag) {
                Write-Host "  Updater refreshed: bootstrap-update.ps1 now matches $gitlabTag." -ForegroundColor Green
            } elseif (Test-Path -LiteralPath (Join-Path $TargetDir 'bootstrap-update.ps1.new')) {
                Write-Host '  Updater .new saved (file busy) - the menu will apply it at startup.' -ForegroundColor Yellow
            }
            Write-Host "Done: $gitlabOk file(s) updated to $gitlabTag (source: GitLab)" -ForegroundColor Green
            Write-Host 'Restart the menu to use the new version.' -ForegroundColor Green
        } finally {
            Remove-UpdateLock -Dir $TargetDir
            Remove-Item -LiteralPath $gitlabBundle.Dir -Recurse -Force -ErrorAction SilentlyContinue
        }
        exit 0
    }
}

if ($PreferredSource -eq 'gitflic') {
    $versionPath = Join-Path $TargetDir '.version'
    $localVerEarly = ''
    if (Test-Path -LiteralPath $versionPath -PathType Leaf) {
        try { $localVerEarly = (Get-Content -LiteralPath $versionPath -Raw).Trim() } catch { Write-Debug "Version file read failed: $($_.Exception.Message)" }
    }
    $gitflicBundle = $null
    if ($NoVerify) {
        Write-Host '  -NoVerify does not apply to the GitFlic source (clone integrity + version consistency is the check) - using GitHub.' -ForegroundColor Yellow
    } else {
        $gitflicBundle = Get-GitFlicUpdateBundle -Files $files
    }
    if ($gitflicBundle) {
        $latestTag = Get-LatestGitHubTag
        if (-not $latestTag) {
            Write-Host '  Could not check the latest GitHub release - installing the GitFlic bundle without a freshness check.' -ForegroundColor Yellow
        } elseif (Test-MirrorIsBehind -MirrorTag $gitflicBundle.Version -LatestTag $latestTag) {
            Write-Host "  GitFlic bundle is $($gitflicBundle.Version), but the latest GitHub release is $latestTag." -ForegroundColor Yellow
            Write-Host '  Refusing to install an older version - using GitHub instead.' -ForegroundColor Yellow
            Remove-Item -LiteralPath $gitflicBundle.Dir -Recurse -Force -ErrorAction SilentlyContinue
            $gitflicBundle = $null
        }
    }
    if (-not $gitflicBundle) {
        Write-Host '  GitFlic source unavailable - using GitHub instead.' -ForegroundColor Yellow
    } else {
        $gitflicTag = $gitflicBundle.Version
        $gitflicMissing = @($files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $TargetDir $_) -PathType Leaf) })
        if ($WhatIf) {
            Write-Host ''
            Write-Host '=== Dry-run: GitFlic update plan (nothing was downloaded or changed) ===' -ForegroundColor Cyan
            Write-Host "  Action:    $localVerEarly -> $gitflicTag" -ForegroundColor White
            Write-Host "  Target:    $TargetDir"
            Write-Host "  Files:     $($files -join ', ')"
            Write-Host '  Source:    git clone of https://gitflic.ru/project/kinfe331/mumumanager-cli-menu (branch master), completeness + version consistency checked' -ForegroundColor DarkGray
            Write-Host "  .version:  would be set to $gitflicTag" -ForegroundColor DarkGray
            Write-Host ''
            Write-Host 'Run without -WhatIf to apply.' -ForegroundColor Green
            Remove-Item -LiteralPath $gitflicBundle.Dir -Recurse -Force -ErrorAction SilentlyContinue
            exit 0
        }
        if ($gitflicTag -eq $localVerEarly -and -not $Force -and $gitflicMissing.Count -eq 0) {
            Write-Host "  Up to date ($localVerEarly) - nothing to download." -ForegroundColor Green
            Write-Host '  Use -Force to re-download anyway.' -ForegroundColor DarkGray
            Remove-Item -LiteralPath $gitflicBundle.Dir -Recurse -Force -ErrorAction SilentlyContinue
            exit 0
        }
        if (-not (New-UpdateLock -Dir $TargetDir)) { exit 1 }
        try {
            $null = Backup-UpdateFiles -UpdateFiles $files -TargetDir $TargetDir
            Write-Host "  Local:   $localVerEarly" -ForegroundColor DarkGray
            Write-Host "  GitFlic: $gitflicTag" -ForegroundColor Green
            $gitflicOk = 0
            foreach ($f in $files) {
                $null = Install-UpdateFile -Source (Join-Path $gitflicBundle.Dir $f) -Name $f -TargetDir $TargetDir
                Write-Host "  $f" -ForegroundColor Yellow -NoNewline
                Write-Host '  OK  (clone verified)' -ForegroundColor Green
                $gitflicOk++
            }
            [System.IO.File]::WriteAllText($versionPath, $gitflicTag, (New-Object System.Text.UTF8Encoding($false)))
            try { [System.IO.File]::WriteAllText((Join-Path $TargetDir '.update-pending'), $gitflicTag, (New-Object System.Text.UTF8Encoding($false))) } catch { Write-Debug "pending marker write failed: $($_.Exception.Message)" }
            Write-UpdateJournal -EventType 'update-ok' -From $localVerEarly -To $gitflicTag -Detail "$gitflicOk file(s) from the GitFlic repository (git clone)"
            if (Apply-PendingUpdater -Dir $TargetDir -From $localVerEarly -To $gitflicTag) {
                Write-Host "  Updater refreshed: bootstrap-update.ps1 now matches $gitflicTag." -ForegroundColor Green
            } elseif (Test-Path -LiteralPath (Join-Path $TargetDir 'bootstrap-update.ps1.new')) {
                Write-Host '  Updater .new saved (file busy) - the menu will apply it at startup.' -ForegroundColor Yellow
            }
            Write-Host "Done: $gitflicOk file(s) updated to $gitflicTag (source: gitflic.ru)" -ForegroundColor Green
            Write-Host 'Restart the menu to use the new version.' -ForegroundColor Green
        } finally {
            Remove-UpdateLock -Dir $TargetDir
            Remove-Item -LiteralPath $gitflicBundle.Dir -Recurse -Force -ErrorAction SilentlyContinue
        }
        exit 0
    }
}

# ── Fast version check ──────────────────────────────────────────────
$localTag = ''
$versionFile = Join-Path $TargetDir '.version'
if (Test-Path -LiteralPath $versionFile) {
    try { $localTag = (Get-Content -LiteralPath $versionFile -Raw).Trim() } catch { Write-Debug "Version file read failed: $($_.Exception.Message)" }
}

$remoteTag = ''
$remoteBody = ''
$releaseJson = Invoke-CurlGet "$apiBase/releases/latest"
if ($releaseJson) {
    try {
        $release = $releaseJson | ConvertFrom-Json
        if ($release.tag_name) {
            $remoteTag  = $release.tag_name
            $remoteBody = if ($release.body) { $release.body } else { '' }
        }
    } catch {
        Write-Host "  Could not parse release: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

if (-not $remoteTag) {
    # CDN fallback: fetch .version from jsDelivr when GitHub API is unreachable.
    try {
        $cdnVerUrl = 'https://cdn.jsdelivr.net/gh/genrihx2/MuMuManager-CLI-Menu@main/.version'
        $cdnTmp = Join-Path $env:TEMP 'mumu-cdn-version.txt'
        $cdnArgs = @('-sS', '--fail', '--proto', '=https', '--proto-redir', '=https') + $script:CurlRetryArgs + @('--connect-timeout', '5', '--max-time', '15', '-o', $cdnTmp, $cdnVerUrl)
        & $script:CurlExe @cdnArgs | Out-Null
        if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $cdnTmp)) {
            $cdnVer = (Get-Content -LiteralPath $cdnTmp -Raw).Trim()
            if ($cdnVer -match '^v[0-9]+\.[0-9]+\.[0-9]+') { $remoteTag = $cdnVer }
        }
    } catch { Write-Debug ("CDN version fetch failed: " + $_.Exception.Message) }
    # Say WHY the check failed when the reason is knowable. A rate-limit
    # response arrives as a JSON body with a 'message' - without a token
    # the unauthenticated quota is only 60 requests/hour per IP, and the
    # "Could not check releases" verdict alone sends users chasing
    # network problems (seen live in the v1.22.1 E2E drill).
    $rlBody = "$releaseJson"
    if ($rlBody -match '"message"\s*:\s*"([^"]*rate limit[^"]*)"') {
        Write-Host '  GitHub API rate limit exceeded.' -ForegroundColor Yellow
        if (-not $script:token) {
            Write-Host '  Without a token the limit is 60 requests/hour per IP - shared networks exhaust it fast.' -ForegroundColor Yellow
            Write-Host '  Fix: run mumu-menu.ps1 once and save a token via [K] (stored DPAPI-encrypted,' -ForegroundColor Yellow
            Write-Host '  bootstrap picks it up automatically). Until then: wait for the hourly reset' -ForegroundColor Yellow
            Write-Host '  or run with -Force to download anyway (downloads also fail while limited).' -ForegroundColor Yellow
        } else {
            Write-Host '  The token quota (5000/hour) is exhausted or the token is invalid - re-save via [K].' -ForegroundColor Yellow
        }
    }
}

# The version marker alone is not proof the install is complete: a release can
# ADD a file (v10.3.0 added mumu-menu.cjs). An install whose .version already
# names the new tag used to short-circuit at 'Up to date' forever while the new
# file never arrived - seen live in C:	est right after the 10.3.0 rollout.
# Missing files therefore fall through to a normal, hash-verified download; an
# unchanged file is still skipped by the per-file hash gate, so this is cheap.
$missingFiles = @($files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $TargetDir $_) -PathType Leaf) })
if ($localTag -eq $remoteTag -and -not $Force -and $missingFiles.Count -eq 0) {
    Write-Host "  Up to date ($localTag) - nothing to download." -ForegroundColor Green
    Write-Host "  Use -Force to re-download anyway." -ForegroundColor DarkGray
    exit 0
}
if ($localTag -eq $remoteTag -and -not $Force -and $missingFiles.Count -gt 0) {
    Write-Host ("  Version marker says {0}, but {1} file(s) are missing: {2}" -f $localTag, $missingFiles.Count, ($missingFiles -join ', ')) -ForegroundColor Yellow
    Write-Host '  Repairing: downloading the release file set (hash-verified).' -ForegroundColor Yellow
}

# ── Dry-run: show the update plan without touching anything (issue: UX) ──
# Everything below this point that mutates state (lock, backup, downloads,
# .version, journal, self-refresh) is skipped. Only two read-only API calls
# were made before here (releases/latest + tag ref pin), exactly like a
# regular check. -Force only removes the up-to-date short-circuit above, so
# a dry-run with -Force shows the re-download plan of the current version.
if ($WhatIf) {
    Write-Host ''
    Write-Host '=== Dry-run: update plan (nothing was downloaded or changed) ===' -ForegroundColor Cyan
    if (-not $remoteTag) {
        $offlineBackup = Get-LatestOfflineBackup -TargetDir $TargetDir -Files $files
        if ($offlineBackup) {
            Write-Host "  Offline cache available: $offlineBackup" -ForegroundColor Yellow
            Write-Host '  A real run would restore files from this backup.' -ForegroundColor DarkGray
            exit 0
        }
        Write-Host '  Remote version unknown - the plan cannot be built.' -ForegroundColor Yellow
        Write-Host '  A real run would say: Could not check releases. Run with -Force to download anyway.' -ForegroundColor DarkGray
        exit 1
    }
    $action = if (-not $localTag) {
        "fresh install of $remoteTag (target folder has no .version)"
    } elseif ($localTag -eq $remoteTag -and $Force) {
        "re-download of the current version $remoteTag (because of -Force)"
    } elseif ($localTag -eq $remoteTag) {
        "repair of $remoteTag (file set incomplete: $($missingFiles -join ', '))"
    } else {
        "update $localTag -> $remoteTag"
    }
    Write-Host "  Action:    $action" -ForegroundColor White
    Write-Host "  Target:    $TargetDir"
    Write-Host "  Files:     $($files -join ', ')"
    Write-Host '  Sources:   GitHub contents API, tag pinned to its commit SHA (immutable); on API failure one retry via the cdn.jsdelivr.net mirror of the same commit (token never sent to any mirror)' -ForegroundColor DarkGray
    if ($NoVerify) {
        Write-Host '  Verify:    SKIPPED (-NoVerify)' -ForegroundColor Yellow
    } else {
        Write-Host '  Verify:    SHA-256 of every downloaded file vs the tag content (hash mismatch fails the update)' -ForegroundColor DarkGray
    }
    Write-Host "  Backup:    existing files would be copied to backup\\<timestamp> before replacing"
    Write-Host "  .version:  would be set to $remoteTag (only if all files succeed)"
    Write-Host "  Updater:   bootstrap-update.ps1 goes to .new and self-applies after a successful run"
    if ($script:token) {
        Write-Host '  API:       authenticated (5000 req/hr)' -ForegroundColor DarkGray
    } else {
        Write-Host '  API:       unauthenticated - a real run needs ~13 of the 60 req/hr budget' -ForegroundColor DarkGray
    }
    Write-Host ''
    Write-Host 'Run without -WhatIf to apply.' -ForegroundColor Green
    exit 0
}

# ── Single-flight lock (issue #24) ───────────────────────────────────
# Acquired before anything on disk is touched and released in the finally
# below - including update failures and Ctrl+C. The menu writes the same
# files via [U], so both paths honor the same lock.
if (-not (New-UpdateLock -Dir $TargetDir)) { exit 1 }
try {
# ── Apply a pending mumu-menu.ps1.new from a previous menu [U]/repair run ──
# bootstrap-update.ps1 is the entry point for WPF/command-line updates, so
# a .new staged by mumu-menu.ps1 would otherwise never be applied and .version
# would stay ahead of the active script. Apply it first, syncing .version to
# the now-active scriptVer (atomic invariant: marker == active scriptVer).
$mmNew = Join-Path $TargetDir 'mumu-menu.ps1.new'
$mmCur = Join-Path $TargetDir 'mumu-menu.ps1'
if (Test-Path -LiteralPath $mmNew -PathType Leaf) {
    try {
        $mmOld = $mmCur + '.old'
        if (Test-Path -LiteralPath $mmOld -PathType Leaf) { Remove-Item -LiteralPath $mmOld -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $mmCur -PathType Leaf) { Move-Item -LiteralPath $mmCur -Destination $mmOld -Force -ErrorAction Stop }
        Move-Item -LiteralPath $mmNew -Destination $mmCur -Force -ErrorAction Stop
        if (Test-Path -LiteralPath $mmOld -PathType Leaf) { Remove-Item -LiteralPath $mmOld -Force -ErrorAction SilentlyContinue }
        $nv = ''
        try {
            $txt = [System.IO.File]::ReadAllText($mmCur)
            foreach ($ln in ($txt -split "`n" | Select-Object -First 320)) {
                if ($ln -match "\`$scriptVer\s*=\s*'([0-9]+\.[0-9]+\.[0-9]+)'") { $nv = $Matches[1]; break }
            }
        } catch { Write-Debug "bootstrap self-apply version read failed: $($_.Exception.Message)" }
        if ($nv) {
            [System.IO.File]::WriteAllText((Join-Path $TargetDir '.version'), ("v" + $nv), (New-Object System.Text.UTF8Encoding($false)))
        }
        Write-Host '  Applied pending mumu-menu.ps1.new' -ForegroundColor Green
    } catch {
        Write-Debug "bootstrap self-apply mumu-menu.ps1.new failed: $($_.Exception.Message)"
    }
}
# ── Offline cache fallback (GitHub unreachable) ──────────────────────
# Runs only in a real (non-WhatIf) invocation when GitHub is unreachable.
if (-not $remoteTag -and -not $WhatIf) {
    $offlineBackup = Get-LatestOfflineBackup -TargetDir $TargetDir -Files $files
    if ($offlineBackup) {
        Write-Host "  GitHub unreachable - using offline cache: $offlineBackup" -ForegroundColor Yellow
        foreach ($f in $files) {
            $null = Install-UpdateFile -Source (Join-Path $offlineBackup $f) -Name $f -TargetDir $TargetDir
        }
        $backupVerFile = Join-Path $offlineBackup '.version'
        if (Test-Path -LiteralPath $backupVerFile) {
            Copy-Item -LiteralPath $backupVerFile -Destination (Join-Path $TargetDir '.version') -Force
        }
        Write-Host "  Restored from offline cache." -ForegroundColor Green
        exit 0
    }
    Write-Host "  Could not check releases. Run with -Force to download anyway." -ForegroundColor Yellow
    if (-not $Force) { exit 1 }
}

if ($remoteTag) {
    Write-Host "  Local:  $localTag" -ForegroundColor DarkGray
    Write-Host "  Remote: $remoteTag" -ForegroundColor Green
    if ($remoteBody) {
        $firstLine = ($remoteBody -split "`n" | Where-Object { $_.Trim() } | Select-Object -First 1).Trim()
        if ($firstLine) { Write-Host "  Note:   $firstLine" -ForegroundColor DarkGray }
    }
    Write-Host ''
}

# ── Backup ───────────────────────────────────────────────────────────
$backupDir = Backup-UpdateFiles -UpdateFiles $files -TargetDir $TargetDir
$backedUp = [bool]$backupDir

# ── Download files ───────────────────────────────────────────────────
$ok   = 0
$fail = 0
$unverified = 0
$expectedHashes = @{}
if ($remoteTag -and $Verify -and -not $NoVerify) {
    $expectedHashes = Get-ExpectedHashes -Tag $remoteTag -Names $files
    if ($expectedHashes.Count -eq 0) {
        Write-Host "  Note: expected hashes unavailable - proceeding without post-download verification." -ForegroundColor Yellow
    }
} elseif ($remoteTag) {
    Write-Host "  Verification skipped (use -Verify to enable) - faster download." -ForegroundColor DarkGray
}

# Pin the tag to its commit SHA ONCE per run (issue #22), not per file:
# the contents API resolves ?ref=<tag> at fetch time, so a CDN edge can
# serve the previous commit's blob minutes after a tag push; a commit SHA
# is immutable. Failure to resolve keeps the plain tag URL (and the SHA-256
# verification still covers every downloaded byte).
Write-Host "  Pinning release tag to commit SHA..." -ForegroundColor DarkGray
$tag = if ($remoteTag) { $remoteTag } else { 'main' }
if ($script:ApiQuotaExhausted) {
    # The pin needs two api.github.com reads, and both would answer 403.
    # The tag name keeps working: the mirror serves the same commit.
    Write-Host '  Tag pinning skipped (GitHub API quota is used up) - the tag name is used as is.' -ForegroundColor DarkGray
} elseif (-not (Test-GitSha $tag)) {
    $pinned = Invoke-CurlGetRaw "https://api.github.com/repos/$repo/git/ref/tags/$tag"
    $pt = if ($pinned) { $pinned.Trim() } else { '' }
    if ($pt -and -not ($pt.StartsWith('{') -and $pt -match '"message"\s*:\s*')) {
        try {
            $po = ($pt | ConvertFrom-Json).object
            if ($po -and $po.sha -and (Test-GitSha $po.sha)) {
                if ($po.type -eq 'tag') {
                    $p2 = Invoke-CurlGetRaw "https://api.github.com/repos/$repo/git/tags/$($po.sha)"
                    $p2t = if ($p2) { $p2.Trim() } else { '' }
                    if ($p2t -and -not ($p2t.StartsWith('{') -and $p2t -match '"message"\s*:\s*')) {
                        $po2 = ($p2t | ConvertFrom-Json).object
                        if ($po2 -and $po2.sha -and (Test-GitSha $po2.sha)) { $tag = $po2.sha } else { $tag = $po.sha }
                    } else { $tag = $po.sha }
                } else { $tag = $po.sha }
                Write-Host "  (tag pinned to commit $($tag.Substring(0, 8)))" -ForegroundColor DarkGray
            }
        } catch { Write-Debug "Download-loop ref pin failed: $($_.Exception.Message)" }
    }
}

foreach ($f in $files) {
    # Heartbeat: keep the lock fresh while a healthy update runs.
    try { $lp = Join-Path $TargetDir '.update-lock'; if (Test-Path -LiteralPath $lp) { (Get-Item -LiteralPath $lp).LastWriteTime = Get-Date } } catch { Write-Debug "Lock heartbeat failed: $($_.Exception.Message)" }
        $dest = Get-UpdateDestination -Name $f -TargetDir $TargetDir

    $url = "https://api.github.com/repos/$repo/contents/$f`?ref=$tag"

    Write-Host "  $f" -ForegroundColor Yellow -NoNewline
    $size = Download-File $url $dest
    if ($size -gt 0) {
        # Post-download verification (parity with [U], issue #20): compare the
        # downloaded body against the expected hash. Mismatch fails the update
        # like a failed download - $fail advances, so .version is not advanced,
        # the journal shows update-fail, and the self-refresh is skipped (a
        # tampered updater copy must not be applied).
        if ($expectedHashes.ContainsKey($f)) {
            $actual = Get-ContentHash ([System.IO.File]::ReadAllText($dest))
            if ($actual -eq $expectedHashes[$f]) {
                $sizeKB = '{0:N1}' -f ($size / 1024)
                Write-Host "  OK  ${sizeKB} KB  (hash OK)" -ForegroundColor Green
                $ok++
            } else {
                Write-Host "  HASH MISMATCH (expected $($expectedHashes[$f].Substring(0, 16))..., got $($actual.Substring(0, 16))...)" -ForegroundColor Red
                $fail++
            }
        } else {
            $sizeKB = '{0:N1}' -f ($size / 1024)
            Write-Host "  OK  ${sizeKB} KB" -ForegroundColor Green
            $ok++
            $unverified++
        }
    } else {
        Write-Host "  FAILED" -ForegroundColor Red
        $fail++
    }
}

# ── Update .version file ─────────────────────────────────────────────
# Only claim the new version when EVERY file was replaced successfully —
# a partial failure must not leave .version ahead of the actual script.
# WriteAllText with UTF8Encoding($false) - PS 5.1 'Set-Content -Encoding
# UTF8' emits a BOM, which [UW] would then keep reporting and repairing.
if ($remoteTag -and $fail -eq 0 -and $ok -gt 0) {
    try {
        [System.IO.File]::WriteAllText($versionFile, $remoteTag, (New-Object System.Text.UTF8Encoding($false)))
        try { [System.IO.File]::WriteAllText((Join-Path $TargetDir '.update-pending'), $remoteTag, (New-Object System.Text.UTF8Encoding($false))) } catch { Write-Debug "pending marker write failed: $($_.Exception.Message)" }
    } catch {
        Write-Host "  Warning: Could not update .version ($($_.Exception.Message))" -ForegroundColor Yellow
    }
}

# ── Optional re-sign after update ────────────────────────────────────
# Updates ship the script unsigned (an Authenticode signature does not
# survive a download). If the user created a [CRT] certificate, re-sign
# the freshly applied mumu-menu.ps1 so Authenticode stays Valid.
# Best-effort: silently skipped without a certificate, never blocks.
function Restore-ScriptSignature {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $cert = Get-ChildItem Cert:\CurrentUser\My -ErrorAction SilentlyContinue |
        Where-Object { $_.FriendlyName -eq 'MuMuManager-CLI-Menu-Token' -and $_.NotAfter -gt (Get-Date) } |
        Select-Object -First 1
    if (-not $cert) { return $false }
    try {
        $tmpPath = Join-Path $env:TEMP 'mumu-menu_resign.ps1'
        Copy-Item -LiteralPath $Path -Destination $tmpPath -Force
        $result = Set-AuthenticodeSignature -FilePath $tmpPath -Certificate $cert -HashAlgorithm SHA256 -TimestampServer 'http://timestamp.digicert.com' -ErrorAction Stop # DevSkim: ignore DS197836,DS137138 - SHA256 is the signature hash; RFC 3161 TSA URLs are http by convention
        if ($result.Status -eq 'Valid') {
            Copy-Item -LiteralPath $tmpPath -Destination $Path -Force
            Write-Host "  Script re-signed after update (status: Valid, cert $($cert.Thumbprint))." -ForegroundColor Green
            return $true
        }
        Write-Debug "re-sign attempt returned $($result.Status)"
        return $false
    } catch {
        Write-Debug "re-sign failed: $($_.Exception.Message)"
        return $false
    } finally {
        Remove-Item -LiteralPath (Join-Path $env:TEMP 'mumu-menu_resign.ps1') -Force -ErrorAction SilentlyContinue
    }
}

# ── Summary ──────────────────────────────────────────────────────────
Write-Host ''
if ($fail -eq 0 -and $ok -gt 0) {
    $detail = "$ok file(s) updated"
    if ($unverified -gt 0) { $detail += ", $unverified unverified (expected hashes unavailable)" }
    Write-UpdateJournal -EventType 'update-ok' -From $localTag -To $remoteTag -Detail $detail
    # Self-refresh: apply the freshly downloaded updater now - PowerShell
    # has already parsed this script, so overwriting the file is safe.
    if (Apply-PendingUpdater -Dir $TargetDir -From $localTag -To $remoteTag) {
        Write-Host "  Updater refreshed: bootstrap-update.ps1 now matches $remoteTag." -ForegroundColor Green
    } elseif (Test-Path -LiteralPath (Join-Path $TargetDir 'bootstrap-update.ps1.new')) {
        Write-Host "  Updater .new saved (file busy) - the menu will apply it at startup." -ForegroundColor Yellow
    }
    $doneMsg = "Done: $ok file(s) updated to $remoteTag"
    if ($unverified -gt 0) { $doneMsg += " ($unverified unverified - hashes unavailable)" }
    Write-Host $doneMsg -ForegroundColor Green
    $null = Restore-ScriptSignature -Path (Join-Path $TargetDir 'mumu-menu.ps1')
    Write-Host "Restart the menu to use the new version." -ForegroundColor Green
} elseif ($fail -gt 0) {
    Write-UpdateJournal -EventType 'update-fail' -From $localTag -To $remoteTag -Detail "$ok ok, $fail failed"
    Write-Host "Done: $ok ok, $fail failed" -ForegroundColor Yellow
    # Network failures (403 rate limit / unreachable) are not a reason to
    # leave the install half-updated: fall back to the newest complete local
    # backup when one exists, so a throttled run degrades gracefully.
    $offlineBackup = Get-LatestOfflineBackup -TargetDir $TargetDir -Files $files
    if ($offlineBackup) {
        Write-Host "  Network failed (403/rate limit or unreachable). Restoring from local backup: $offlineBackup" -ForegroundColor Yellow
        $restored = 0
        foreach ($f in $files) {
            try {
                Copy-Item -LiteralPath (Join-Path $offlineBackup $f) -Destination (Join-Path $TargetDir $f) -Force
                $restored++
            } catch { Write-Debug "offline restore failed for ${f}: $($_.Exception.Message)" }
        }
        if ($restored -eq $files.Count) {
            Write-UpdateJournal -EventType 'update-offline-restore' -From $localTag -To $remoteTag -Detail "restored $restored file(s) from $offlineBackup"
            Write-Host "  Restored $restored file(s) from local backup." -ForegroundColor Green
        } else {
            Write-Host "  Partial restore: $restored of $($files.Count) file(s)." -ForegroundColor Yellow
        }
    } else {
        Write-Host "  No complete local backup available. Re-run when the network is available, or use -NoAuth to skip the token." -ForegroundColor Yellow
    }
    if ($backedUp) {
        Write-Host "Backup saved: $backupDir" -ForegroundColor DarkGray
        Write-Host "To restore: copy files from backup back to $TargetDir" -ForegroundColor DarkGray
    }
} else {
    Write-Host "Nothing downloaded." -ForegroundColor Yellow
}

} finally {
    # Covers normal exit, update-fail paths and Ctrl+C mid-download.
    Remove-UpdateLock -Dir $TargetDir
}
