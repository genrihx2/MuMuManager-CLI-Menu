# Regression tests for the JSON-metadata detector in bootstrap-update.ps1.
#
# Background: bootstrap-update.ps1 and the [U] updater used to reject every
# download of mumu-menu.ps1 with "Received JSON metadata instead of raw file",
# because the JSON checks matched patterns ANYWHERE in the body - and
# mumu-menu.ps1 legitimately contains "name": / _links literals inside its own
# API-response validation code. Since v1.18.8 the checks apply only when the
# body actually starts with '{'.
#
# What this test does:
#   T1. Downloads the checkout's own mumu-menu.ps1 through the REAL
#       Download-File function (extracted from bootstrap-update.ps1 via AST -
#       no copied detector logic that could drift from production) and checks
#       the content is the valid script. Offline: the live fetch validated
#       `?ref=main` on a tag run (i.e. the wrong file) and went red whenever
#       the runner IP's quota ran out.
#   T2. Feeds Download-File a deterministic GitHub-style JSON metadata body
#       (via a local file:// URL, so no network flakiness) - must be rejected.
#   T3. Feeds it a "Bad credentials" JSON body with a token configured -
#       must be rejected (downloads run anonymously, so the body is an error).
#   T3b. Real 401 fallback (v10.2.0 field report): --fail suppresses the
#       HTTP-error body, so the T3 body check cannot see a real 401 -
#       Invoke-CurlGet must detect the rejected token via its no-auth
#       retry, disable the token for the run, and still deliver the body.
#       The endpoint is a LOOPBACK socket (401 whenever an Authorization
#       header is present, JSON when it is not), so the leg verifies the
#       transition instead of depending on the CI runner IP's ANONYMOUS
#       GitHub quota - that dependency went red on every dispatch.
#   T3c. No native stderr redirection (2>$null) anywhere in the script:
#       under PS 5.1 + ErrorActionPreference=Stop redirected native
#       stderr is marshaled as a terminating error on the first curl
#       error line, killing the whole update (the T3b field report).
#   T4. Informational: verifies the OLD unguarded regexes would still flag
#       the raw script (i.e. the test data really is the regression case).
#   T5. Journal writer: Write-UpdateJournal emits one tab-separated event
#       per call, sanitizes tabs/newlines, and marks failures detectably.
#   T6. Updater self-refresh (issue #21): both updaters' file lists include
#       bootstrap-update.ps1, and Apply-PendingUpdater swaps in the .new
#       copy, removes it and journals the updater-refresh event.
#   T8. Release ZIP self-test (issue #19): Test-ReleaseZip must pass a
#       correct ZIP (sha256 + file set + scriptVer) and fail a tampered
#       ZIP, a wrong sidecar hash, a wrong scriptVer, an incomplete file
#       set and a missing archive - before anything is unpacked.
#   T9. Bootstrap post-download hash verification (parity with [U]):
#       Get-ContentHash vectors + symmetric trailing trim;
#       Get-ExpectedHashes hashes tag content via the byte-exact raw
#       fetch (OEM-codepage safe), skips rate-limit JSON bodies and
#       null responses; -NoVerify wiring is present.
#   T13. Dry-run plan (-WhatIf): wiring sits between the remote check and
#       every mutation, previews action/files/verification/backup without
#       side effects, and handles the unknown-remote case honestly.
#   T14. .version marker write: BOM-less via WriteAllText - PS 5.1
#       'Set-Content -Encoding UTF8' emits a BOM that [UW] would keep
#       repairing after every update.
#
# Run locally:
#   powershell -ExecutionPolicy Bypass -File tests\test-bootstrap-update.ps1
# CI: .github/workflows/tests.yml (windows-latest).

#requires -Version 5.1

param(
    [string]$Repo = 'genrihx2/MuMuManager-CLI-Menu',
    [string]$Ref  = 'main'
)

$ErrorActionPreference = 'Stop'
$script:failures = 0

function Assert-True {
    param([string]$Name, [bool]$Condition, [string]$Detail = '')
    if ($Condition) {
        Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green
    } else {
        Write-Host ("  [FAIL] {0}  {1}" -f $Name, $Detail) -ForegroundColor Red
        $script:failures++
    }
}

# ── Locate and parse bootstrap-update.ps1 ────────────────────────────
$root      = Split-Path -Parent $PSScriptRoot
$bootstrap = Join-Path $root 'bootstrap-update.ps1'
if (-not (Test-Path -LiteralPath $bootstrap -PathType Leaf)) { throw "Not found: $bootstrap" }

$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($bootstrap, [ref]$null, [ref]$parseErrors)
if ($parseErrors -and $parseErrors.Count) {
    throw "bootstrap-update.ps1 has syntax errors: $($parseErrors[0].Message)"
}

$fn = $ast.FindAll({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Download-File'
}, $true) | Select-Object -First 1
if (-not $fn) { throw 'Download-File function not found in bootstrap-update.ps1' }

# Dot-source the real function into this script's scope.
. ([scriptblock]::Create($fn.Extent.Text))

# The curl calls go through this helper (wrong DNS for api.github.com falls back
# to the known addresses with --resolve). Dot-source it too, so the extracted
# functions below stay self-contained.
$fallbackFn = $ast.FindAll({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Invoke-CurlWithApiFallback'
}, $true) | Select-Object -First 1
if (-not $fallbackFn) { throw 'Invoke-CurlWithApiFallback function not found in bootstrap-update.ps1' }
. ([scriptblock]::Create($fallbackFn.Extent.Text))

# Download-File falls back to the CDN mirror through these two helpers, so
# the extracted function needs the real ones as well.
foreach ($helperName in @('Save-FromMirror', 'Get-MirrorUrls')) {
    $helperFn = $ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $helperName
        }, $true) | Select-Object -First 1
    if (-not $helperFn) { throw "$helperName function not found in bootstrap-update.ps1" }
    . ([scriptblock]::Create($helperFn.Extent.Text))
}
$script:CurlExe = if (Get-Command curl.exe -ErrorAction SilentlyContinue) { 'curl.exe' } else { 'curl' }
$script:CurlRetryArgs = @('--retry', '1', '--retry-delay', '1')
$script:ApiQuotaExhausted = $false
$script:MirrorFirstNotice = $false

# Production-equivalent environment for the extracted function. No leg below
# touches the network: every response is a file:// fixture, a loopback socket
# or a stubbed helper, so GITHUB_TOKEN no longer changes what this harness
# measures - a token that turned a detector test into a quota test is exactly
# what went red on every v10.4.16 release run.
$maxRetries = 2
$retryDelay = 1
$token = $null

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('bsreg-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

try {
    # ── T1: the production download path over the shipped file ────────────
    # Served from the CHECKOUT, not the live API: Download-File still runs
    # end to end (curl, temp file, size, JSON detector) - but on the exact
    # bytes this commit ships. `?ref=main` made a tag run judge main's file
    # instead of the tag's, and an exhausted anonymous quota made it judge
    # the runner's IP instead of the detector.
    Write-Host "T1: Download-File accepts this checkout's mumu-menu.ps1 (offline; $Repo @ $Ref)" -ForegroundColor Cyan
    $dest1 = Join-Path $tmp 'mumu-menu.ps1'
    $src1  = Join-Path $root 'mumu-menu.ps1'
    if (-not (Test-Path -LiteralPath $src1 -PathType Leaf)) { throw "Not found: $src1" }
    $url1  = 'file:///' + ($src1 -replace '\\', '/')
    $size1 = Download-File $url1 $dest1
    Assert-True -Name 'raw mumu-menu.ps1 accepted (not flagged as JSON)' -Condition ($size1 -gt 100000) -Detail "returned size: $size1"

    if ($size1 -gt 0) {
        $parseErrors1 = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($dest1, [ref]$null, [ref]$parseErrors1)
        Assert-True -Name 'downloaded file parses as PowerShell' -Condition (-not ($parseErrors1 -and $parseErrors1.Count)) -Detail "parse error: $($parseErrors1[0].Message)"

        $full1 = [System.IO.File]::ReadAllText($dest1)
        Assert-True -Name 'downloaded content looks like the menu script' -Condition (($full1 -match "scriptVer\s*=\s*'[\d\.]+'") -and ($full1 -match 'function Show-Menu')) -Detail 'scriptVer/Show-Menu not found in content'

        # T4 (informational): the OLD unguarded detector would flag this body.
        $oldBody = [System.IO.File]::ReadAllText($dest1)
        $oldWouldFlag = (($oldBody -match '"name"\s*:\s*"') -and ($oldBody -match '_links'))
        Write-Host ("  [INFO] old unguarded detector would flag this raw file: {0}" -f $oldWouldFlag) -ForegroundColor DarkGray
    }

    # ── T2: JSON metadata must be rejected (deterministic 200 via file://) ──
    Write-Host 'T2: GitHub-style JSON metadata must be rejected' -ForegroundColor Cyan
    $metaFile = Join-Path $tmp 'metadata.json'
    @'
{
  "name": "mumu-menu.ps1",
  "path": "mumu-menu.ps1",
  "sha": "e5f3b5b0f8f9d7c2a1b0e9d8c7b6a5f4e3d2c1b0", # DevSkim: ignore DS173237 - fake blob SHA in a JSON fixture, not a credential
  "size": 272557,
  "encoding": "base64",
  "content": "I3JlcXVpcmVzIC0tIHZlcnNpb24gNS4x...",
  "_links": {
    "self": "https://api.github.com/repos/x/y/contents/mumu-menu.ps1",
    "git": "https://api.github.com/repos/x/y/git/blobs/e5f3b5b0",
    "html": "https://github.com/x/y/blob/main/mumu-menu.ps1"
  }
}
'@ | Set-Content -LiteralPath $metaFile -Encoding ASCII
    $metaUrl = 'file:///' + ($metaFile -replace '\\', '/')
    $size2 = Download-File $metaUrl (Join-Path $tmp 't2-out.ps1')
    Assert-True -Name 'JSON metadata body rejected (returns 0)' -Condition ($size2 -eq 0) -Detail "returned size: $size2"
    Assert-True -Name 'no output file left behind for rejected body' -Condition (-not (Test-Path -LiteralPath (Join-Path $tmp 't2-out.ps1'))) -Detail 't2-out.ps1 exists'

    # ── T3: "Bad credentials" JSON must be rejected (with token set) ──
    Write-Host 'T3: Bad-credentials JSON must be rejected' -ForegroundColor Cyan
    $credsFile = Join-Path $tmp 'badcreds.json'
    '{"message":"Bad credentials","documentation_url":"https://docs.github.com/graphql"}' |
        Set-Content -LiteralPath $credsFile -Encoding ASCII
    $credsUrl = 'file:///' + ($credsFile -replace '\\', '/')
    $token  = 'ghp_faketoken' + ('0' * 27)   # fake value for the auth path; built from parts so no single literal matches a provider token format (DevSkim DS173237)
    $size3  = Download-File $credsUrl (Join-Path $tmp 't3-out.ps1')
    $token  = $null
    Assert-True -Name 'bad-credentials JSON rejected (returns 0)' -Condition ($size3 -eq 0) -Detail "returned size: $size3"

    # ── T3b: HTTP 401 must disable the token and complete anonymously ────
    # The probe endpoint is LOOPBACK, not api.github.com. With the rejected
    # token attached curl exits 22, and the no-auth retry used to hit the
    # REAL API from a shared CI runner IP whose anonymous quota is routinely
    # exhausted: the retry got a 403, delivered no body, and the token was
    # (correctly) never blamed - so both assertions failed for a reason
    # unrelated to the code under test (v10.4.16 release gate, red on every
    # dispatch). The behaviour under test is the 401 -> anonymous
    # transition, so serve it deterministically: 401 whenever an
    # Authorization header is present, the JSON body when it is absent.
    Write-Host 'T3b: rejected token (HTTP 401) must fall back to anonymous' -ForegroundColor Cyan
    $icgFn = $ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Invoke-CurlGet'
    }, $true) | Select-Object -First 1
    if (-not $icgFn) { throw 'Invoke-CurlGet function not found in bootstrap-update.ps1' }
    . ([scriptblock]::Create($icgFn.Extent.Text))
    $script:CurlRetryArgs = @('--retry', '1', '--retry-delay', '1')   # keep the probe fast
    $maxRetries = 2
    $retryDelay = 1

    $probeBody = '{"tag_name":"v10.4.16","name":"probe"}'
    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $probePort = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
    # Served from a runspace: curl has to reach the socket while this
    # thread is blocked inside Invoke-CurlGet.
    $probe = [System.Management.Automation.PowerShell]::Create()
    $null = $probe.AddScript({
        param($listener, $body)
        try {
            for ($i = 0; $i -lt 8; $i++) {
                $client = $listener.AcceptTcpClient()
                try {
                    $stream  = $client.GetStream()
                    $reader  = New-Object System.IO.StreamReader($stream)
                    $hasAuth = $false
                    while ($true) {
                        $line = $reader.ReadLine()
                        if (-not $line) { break }
                        if ($line -match '^Authorization:') { $hasAuth = $true }
                    }
                    if ($hasAuth) {
                        $resp = "HTTP/1.1 401 Unauthorized`r`nContent-Length: 0`r`nConnection: close`r`n`r`n"
                    } else {
                        $resp = "HTTP/1.1 200 OK`r`nContent-Type: application/json`r`nContent-Length: $($body.Length)`r`nConnection: close`r`n`r`n$body"
                    }
                    $bytes = [System.Text.Encoding]::UTF8.GetBytes($resp)
                    $stream.Write($bytes, 0, $bytes.Length)
                    $stream.Flush()
                } finally { $client.Close() }
            }
        } catch {
            # Listener stopped by the parent - nothing left to serve.
            Write-Verbose 'probe listener stopped by the parent'
        }
    }).AddArgument($listener).AddArgument($probeBody)
    $probeHandle = $probe.BeginInvoke()

    try {
        $token = 'ghp_invalidtoken' + ('x' * 27)   # any Authorization value is rejected here (DevSkim DS173237)
        $body3b = Invoke-CurlGet "http://127.0.0.1:$probePort/repos/$Repo/releases/latest"   # DevSkim: ignore DS162092,DS137138 - loopback-only probe, deliberately plain HTTP
        Assert-True -Name 'public endpoint still delivered via the no-auth retry' -Condition ($body3b -match 'tag_name') -Detail ("returned: " + $(if ($body3b) { $body3b.Substring(0, [Math]::Min(60, $body3b.Length)) } else { '<null>' }))
        Assert-True -Name 'token disabled for the run after the 401 fallback' -Condition ($null -eq $script:token) -Detail 'script-scoped token still set'
    } finally {
        $token = $null
        try { $listener.Stop() } catch { Write-Verbose 'probe listener already stopped' }
        try { $null = $probeHandle.AsyncWaitHandle.WaitOne(5000) } catch { Write-Verbose 'probe runspace did not stop in time' }
        try { $probe.Dispose() } catch { Write-Verbose 'probe runspace already disposed' }
    }

    # ── T3c: the 5.1 terminating-quirk guard - no 2>$null anywhere ────────
    Write-Host 'T3c: native stderr must stay unredirected (PS 5.1 guard)' -ForegroundColor Cyan
    $bsSrc = [System.IO.File]::ReadAllText($bootstrap)
    Assert-True -Name 'no 2>$null in bootstrap-update.ps1 (5.1 + EAP=Stop would terminate)' -Condition ($bsSrc -notmatch '2>\s*\$null') -Detail 'found 2>$null on a native call'

    # ── T5: journal writer (Write-UpdateJournal) — format + sanitization ──
    Write-Host 'T5: Update journal writer must emit well-formed events' -ForegroundColor Cyan
    $jfn = $ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Write-UpdateJournal'
    }, $true) | Select-Object -First 1
    if (-not $jfn) { throw 'Write-UpdateJournal function not found in bootstrap-update.ps1' }
    . ([scriptblock]::Create($jfn.Extent.Text))
    $journalFile = Join-Path $tmp 'update-journal.log'
    Write-UpdateJournal -EventType 'update-ok' -From 'v1.19.0' -To 'v1.19.1' -Detail "mumu-menu.ps1=260.0 KB`tSKILL.md=4.0 KB"
    Write-UpdateJournal -EventType 'update-fail' -From 'v1.19.1' -To 'v1.19.2' -Detail "1 ok, 2 failed`nmumu-menu.ps1 FAILED"
    $jLines = @(Get-Content -LiteralPath $journalFile -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { $_.Trim() })
    Assert-True -Name 'journal file created with one line per event' -Condition ($jLines.Count -eq 2) -Detail "lines: $($jLines.Count)"
    $wellFormed = $true
    foreach ($jl in $jLines) {
        if ((($jl -split "`t").Count -lt 6) -or ($jl -notmatch '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\t')) { $wellFormed = $false }
    }
    Assert-True -Name 'every event has timestamp + 6 tab-separated fields' -Condition $wellFormed -Detail ($jLines -join ' / ')
    Assert-True -Name 'tabs/newlines in detail are sanitized to spaces' -Condition (-not ($jLines | Where-Object { ($_ -split "`t")[5] -match "[\t\r\n]" })) -Detail 'raw control chars found in detail column'
    Assert-True -Name 'fail event is detectable by viewers (event column contains fail)' -Condition (@($jLines | Where-Object { (($_ -split "`t")[2]) -match 'fail' }).Count -eq 1) -Detail 'no fail-marker line'

    # ── T6: updater self-refresh (#21) — file lists + Apply-PendingUpdater ──
    Write-Host 'T6: updater self-refresh must include bootstrap-update.ps1 in both updaters' -ForegroundColor Cyan
    # The updater is the one file an update could never fix - both file lists
    # must now include it (issue #21).
    $arrayAsts = $ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.ArrayLiteralAst]
    }, $true)
    $bootHasUpdater = @($arrayAsts | Where-Object {
        ($_.Elements.Value -contains 'bootstrap-update.ps1') -and
        ($_.Elements.Value -contains 'mumu-menu.ps1')
    }).Count -gt 0
    Assert-True -Name 'bootstrap-update.ps1 file list contains itself' -Condition $bootHasUpdater -Detail 'no array literal with mumu-menu.ps1 + SKILL.md + bootstrap-update.ps1 found'

    $menuPath = Join-Path $root 'mumu-menu.ps1'
    if (Test-Path -LiteralPath $menuPath -PathType Leaf) {
        $menuErrors = $null
        $menuAst = [System.Management.Automation.Language.Parser]::ParseFile($menuPath, [ref]$null, [ref]$menuErrors)
        if (-not ($menuErrors -and $menuErrors.Count)) {
            $menuArrays = $menuAst.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.ArrayLiteralAst]
            }, $true)
            $menuHasUpdater = @($menuArrays | Where-Object {
                ($_.Elements.Value -contains 'bootstrap-update.ps1') -and
                ($_.Elements.Value -contains 'mumu-menu.ps1')
            }).Count -gt 0
            Assert-True -Name 'menu [U] file list contains bootstrap-update.ps1' -Condition $menuHasUpdater -Detail 'no array literal with mumu-menu.ps1 + SKILL.md + bootstrap-update.ps1 found'
        }
    }

    # Self-apply behavior: Apply-PendingUpdater must copy .new over the
    # current updater, remove the .new and journal the updater-refresh event.
    $apFn = $ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Apply-PendingUpdater'
    }, $true) | Select-Object -First 1
    if (-not $apFn) { throw 'Apply-PendingUpdater function not found in bootstrap-update.ps1' }
    . ([scriptblock]::Create($apFn.Extent.Text))
    $journalFile = Join-Path $tmp 'update-journal-selfrefresh.log'
    $uDir = Join-Path $tmp 'selfrefresh'
    New-Item -ItemType Directory -Path $uDir -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $uDir 'bootstrap-update.ps1') -Value '# old updater' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $uDir 'bootstrap-update.ps1.new') -Value '# new updater' -Encoding ASCII
    $applied = Apply-PendingUpdater -Dir $uDir -From 'v1.19.1' -To 'v1.19.2'
    Assert-True -Name 'pending updater .new applied (returns true)' -Condition ($applied -eq $true) -Detail "returned: $applied"
    Assert-True -Name '.new removed after apply' -Condition (-not (Test-Path -LiteralPath (Join-Path $uDir 'bootstrap-update.ps1.new'))) -Detail 'bootstrap-update.ps1.new still exists'
    Assert-True -Name 'updater content replaced by .new' -Condition ((Get-Content -LiteralPath (Join-Path $uDir 'bootstrap-update.ps1') -Raw).Trim() -eq '# new updater') -Detail 'content not swapped'
    Assert-True -Name '.old safety copy removed after successful apply' -Condition (-not (Test-Path -LiteralPath (Join-Path $uDir 'bootstrap-update.ps1.old'))) -Detail 'bootstrap-update.ps1.old still exists after a successful apply'
    # Wiring: the .old cleanup must sit between the .new apply and the
    # updater-refresh journal write (backup Remove-Item earlier in the body
    # only overwrites a stale copy - it must not count).
    $apBody = $apFn.Extent.Text
    $segStart = $apBody.IndexOf('Remove-Item -LiteralPath $newPath')
    $segEnd = $apBody.IndexOf("Write-UpdateJournal -EventType 'updater-refresh'")
    $seg = if ($segStart -ge 0 -and $segEnd -gt $segStart) { $apBody.Substring($segStart, $segEnd - $segStart) } else { '' }
    Assert-True -Name 'apply removes the .old copy between .new removal and journal write' -Condition ($seg -match [regex]::Escape('Remove-Item -LiteralPath $oldPath')) -Detail 'no .old cleanup between .new removal and updater-refresh journal write'
    Assert-True -Name 'updater-refresh event journaled' -Condition (@(Get-Content -LiteralPath $journalFile -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { (($_ -split "`t")[2]) -eq 'updater-refresh' }).Count -eq 1) -Detail 'no updater-refresh line in journal'
    $noop = Apply-PendingUpdater -Dir $uDir -From 'v1.19.2' -To 'v1.19.2'
    Assert-True -Name 'no .new present - apply is a no-op (returns false)' -Condition ($noop -eq $false) -Detail "returned: $noop"

    # ── T7: drift check (#18) - Test-InstallationIntegrity vs a stubbed API ──
    Write-Host 'T7: drift check must report OK / DRIFT / MISSING per file' -ForegroundColor Cyan
    $menuPath = Join-Path $root 'mumu-menu.ps1'
    if (-not (Test-Path -LiteralPath $menuPath -PathType Leaf)) { throw 'mumu-menu.ps1 not found' }
    $mErrors = $null
    $mAst = [System.Management.Automation.Language.Parser]::ParseFile($menuPath, [ref]$null, [ref]$mErrors)
    if ($mErrors -and $mErrors.Count) { throw "mumu-menu.ps1 has syntax errors: $($mErrors[0].Message)" }
    foreach ($name in 'Test-InstallationIntegrity', 'Get-ContentHash') {
        $f = $mAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true) | Select-Object -First 1
        if (-not $f) { throw "$name function not found in mumu-menu.ps1" }
        . ([scriptblock]::Create($f.Extent.Text))
    }
    # Stub the API helper in this scope: the extracted function resolves it
    # through the scope chain at call time, so no network is touched.
    $stubContent = @{
        'mumu-menu.ps1'        = "# menu`nline2`n"
        'mumu-menu.cjs'        = "// js`n"
        'SKILL.md'             = "# skill`n"
        'README.md'            = "# readme`n"
        'bootstrap-update.ps1' = "# updater`n"
        'Watch-MumuConnections.ps1' = "# watcher`n"
        'Test-MumuTunnelAB.ps1'     = "# ab`n"
        'Diag-MumuNx.ps1'           = "# diag`n"
        'mmor-run.ps1'         = "# mmor`n"
        'mumu-f11-probe.ps1'   = "# f11`n"
                'mumu-token-manager.ps1' = "# tokens`n"
        'mumu-ui.ps1'          = "# ui`n"
        'mumu-ui.cmd'          = "launcher`n"
        'bootstrap-update.cmd' = "launcher`n"
        '.version'             = 'v9.9.9'
    }
    function Invoke-GitHubGet {
        param([string]$Url, [int]$TimeoutSec = 30)
        if ($Url -match 'releases/latest') { return '{"tag_name":"vTest"}' }
        if ($Url -match '/contents/([^`?]+)') {
            $name = $Matches[1]
            if ($name -eq 'README.md') { throw "Request failed: $Url" }
            if ($stubContent.ContainsKey($name)) { return $stubContent[$name] }
        }
        throw "Request failed: $Url"
    }
    $vDir = Join-Path $tmp 'verify'
    New-Item -ItemType Directory -Path $vDir -Force | Out-Null
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    # Exact bytes for files that must hash-match the stub responses.
    [System.IO.File]::WriteAllText((Join-Path $vDir 'mumu-menu.ps1'), "# menu`nline2`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir 'mumu-menu.cjs'), "// js`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir 'README.md'), "# readme`n", $utf8NoBom)
    # SKILL.md: present but different content (DRIFT case).
    [System.IO.File]::WriteAllText((Join-Path $vDir 'SKILL.md'), "# skill DRIFTED`n", $utf8NoBom)
    # The three diagnostic scripts (deployed set since v1.22.46) match the
    # stub content byte-for-byte so they report OK, not drift/missing.
    [System.IO.File]::WriteAllText((Join-Path $vDir 'Watch-MumuConnections.ps1'), "# watcher`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir 'Test-MumuTunnelAB.ps1'), "# ab`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir 'Diag-MumuNx.ps1'), "# diag`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir 'mmor-run.ps1'), "# mmor`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir 'mumu-f11-probe.ps1'), "# f11`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir 'mumu-token-manager.ps1'), "# tokens`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir 'mumu-ui.ps1'), "# ui`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir 'mumu-ui.cmd'), "launcher`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir 'bootstrap-update.cmd'), "launcher`n", $utf8NoBom)
    Set-Content -LiteralPath (Join-Path $vDir '.version') -Value 'v9.9.9' -NoNewline -Encoding UTF8
    # bootstrap-update.ps1 deliberately absent (MISSING case)
    $ScriptDir = $vDir
    $out = Test-InstallationIntegrity -Tag 'vTest' *>&1 | Out-String
    $report = Test-InstallationIntegrity -Tag 'vTest'
    Assert-True -Name 'verify-start entry with the tag' -Condition (@($report | Where-Object { $_ -eq 'verify-start|vTest' }).Count -eq 1) -Detail 'missing verify-start'
    Assert-True -Name 'matching file reported OK' -Condition (@($report | Where-Object { $_ -like 'OK|mumu-menu.ps1|*' }).Count -eq 1) -Detail ($report -join ' // ')
    Assert-True -Name 'modified file reported DRIFT with both hashes' -Condition (@($report | Where-Object { $_ -like 'DRIFT|SKILL.md|expected=*local=*' }).Count -eq 1) -Detail ($report -join ' // ')
    Assert-True -Name 'absent file reported MISSING' -Condition (@($report | Where-Object { $_ -eq 'MISSING|bootstrap-update.ps1|' }).Count -eq 1) -Detail ($report -join ' // ')
    Assert-True -Name 'unreachable file reported DOWNLOAD-FAIL (not drift)' -Condition (@($report | Where-Object { $_ -like 'DOWNLOAD-FAIL|README.md|*' }).Count -eq 1) -Detail ($report -join ' // ')
    Assert-True -Name 'current .version marker reported OK' -Condition (@($report | Where-Object { $_ -like 'OK|.version|*' }).Count -eq 1) -Detail ($report -join ' // ')
    Assert-True -Name 'summary line lists drifted+missing files' -Condition (@($report | Where-Object { $_ -eq 'summary|drift|SKILL.md,bootstrap-update.ps1' }).Count -eq 1) -Detail ($report -join ' // ')
    Assert-True -Name 'console output shows drift summary' -Condition ($out -match 'Drift detected \(files: SKILL\.md, bootstrap-update\.ps1\)') -Detail $out.Trim()
    Assert-True -Name 'stale .version marker is flagged in output' -Condition ($out -match '\.version says v9\.9\.9') -Detail $out.Trim()

    # Semantically equal marker spellings must NOT be flagged as stale:
    # the sync-version bot lands after the release tag, so a freshly
    # tagged release can legitimately ship the previous .version spelling
    # (observed live: tag v1.19.6 shipped .version = v1.19.5 and [F]
    # reported DRIFT for a hash-only, content-identical difference).
    $ScriptDir = $vDir
    $outEq = (Test-InstallationIntegrity -Tag 'v9.9.9' *>&1 | Out-String)
    Assert-True -Name 'semantically equal .version marker is not flagged as stale' -Condition ($outEq -notmatch '\.version says') -Detail $outEq.Trim()

    # The marker is compared SEMANTICALLY, not by bytes: when the local
    # marker is NEWER than the tag's lagged marker (tag v1.20.3 ships
    # .version = v1.20.2 while the install already says v1.20.3), the
    # byte-differing marker must not be drift (seen live on v1.20.3).
    function script:Compare-ScriptVersion { param([string]$A, [string]$B)
        $pa = @($A.TrimStart('v', 'V') -split '\.' | ForEach-Object { try { [int]$_ } catch { -1 } })
        $pb = @($B.TrimStart('v', 'V') -split '\.' | ForEach-Object { try { [int]$_ } catch { -1 } })
        if (@($pa | Where-Object { $_ -lt 0 }).Count -gt 0) { return -2 }
        if (@($pb | Where-Object { $_ -lt 0 }).Count -gt 0) { return -2 }
        for ($i = 0; $i -lt [Math]::Max($pa.Count, $pb.Count); $i++) {
            $xa = if ($i -lt $pa.Count) { $pa[$i] } else { 0 }
            $xb = if ($i -lt $pb.Count) { $pb[$i] } else { 0 }
            if ($xa -lt $xb) { return -1 }
            if ($xa -gt $xb) { return 1 }
        }
        return 0
    }
    Set-Content -LiteralPath (Join-Path $vDir '.version') -Value 'v9.9.9' -NoNewline -Encoding UTF8
    $repNewer = Test-InstallationIntegrity -Tag 'v9.9.8'
    Assert-True -Name 'newer local .version marker is not drift (semantic compare)' -Condition (@($repNewer | Where-Object { $_ -like 'OK-SEMANTIC|.version|*' }).Count -eq 1) -Detail ($repNewer -join ' // ')
    Assert-True -Name 'newer-marker run does not list .version as drift' -Condition (@($repNewer | Where-Object { $_ -like 'DRIFT|.version|*' }).Count -eq 0) -Detail ($repNewer -join ' // ')
    # An UNPARSEABLE local marker still falls through to the content compare.
    Set-Content -LiteralPath (Join-Path $vDir '.version') -Value 'not-a-version' -NoNewline -Encoding UTF8
    $repJunk = Test-InstallationIntegrity -Tag 'v9.9.8'
    Assert-True -Name 'unparseable marker falls back to content compare (DRIFT)' -Condition (@($repJunk | Where-Object { $_ -like 'DRIFT|.version|*' }).Count -eq 1) -Detail ($repJunk -join ' // ')
    Set-Content -LiteralPath (Join-Path $vDir '.version') -Value 'v9.9.9' -NoNewline -Encoding UTF8
    Assert-True -Name '[F] missing ZIP path says nothing to verify (not FAILED)' -Condition ((Get-Content -LiteralPath $menuPath -Raw -Encoding UTF8) -match 'nothing to verify') -Detail 'missing-ZIP message not found'
    Assert-True -Name 'menu label [F] Verify installation present' -Condition ((Get-Content -LiteralPath $menuPath -Raw -Encoding UTF8) -match '\[F\]\s*Verify installation') -Detail 'label not found'
    Assert-True -Name "dispatch 'f' calls Show-InstallVerify" -Condition ((Get-Content -LiteralPath $menuPath -Raw -Encoding UTF8) -match "'f'\s*\{\s*Show-InstallVerify\s*\}") -Detail 'dispatch not found'

    # Rate-limit JSON must be detected as DOWNLOAD-FAIL, never hashed as
    # content (observed live: api.github.com intermittently answers a raw
    # request with a rate-limit body and curl exit 0).
    function script:Invoke-GitHubGet { param([string]$Url, [int]$TimeoutSec = 30) return '{"message":"API rate limit exceeded","documentation_url":"https://docs.github.com/rate_limit"}' }
    $vDir2 = Join-Path $tmp 'verify-rl'
    New-Item -ItemType Directory -Path $vDir2 -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $vDir2 'mumu-menu.ps1'), "# menu`nline2`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir2 'mumu-menu.cjs'), "// js`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir2 'SKILL.md'), "# skill`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir2 'README.md'), "# readme`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir2 'bootstrap-update.ps1'), "# updater`n", $utf8NoBom)
    # Diagnostic trio present on disk: with the rate-limit stub every fetch
    # fails, so these must end DOWNLOAD-FAIL (partial), never MISSING-drift.
    [System.IO.File]::WriteAllText((Join-Path $vDir2 'Watch-MumuConnections.ps1'), "# watcher`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir2 'Test-MumuTunnelAB.ps1'), "# ab`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir2 'Diag-MumuNx.ps1'), "# diag`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir2 'mmor-run.ps1'), "# mmor`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir2 'mumu-f11-probe.ps1'), "# f11`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir2 'mumu-token-manager.ps1'), "# tokens`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir2 'mumu-ui.ps1'), "# ui`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir2 'mumu-ui.cmd'), "launcher`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $vDir2 'bootstrap-update.cmd'), "launcher`n", $utf8NoBom)
    $ScriptDir = $vDir2
    $rlReport = Test-InstallationIntegrity -Tag 'vTest'
    Assert-True -Name 'rate-limit body reported as DOWNLOAD-FAIL, not drift' -Condition (@($rlReport | Where-Object { $_ -like 'DOWNLOAD-FAIL*' }).Count -ge 1) -Detail ($rlReport -join ' // ')
    Assert-True -Name 'rate-limited run ends partial, not drift' -Condition (@($rlReport | Where-Object { $_ -eq 'summary|partial|download failures' }).Count -eq 1) -Detail ($rlReport -join ' // ')
    Remove-Item -LiteralPath (Join-Path $vDir2 'mumu-menu.ps1') -Force

    # ── T8: release ZIP self-test (#19) - Test-ReleaseZip before unpacking ──
    Write-Host 'T8: ZIP self-test must pass a correct ZIP and fail tampered/wrong ones' -ForegroundColor Cyan
    foreach ($name in 'Test-ReleaseZip') {
        $zf = $mAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true) | Select-Object -First 1
        if (-not $zf) { throw "$name function not found in mumu-menu.ps1" }
        . ([scriptblock]::Create($zf.Extent.Text))
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    Add-Type -AssemblyName System.IO.Compression -ErrorAction SilentlyContinue
    $zDir = Join-Path $tmp 'zipcheck'
    New-Item -ItemType Directory -Path $zDir -Force | Out-Null
    $scriptVerLine = "`$scriptVer = '1.19.6'"

    function New-ZipFixture {
        param([string]$Path, [string]$Ver = '1.19.6', [string[]]$Omit = @(), [string[]]$Extra = @())
        $zipToCreate = Join-Path $zDir ('tmp_' + [IO.Path]::GetFileName($Path) + '.zip')
        if (Test-Path -LiteralPath $zipToCreate) { Remove-Item -LiteralPath $zipToCreate -Force }
        $archive = [System.IO.Compression.ZipFile]::Open($zipToCreate, [System.IO.Compression.ZipArchiveMode]::Create)
        try {
            $fileBodies = @{
                'mumu-menu.ps1'        = "# menu`n$scriptVerLine`n# body`n"
                'mumu-menu.cjs'        = "// js`n"
                'SKILL.md'             = "# skill`n"
                'README.md'            = "# readme`n"
                'bootstrap-update.ps1' = "# updater`n"
                'Watch-MumuConnections.ps1' = "# watcher`n"
                'Test-MumuTunnelAB.ps1' = "# ab`n"
                'Diag-MumuNx.ps1'      = "# diag`n"
                'mmor-run.ps1'         = "# mmor`n"
                'mumu-f11-probe.ps1'   = "# f11`n"
                'mumu-token-manager.ps1' = "# tokens`n"
                'mumu-ui.ps1'          = "# ui`n"
                'mumu-ui.cmd'          = "launcher`n"
                'bootstrap-update.cmd' = "launcher`n"
                '.version'             = 'v1.19.6'
            }
            foreach ($name in $fileBodies.Keys) {
                if ($Omit -contains $name) { continue }
                $entry = $archive.CreateEntry($name)
                $w = New-Object System.IO.StreamWriter($entry.Open(), (New-Object System.Text.UTF8Encoding($false)))
                $w.Write($fileBodies[$name]); $w.Dispose()
            }
            foreach ($extra in $Extra) {
                $entry = $archive.CreateEntry($extra)
                $w = New-Object System.IO.StreamWriter($entry.Open(), (New-Object System.Text.UTF8Encoding($false)))
                $w.Write('extra'); $w.Dispose()
            }
        } finally { $archive.Dispose() }
        Move-Item -LiteralPath $zipToCreate -Destination $Path -Force
        # Sidecar: canonical 'sha256  filename' line
        $h = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLower()
        Set-Content -LiteralPath "$Path.sha256" -Value "$h  $([IO.Path]::GetFileName($Path))" -Encoding Ascii
    }

    # Case 1: correct ZIP -> all three checks OK
    $zipOk = Join-Path $zDir 'MuMuManager-CLI-Menu-v1.19.6.zip'
    New-ZipFixture -Path $zipOk
    $r1 = Test-ReleaseZip -ZipPath $zipOk -ExpectedTag 'v1.19.6'
    Assert-True -Name 'correct ZIP passes all checks' -Condition ($r1.Ok) -Detail ($r1.Checks -join ' // ')
    Assert-True -Name 'sidecar sha256 matched exactly' -Condition ($r1.ZipHash -eq $r1.SidecarHash) -Detail ($r1.Checks -join ' // ')
    Assert-True -Name 'file set check present and OK' -Condition (@($r1.Checks) -contains 'file set: OK (15 files)') -Detail ($r1.Checks -join ' // ')
    Assert-True -Name 'scriptVer read from archive matches tag' -Condition ($r1.ZipVersion -eq '1.19.6') -Detail ($r1.Checks -join ' // ')

    # Case 2: tampered archive (byte flip after sidecar) -> sha256 must fail
    $zipTamper = Join-Path $zDir 'MuMuManager-CLI-Menu-v1.19.6-tampered.zip'
    Copy-Item -LiteralPath $zipOk -Destination $zipTamper -Force
    $bytes = [System.IO.File]::ReadAllBytes($zipTamper); $bytes[200] = $bytes[200] -bxor 0xFF; [System.IO.File]::WriteAllBytes($zipTamper, $bytes)
    $r2 = Test-ReleaseZip -ZipPath $zipTamper -ExpectedTag 'v1.19.6'
    Assert-True -Name 'tampered ZIP fails the sha256 check' -Condition (-not $r2.Ok -and $r2.ZipHash -ne $r2.SidecarHash) -Detail ($r2.Checks -join ' // ')

    # Case 3: wrong sidecar content -> must fail even with a good ZIP
    $zipWrong = Join-Path $zDir 'MuMuManager-CLI-Menu-v1.19.6-wrongsidecar.zip'
    Copy-Item -LiteralPath $zipOk -Destination $zipWrong -Force
    Copy-Item -LiteralPath "$zipOk.sha256" -Destination "$zipWrong.sha256" -Force
    Set-Content -LiteralPath "$zipWrong.sha256" -Value (('0' * 64) + "  wrong") -Encoding Ascii
    $r3 = Test-ReleaseZip -ZipPath $zipWrong -ExpectedTag 'v1.19.6'
    Assert-True -Name 'bad sidecar hash fails verification' -Condition (-not $r3.Ok) -Detail ($r3.Checks -join ' // ')

    # Case 4: scriptVer inside the archive does not match the tag
    $zipVer = Join-Path $zDir 'MuMuManager-CLI-Menu-v1.19.9.zip'
    New-ZipFixture -Path $zipVer -Ver '1.19.6'
    $r4 = Test-ReleaseZip -ZipPath $zipVer -ExpectedTag 'v1.19.9'
    Assert-True -Name 'scriptVer/tag mismatch fails verification' -Condition (-not $r4.Ok -and (@($r4.Checks | Where-Object { $_ -like 'scriptVer: MISMATCH*' }).Count -eq 1)) -Detail ($r4.Checks -join ' // ')

    # Case 5: incomplete file set (missing SKILL.md + .version, extra file)
    $zipSet = Join-Path $zDir 'MuMuManager-CLI-Menu-v1.19.6-badset.zip'
    New-ZipFixture -Path $zipSet -Omit @('SKILL.md', '.version') -Extra @('bonus.txt')
    $r5 = Test-ReleaseZip -ZipPath $zipSet -ExpectedTag 'v1.19.6'
    Assert-True -Name 'incomplete file set fails verification' -Condition (-not $r5.Ok) -Detail ($r5.Checks -join ' // ')
    Assert-True -Name 'missing and unexpected files are named' -Condition ((@($r5.Checks | Where-Object { $_ -match 'missing: SKILL\.md, \.version' }).Count -eq 1) -and (@($r5.Checks | Where-Object { $_ -match 'unexpected: bonus\.txt' }).Count -eq 1)) -Detail ($r5.Checks -join ' // ')

    # Case 6: missing archive -> clean failure, no throw
    $r6 = Test-ReleaseZip -ZipPath (Join-Path $zDir 'no-such-zip.zip') -ExpectedTag 'v1.19.6'
    Assert-True -Name 'missing archive fails cleanly' -Condition ((-not $r6.Ok) -and (@($r6.Checks | Where-Object { $_ -like 'zip: MISSING*' }).Count -eq 1)) -Detail ($r6.Checks -join ' // ')

    # Client entry points: bootstrap -VerifyZip mode and the [F] prompt
    Assert-True -Name 'bootstrap -VerifyZip mode is wired' -Condition ((Get-Content -LiteralPath (Join-Path $root 'bootstrap-update.ps1') -Raw -Encoding UTF8) -match '\$VerifyZip') -Detail 'VerifyZip param not found'
    Assert-True -Name '[F] offers release ZIP verification' -Condition ((Get-Content -LiteralPath $menuPath -Raw -Encoding UTF8) -match 'Verify a downloaded release ZIP') -Detail 'prompt not found'

    # ── T9: bootstrap post-download hash verification (parity with [U]) ──
    Write-Host 'T9: bootstrap hash verify - vectors, symmetric trim, API-error skip, wiring' -ForegroundColor Cyan
    $bErrors = $null
    $bAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'bootstrap-update.ps1'), [ref]$null, [ref]$bErrors)
    if ($bErrors -and $bErrors.Count) { throw "bootstrap-update.ps1 has syntax errors: $($bErrors[0].Message)" }
    $gexText = ''
    foreach ($name in 'Get-ContentHash', 'Get-ExpectedHashes', 'Test-GitSha') {
        $bf = $bAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true) | Select-Object -First 1
        if (-not $bf) { throw "$name function not found in bootstrap-update.ps1" }
        if ($name -eq 'Get-ExpectedHashes') { $gexText = $bf.Extent.Text }
        . ([scriptblock]::Create($bf.Extent.Text))
    }
    Assert-True -Name 'Get-ContentHash matches the SHA-256 vector for "abc"' -Condition ((Get-ContentHash 'abc') -eq 'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD') -Detail (Get-ContentHash 'abc')
    Assert-True -Name 'Get-ContentHash trims trailing whitespace symmetrically (no phantom mismatch)' -Condition ((Get-ContentHash "body`r`n") -eq (Get-ContentHash 'body')) -Detail 'trailing newline changes the hash'
    # Issue #22: Test-GitSha gate + ref pinning inside Get-ExpectedHashes.
    Assert-True -Name 'Test-GitSha accepts 40-hex and rejects tag names' -Condition (((Test-GitSha ('a' * 40)) -eq $true) -and ((Test-GitSha 'v1.2.3') -eq $false) -and ((Test-GitSha '') -eq $false)) -Detail '40-hex gate broken'
    Assert-True -Name 'Get-ExpectedHashes pins the tag to its commit SHA' -Condition ($gexText -match 'git/ref/tags/') -Detail 'no ref-resolution call in Get-ExpectedHashes'
    # Hermetic stub for the API fetch inside Get-ExpectedHashes.
    # Non-ASCII body: with the old console-captured fetch the OEM codepage
    # mangled it (caught live in v1.20.2 - false HASH MISMATCH on every file).
    function Invoke-CurlGetRaw { param([string]$Url)
        if ($Url -match '/git/ref/tags/([^/]+)$') { return (ConvertTo-Json @{ object = @{ sha = ('a' * 40); type = 'commit' } } -Compress) }
        if ($Url -match '/contents/([^?]+)\?') { $n = $Matches[1] } else { $n = '' }
        switch ($n) {
            'mumu-menu.ps1'        { return "# меню тело`n" }
            'SKILL.md'             { return '{"message":"API rate limit exceeded for 1.2.3.4.","documentation_url":"https://docs.github.com"}' }
            'README.md'            { return $null }
            default                { return $null }
        }
    }
    $exp = Get-ExpectedHashes -Tag 'v1.20.2' -Names @('mumu-menu.ps1', 'SKILL.md', 'README.md', 'bootstrap-update.ps1')
    Assert-True -Name 'expected hash computed from (non-ASCII) tag content' -Condition ($exp['mumu-menu.ps1'] -eq (Get-ContentHash "# меню тело`n")) -Detail "got: $($exp['mumu-menu.ps1'])"
    Assert-True -Name 'rate-limit JSON body skipped (never treated as content)' -Condition (-not $exp.ContainsKey('SKILL.md')) -Detail 'SKILL.md present in expected hashes'
    Assert-True -Name 'null response skipped' -Condition (-not $exp.ContainsKey('README.md')) -Detail 'README.md present in expected hashes'
    Assert-True -Name 'expected hashes use the byte-exact raw fetch (OEM-codepage safe)' -Condition (($gexText -match 'Invoke-CurlGetRaw') -and ($gexText -notmatch 'Invoke-CurlGet "')) -Detail 'Get-ExpectedHashes must call Invoke-CurlGetRaw, not the console-captured Invoke-CurlGet'
    Assert-True -Name 'pin resolution uses the raw fetch, never the console-captured helper' -Condition ($gexText -notmatch 'Invoke-CurlGet "') -Detail 'ref resolution must not use Invoke-CurlGet'
    $bRaw = Get-Content -LiteralPath (Join-Path $root 'bootstrap-update.ps1') -Raw -Encoding UTF8
    Assert-True -Name '-NoVerify opt-out is wired' -Condition ($bRaw -match '\[switch\]\$NoVerify') -Detail 'NoVerify param not found'
    Assert-True -Name 'post-download (hash OK) verdict is wired' -Condition ($bRaw -match 'hash OK') -Detail 'hash OK output not found'
    Assert-True -Name 'expected-hashes fetch is wired before the download loop' -Condition ($bRaw -match 'Get-ExpectedHashes -Tag \$remoteTag') -Detail 'fetch call not found'

    # ── T10: single-flight update lock (issue #24) ─────────────────────
    Write-Host 'T10: single-flight update lock - atomic create, refusal, stale-break, wiring' -ForegroundColor Cyan
    foreach ($name in 'Test-UpdateLockStale', 'Get-UpdateLockMessage', 'New-UpdateLock', 'Remove-UpdateLock') {
        $lf = $bAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true) | Select-Object -First 1
        if (-not $lf) { throw "$name function not found in bootstrap-update.ps1" }
        . ([scriptblock]::Create($lf.Extent.Text))
    }
    $lockDir = Join-Path $tmp 'lockdir'
    New-Item -ItemType Directory -Path $lockDir -Force | Out-Null
    $savedJournalFile = $journalFile
    $journalFile = Join-Path $lockDir 'update-journal.log'
    try {
        # Atomic create: absent lock -> acquired, payload present.
        Assert-True -Name 'lock acquired on empty dir' -Condition ((New-UpdateLock -Dir $lockDir) -eq $true) -Detail 'CreateNew failed on absent lock'
        $lockPayload = Get-Content -LiteralPath (Join-Path $lockDir '.update-lock') -TotalCount 1 -ErrorAction SilentlyContinue
        Assert-True -Name 'lock payload records PID and timestamp' -Condition ($lockPayload -match '^PID \d+ started \d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$') -Detail "payload: $lockPayload"
        # Second concurrent claim -> refused + journaled update-skipped.
        Assert-True -Name 'second concurrent claim refused' -Condition ((New-UpdateLock -Dir $lockDir) -eq $false) -Detail 'CreateNew must fail when the lock exists'
        $jSkip = @(Get-Content -LiteralPath $journalFile -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { ($_ -split "`t")[2] -eq 'update-skipped' })
        Assert-True -Name 'refusal journaled as update-skipped' -Condition ($jSkip.Count -eq 1) -Detail "events: $($jSkip.Count)"
        # Release in finally is the contract - the file must vanish.
        Remove-UpdateLock -Dir $lockDir
        Assert-True -Name 'lock removed cleanly (finally contract)' -Condition (-not (Test-Path -LiteralPath (Join-Path $lockDir '.update-lock'))) -Detail 'lock file left behind'
        # Stale break: 20-minute-old lock must be broken and re-acquired.
        $stalePath = Join-Path $lockDir '.update-lock'
        Set-Content -LiteralPath $stalePath -Value 'PID 999999 started 2026-01-01 00:00:00'
        [System.IO.File]::SetLastWriteTime($stalePath, (Get-Date).AddMinutes(-20))
        Assert-True -Name '20-minute-old lock detected as stale' -Condition ((Test-UpdateLockStale -LockPath $stalePath) -eq $true) -Detail 'staleness threshold broken'
        Assert-True -Name 'stale lock broken and re-acquired' -Condition ((New-UpdateLock -Dir $lockDir) -eq $true) -Detail 'stale-break failed'
        $rePayload = Get-Content -LiteralPath $stalePath -TotalCount 1
        Assert-True -Name 'new holder recorded after stale-break' -Condition (($rePayload -match "^PID $PID ") -and ($rePayload -notmatch '999999')) -Detail "payload: $rePayload"
        Remove-UpdateLock -Dir $lockDir
        # Refusal message names the holder and the expiry.
        Set-Content -LiteralPath $stalePath -Value 'PID 4242 started 2026-09-15 12:00:00'
        $lmsg = Get-UpdateLockMessage -LockPath $stalePath
        Assert-True -Name 'refusal message names holder and expiry' -Condition (($lmsg -match 'held by PID 4242') -and ($lmsg -match '10 minutes')) -Detail "msg: $lmsg"
        Remove-UpdateLock -Dir $lockDir
    } finally {
        $journalFile = $savedJournalFile
        Remove-UpdateLock -Dir $lockDir
    }
    # Both updaters honor the same lock in the same directory.
    $mRaw = Get-Content -LiteralPath $menuPath -Raw -Encoding UTF8
    Assert-True -Name '[U] acquires the lock after the confirm prompt' -Condition (($mRaw -match 'New-UpdateLock -Dir \$ScriptDir') -and ($mRaw -match 'Remove-UpdateLock -Dir \$ScriptDir')) -Detail 'menu lock wiring not found'
    Assert-True -Name 'bootstrap acquires the lock before touching files' -Condition ($bRaw -match 'New-UpdateLock -Dir \$TargetDir') -Detail 'bootstrap lock wiring not found'
    Assert-True -Name 'bootstrap releases the lock in finally' -Condition ($bRaw -match 'finally \{[\s\S]*?Remove-UpdateLock -Dir \$TargetDir[\s\S]*?\}') -Detail 'no finally release found'

    # ── T11: -Diagnose report without the menu (issue #29) ──────────────
    Write-Host 'T11: -Diagnose - menu-free findings, scriptVer parse incl. broken file, wiring' -ForegroundColor Cyan
    foreach ($name in 'Get-ScriptVerFromText', 'Get-BootstrapFindings') {
        $df = $bAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true) | Select-Object -First 1
        if (-not $df) { throw "$name function not found in bootstrap-update.ps1" }
        . ([scriptblock]::Create($df.Extent.Text))
    }
    $diagDir = Join-Path $tmp 'diag-install'
    New-Item -ItemType Directory -Path $diagDir -Force | Out-Null
    try {
        $diagMenu = Join-Path $diagDir 'mumu-menu.ps1'
        $diagVer = Join-Path $diagDir '.version'
        $diagJournal = Join-Path $diagDir 'update-journal.log'
        Set-Content -LiteralPath $diagMenu -Value "`$scriptVer = '1.21.8'"
        Set-Content -LiteralPath $diagVer -Value 'v1.21.8' -NoNewline
        $fOk = @(Get-BootstrapFindings -Dir $diagDir -MenuPath $diagMenu -VersionFile $diagVer -JournalFile $diagJournal)
        # Assert only on fixture-controlled areas: 'mumu' depends on the runner
        # having MuMu installed, 'journal' fires its fresh-install info here.
        Assert-True -Name 'healthy install: zero error/warn findings (install/lock)' -Condition (@($fOk | Where-Object { ($_.area -eq 'install' -or $_.area -eq 'lock') -and $_.severity -ne 'info' }).Count -eq 0) -Detail "findings: $($fOk.Count)"
        # Wedge: marker ahead of the content -> error naming the repair path.
        Set-Content -LiteralPath $diagVer -Value 'v1.22.0' -NoNewline
        $fWedge = @(Get-BootstrapFindings -Dir $diagDir -MenuPath $diagMenu -VersionFile $diagVer -JournalFile $diagJournal)
        Assert-True -Name 'wedge detected as error naming -Force repair' -Condition (@($fWedge | Where-Object { $_.severity -eq 'error' -and $_.message -match 'AHEAD' }).Count -eq 1) -Detail "findings: $($fWedge.Count)"
        # Broken menu file: the scriptVer parse must still work on unparseable text.
        # Content (1.23.0) is ahead of the marker (v1.22.0) -> warn about an interrupted update.
        Set-Content -LiteralPath $diagMenu -Value "this file is ) not ( parseable as PowerShell`r`n`$scriptVer = '1.23.0'"
        $parsedVer = Get-ScriptVerFromText -Text ([System.IO.File]::ReadAllText($diagMenu))
        Assert-True -Name 'scriptVer parsed from unparseable menu text' -Condition ($parsedVer -eq '1.23.0') -Detail "got: $parsedVer"
        $fBroken = @(Get-BootstrapFindings -Dir $diagDir -MenuPath $diagMenu -VersionFile $diagVer -JournalFile $diagJournal)
        Assert-True -Name 'content ahead of marker still warns via the broken file' -Condition (@($fBroken | Where-Object { $_.severity -eq 'warn' -and $_.message -match 'newer than the marker' }).Count -eq 1) -Detail "findings: $($fBroken.Count)"
        # Wiring: the switch exists, runs before anything else, no network.
        Assert-True -Name 'bootstrap wires -Diagnose with the findings report' -Condition (($bRaw -match '\[switch\]\$Diagnose') -and ($bRaw -match 'if \(\$Diagnose\)') -and ($bRaw -match 'Get-BootstrapFindings ')) -Detail 'diagnose wiring not found'
        Assert-True -Name 'diagnose exit codes: 1 on error/warn, 0 otherwise' -Condition ($bRaw -match 'if \(\$errCount -gt 0 -or \$warnCount -gt 0\) \{ exit 1 \} else \{ exit 0 \}') -Detail 'exit-code contract not found'
        Assert-True -Name 'diagnose is read-only (no network in the report path)' -Condition ($bRaw -match 'No network, no mutations') -Detail 'guard comment missing'
    } finally {
        Remove-Item -LiteralPath $diagDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    # ── T12: rate-limit verdict explanation (v1.22.2) ───────────────────
    Write-Host 'T12: rate-limit response produces an honest, actionable verdict' -ForegroundColor Cyan
    try {
        $rlDir = Join-Path $tmp 'ratelimit'
        New-Item -ItemType Directory -Path $rlDir -Force | Out-Null
        # The verdict block parses $releaseJson for the rate-limit marker;
        # assert the exact wiring instead of hitting the live API.
        $rlWire = $bRaw.Contains('"message"\s*:\s*"([^"]*rate limit[^"]*)"')
        Assert-True -Name 'verdict block inspects the response body for a rate-limit message' -Condition $rlWire -Detail 'rate-limit detection regex not found in the verdict block'
        Assert-True -Name 'the warning explains the unauthenticated 60 req/hr quota' -Condition ($bRaw -match '60 requests/hour per IP') -Detail 'quota explanation missing'
        Assert-True -Name 'the warning points at [K] token setup as the fix' -Condition ($bRaw -match '\[K\]') -Detail 'no token hint in the warning'
        Assert-True -Name 'token path reports the exhausted/invalid token instead' -Condition ($bRaw -match 'token quota \(5000/hour\) is exhausted') -Detail 'token-path message missing'
        # The token now lives in $script:token for the whole run: a plain
        # $token was a local that also let a dot-sourced caller's stale value
        # through. Accept either spelling so the guard tracks the branch.
        Assert-True -Name 'no-token path is distinguished from token path' -Condition ($bRaw -match 'if \(-not \$(script:)?token\)') -Detail 'no branch on token presence'
    } finally {
        Remove-Item -LiteralPath $rlDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    # ── T12b: token probe runs AFTER the saved token is read ──────────
    # Field report (v10.4.95): the probe sat near the top, before the
    # .github-token.dpapi read. A dot-sourced run then probed the stale
    # $token the session still had: three 401s and a false "re-save via
    # [K]", while the real saved token loaded fine right after.
    Write-Host 'T12b: token probe comes after the .github-token.dpapi read' -ForegroundColor Cyan
        $idxTokenFile = $bRaw.IndexOf('.github-token.dpapi')
        $idxProbe     = $bRaw.IndexOf('api.github.com/rate_limit')
        Assert-True -Name 'the saved token file is read by bootstrap' -Condition ($idxTokenFile -gt 0) -Detail '.github-token.dpapi read not found'
        Assert-True -Name 'the token probe is present' -Condition ($idxProbe -gt 0) -Detail 'rate_limit probe not found'
        Assert-True -Name 'token probe sits AFTER the saved token is read' -Condition (($idxTokenFile -gt 0) -and ($idxProbe -gt $idxTokenFile)) -Detail "probe at $idxProbe, token read at $idxTokenFile - the probe must follow the read"
        # A second, earlier probe would be caught by the first-index check above.
        # One probe call, not one mention: the URL appears twice in the same
        # call (the argv and the -Url argument).
        Assert-True -Name 'only one token probe exists' -Condition (([regex]::Matches($bRaw, [regex]::Escape("-Url 'https://api.github.com/rate_limit'")).Count) -eq 1) -Detail 'more than one rate_limit probe in the script'
        # The probe must send the loaded value, not a plain $token that a
        # dot-sourced caller could already have set.
        $probeLine = ($bRaw -split "`r?`n" | Where-Object { $_ -match 'Authorization: token \$script:token' })
        Assert-True -Name 'token probe sends the loaded $script:token' -Condition (@($probeLine).Count -ge 1) -Detail 'probe does not use $script:token'

    # ── T12c: the updater never writes the token or the settings ──────
    # The update replaces the release file set in the folder where user
    # data also lives: .github-token.dpapi (saved token) and
    # mumu-ui.settings.json (UI settings). An update that rewrote or
    # deleted either file would erase the user's token or settings.
    Write-Host 'T12c: bootstrap never writes .github-token.dpapi or mumu-ui.settings.json' -ForegroundColor Cyan
    $protectNames = @('.github-token.dpapi', 'mumu-ui.settings.json')
    # Any of these in the same line as a protected name means a write.
    $writePattern = 'Set-Content|Add-Content|Out-File|Tee-Object|Copy-Item|Move-Item|Remove-Item|Rename-Item|New-Item|Clear-Content|Set-Item|Export-Csv|Export-Clixml|WriteAllText|WriteAllBytes|WriteAllLines|AppendAllText|::Delete|\.Create\('
    $nameLines = @(($bRaw -split "`r?`n") | Where-Object { $line = $_; @($protectNames | Where-Object { $line.Contains($_) }).Count -gt 0 })
    Assert-True -Name 'both protected names exist in the script (guard reads real lines)' -Condition (@($protectNames | Where-Object { $bRaw.Contains($_) }).Count -eq 2) -Detail 'a protected name is missing from bootstrap-update.ps1'
    $badLines = @($nameLines | Where-Object { $_ -match $writePattern })
    Assert-True -Name 'no write verb shares a line with a protected file' -Condition ($badLines.Count -eq 0) -Detail ("write line(s): " + ($badLines -join ' | '))
    # Production code reaches both files through variables: $tokenFile for
    # the saved token, $settingsPath for the UI settings. A write through
    # either variable must be caught the same way as a literal path.
    $pathVars = @('$tokenFile', '$settingsPath')
    Assert-True -Name 'both path variables exist in the script' -Condition (@($pathVars | Where-Object { $bRaw.Contains($_) }).Count -eq 2) -Detail 'a path variable is missing from bootstrap-update.ps1'
    $varLines = @(($bRaw -split "`r?`n") | Where-Object { $line = $_; @($pathVars | Where-Object { $line.Contains($_) }).Count -gt 0 })
    Assert-True -Name 'the path variables are used (guard reads real lines)' -Condition ($varLines.Count -gt 0) -Detail 'no line uses $tokenFile or $settingsPath'
    $badVarLines = @($varLines | Where-Object { $_ -match $writePattern })
    Assert-True -Name 'no write verb shares a line with $tokenFile or $settingsPath' -Condition ($badVarLines.Count -eq 0) -Detail ("write line(s): " + ($badVarLines -join ' | '))
    # The download and clone loops copy only the release file set, so the
    # set itself must not name user data either.
    $filesAst = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.ArrayLiteralAst] }, $true) | Where-Object { $_.Extent.Text -match "'mumu-menu\.ps1'" })
    Assert-True -Name 'release file set found in the script' -Condition ($filesAst.Count -ge 1) -Detail 'no $files array found'
    $filesText = ($filesAst | ForEach-Object { $_.Extent.Text }) -join "`n"
    Assert-True -Name 'release file set names no user data' -Condition (@($protectNames | Where-Object { $filesText.Contains($_) }).Count -eq 0) -Detail 'a protected file is in the release file set'
    # A wildcard copy of the whole checkout would carry anything into the target.
    Assert-True -Name 'no wildcard copy from the checkout into the target' -Condition ($bRaw -notmatch 'Copy-Item[^\r\n]*\\\*') -Detail 'Copy-Item with a wildcard source found'

    # ── T13: dry-run plan (-WhatIf) ──────────────────────────────────
    Write-Host 'T13: -WhatIf dry-run - plan preview, zero mutations, honest unknown-remote case' -ForegroundColor Cyan
    try {
        $drDir = Join-Path $tmp 'dryrun'
        New-Item -ItemType Directory -Path $drDir -Force | Out-Null
        # Same philosophy as T12: assert the exact wiring and block position
        # instead of hitting the live API. The block must know the remote
        # version (plan says what WILL be installed) and must run before
        # the lock, backup and download loop - the first mutation points.
        # The Layero, GitFlic and GitLab sources have their own dry-run plans earlier
        # in the file. Anchor every index on the GitHub path's release read,
        # not on the freshness check those mirrors now perform.
        $idxRemote = $bRaw.IndexOf('$releaseJson = Invoke-CurlGet "$apiBase/releases/latest"')
        $idxWhatIf = $bRaw.IndexOf('if ($WhatIf) {', [Math]::Max(0, $idxRemote))
        $idxLock   = $bRaw.IndexOf('New-UpdateLock -Dir $TargetDir', [Math]::Max(0, $idxWhatIf))
        $idxLoop   = $bRaw.IndexOf('foreach ($f in $files)', [Math]::Max(0, $idxWhatIf))
        Assert-True -Name 'bootstrap wires the -WhatIf switch and the dry-run block' -Condition (($bRaw -match '\[switch\]\$WhatIf') -and ($idxWhatIf -gt 0)) -Detail 'dry-run wiring not found'
        Assert-True -Name 'dry-run block sits after the remote version check (plan knows the target version)' -Condition ($idxWhatIf -gt $idxRemote) -Detail "whatif=$idxWhatIf remote=$idxRemote"
        Assert-True -Name 'dry-run block runs before the lock and the download loop (zero mutations)' -Condition (($idxWhatIf -lt $idxLock) -and ($idxWhatIf -lt $idxLoop)) -Detail "whatif=$idxWhatIf lock=$idxLock loop=$idxLoop"
        # v10.3.1: a version marker is not proof the file set is complete - a
        # release can ADD a file (10.3.0 added mumu-menu.cjs). The gate must scan
        # the declared set before it may exit with 'Up to date'.
        $idxMissing = $bRaw.IndexOf('$missingFiles = @($files | Where-Object')
        $idxUpToDate = $bRaw.IndexOf('  Up to date ($localTag) - nothing to download.')
        Assert-True -Name 'up-to-date gate verifies the declared file set before exiting' -Condition (($idxMissing -gt 0) -and ($idxMissing -lt $idxUpToDate)) -Detail "missingFiles=$idxMissing upToDate=$idxUpToDate"
        Assert-True -Name 'a missing file turns the up-to-date verdict into a repair run' -Condition (($bRaw -match 'Repairing: downloading the release file set') -and ($bRaw -match 'repair of \$remoteTag \(file set incomplete')) -Detail 'repair wording missing'
        Assert-True -Name 'plan names the three action classes (fresh install / update / forced re-download)' -Condition (($bRaw -match 'fresh install of') -and ($bRaw -match 'update \$localTag -> \$remoteTag') -and ($bRaw -match 're-download of the current version')) -Detail 'action classes missing'
        Assert-True -Name 'plan documents verification and the -NoVerify exception' -Condition (($bRaw -match 'Verify:') -and ($bRaw -match 'if \(\$NoVerify\)')) -Detail 'verification preview missing'
        Assert-True -Name 'plan previews backup, .version and self-refresh without promising them' -Condition (($bRaw -match 'would be copied to backup') -and ($bRaw -match 'would be set to') -and ($bRaw -match 'self-applies after a successful run')) -Detail 'preview wording missing'
        Assert-True -Name 'unknown remote version exits nonzero with an honest message' -Condition (($bRaw -match 'the plan cannot be built') -and ($bRaw -match 'exit 1')) -Detail 'unknown-remote path missing'
        # Side-effect guard: no mutation calls INSIDE the block. The window
        # ends at the single-flight lock comment - the first legitimate
        # mutation lives right after the block and must not be counted.
        $idxLockComment = $bRaw.IndexOf('Single-flight lock')
        $blockEnd = if ($idxLockComment -gt $idxWhatIf) { $idxLockComment } else { $idxWhatIf + 4000 }
        $blockText = $bRaw.Substring($idxWhatIf, $blockEnd - $idxWhatIf)
        Assert-True -Name 'dry-run ends with the apply hint and exits without side effects' -Condition (($bRaw -match 'Run without -WhatIf to apply\.') -and (-not ($blockText -match 'Download-File|Set-Content|Write-UpdateJournal|New-UpdateLock|Remove-Item'))) -Detail 'apply hint or side-effect guard missing'
        Assert-True -Name 'usage docs list -WhatIf' -Condition ($bRaw -match '-File bootstrap-update\.ps1 -WhatIf') -Detail 'header comment missing the flag'
    } finally {
        Remove-Item -LiteralPath $drDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    # ── T14: .version marker write (BOM-less) ────────────────────────
    Write-Host 'T14: .version marker written BOM-less (PS 5.1 Set-Content UTF8 emits a BOM)' -ForegroundColor Cyan
    # The write must go through WriteAllText with UTF8Encoding($false),
    # not Set-Content -Encoding UTF8 (BOM in PS 5.1). The byte check in
    # T1-style live runs cannot assert this on rate-limited runners -
    # wiring is deterministic, so assert the wiring.
    $idxVerWrite = $bRaw.IndexOf('[System.IO.File]::WriteAllText($versionFile, $remoteTag, (New-Object System.Text.UTF8Encoding($false)))')
    Assert-True -Name '.version is written via WriteAllText with UTF8Encoding($false)' -Condition ($idxVerWrite -gt 0) -Detail 'BOM-less writer not found'
    Assert-True -Name 'no Set-Content/Out-File writes remain for the .version marker' -Condition (-not ($bRaw -match '(?m)^.*(Set-Content|Out-File)[^\r\n]*\$versionFile\b')) -Detail 'legacy BOM-emitting writer still present'

    # ── T15: saved-token rejection clears the token ONCE (v1.22.43) ──
    Write-Host 'T15: Bad-credentials fallback disables the saved token at script scope' -ForegroundColor Cyan
    # The shadowing bug: a function-local "$token = $null" left the script
    # variable untouched, so every next request re-attached the rejected
    # token and repeated the attach-reject-retry round-trip per file.
    # Invoke-CurlGet (API calls) still clears a rejected token at script
    # scope; Download-File no longer touches the token at all - a download
    # runs anonymously, so it has no rejection path.
    Assert-True -Name 'Invoke-CurlGet fallback writes $script:token' -Condition ($bRaw -match '(?s)function Invoke-CurlGet.*?\$script:token\s*=\s*\$null') -Detail 'script-scope clear missing in Invoke-CurlGet'
    $dlBody = if ($bRaw -match '(?s)function Download-File(.*?)function Get-ContentHash') { $Matches[1] } else { '' }
    # Anonymous is the primary request; the token is a rescue after it fails.
    Assert-True -Name 'Download-File keeps the token out of the primary request' -Condition ($dlBody -and $dlBody.IndexOf('Authorization: token') -gt $dlBody.IndexOf("-o', `$tmpFile)")) -Detail 'token attached before the anonymous attempt'
    Assert-True -Name 'no bare \$token = $null in code (shadowing regression)' -Condition (((($bRaw -split "\r?\n") | Where-Object { $_ -notmatch '^\s*#' -and $_ -notmatch '^\$token\s*=\s*\$null\s*$' }) -join "`n") -notmatch '(?<!script:)\$token\s*=\s*\$null') -Detail 'a function-local assignment still shadows the script variable (comments and top-level init excluded)'
    Assert-True -Name 'fallback explains how to restore the token' -Condition ($bRaw -match 're-save via mumu-menu \[K\] \(DPAPI\) or use -NoAuth') -Detail 'restore hint missing'

    # ── T16: HTTPS-only downloads + no certificate store writes ──────
    Write-Host 'T16: downloads are HTTPS-pinned and no certificate is created or imported' -ForegroundColor Cyan
    # A Sigma review read an updater that writes files with curl and re-signs a
    # script as a downloader plus a certificate-store change. The download pin
    # is real hardening (a redirect cannot downgrade to http); the certificate
    # claim is false and is now guarded here: only an existing CurrentUser\My
    # certificate may be read.
    $dlStart = $bRaw.IndexOf('function Download-File')
    $rawStart = $bRaw.IndexOf('function Invoke-CurlGetRaw')
    $dlText = if ($dlStart -ge 0 -and $rawStart -gt $dlStart) { $bRaw.Substring($dlStart, $rawStart - $dlStart) } else { '' }
    $rawText = if ($rawStart -ge 0) { $bRaw.Substring($rawStart, [Math]::Min(2000, $bRaw.Length - $rawStart)) } else { '' }
    Assert-True -Name 'Download-File pins curl to https for https URLs' -Condition (($dlText.Contains("'--proto'")) -and ($dlText.Contains("'=https'")) -and ($dlText.Contains("'--proto-redir'")) -and ($dlText.Contains('if ($Url -match ''^https://'')'))) -Detail 'protocol pin missing in Download-File'
    Assert-True -Name 'the raw fetch pins the protocol too (it writes a temp file)' -Condition (($rawText.Contains("'--proto'")) -and ($rawText.Contains("'--proto-redir'"))) -Detail 'protocol pin missing in Invoke-CurlGetRaw'
    Assert-True -Name 'no certificate is created or imported, no Root/CA write' -Condition (-not ($bRaw -match 'Import-Certificate|New-SelfSignedCertificate|Cert:\\\\(LocalMachine|CurrentUser)\\\\(Root|CA|AuthRoot)')) -Detail 'the script writes a certificate store it should only read'
    Assert-True -Name 'the header states that re-signing reuses an existing certificate' -Condition (($bRaw -match 'never creates or imports') -and ($bRaw -match 'Root/CA/AuthRoot')) -Detail 'certificate behaviour is undocumented'


    # ── T17: GitHub API IP cache and DNS fallback wiring ─────────────
    Write-Host 'T17: GitHub API IP cache and DNS fallback are wired' -ForegroundColor Cyan
    Assert-True -Name 'working IP variable is initialized' -Condition ($bRaw -match 'if \(-not \(Test-Path variable:script:GitHubApiWorkingIp\)\)') -Detail 'working IP init missing'
    Assert-True -Name 'cached working IP is tried first via --resolve' -Condition ($bRaw.Contains('api.github.com:443:$($script:GitHubApiWorkingIp)')) -Detail 'cached IP resolve missing'
    Assert-True -Name 'foreach loop caches the first working IP on success' -Condition ($bRaw -match 'if \(\$lastCode -eq 0\) \{ \$script:GitHubApiWorkingIp = \$ip; return') -Detail 'IP cache on success missing'
    $cachedStart = $bRaw.IndexOf('if ($script:GitHubApiWorkingIp) {')
    $cachedEnd = $bRaw.IndexOf('if ($script:GitHubApiDirectOk -ne $false) {')
    $cachedBlock = if ($cachedStart -ge 0 -and $cachedEnd -gt $cachedStart) { $bRaw.Substring($cachedStart, $cachedEnd - $cachedStart) } else { '' }
    Assert-True -Name 'cached branch does not overwrite cache with undefined ip' -Condition (-not ($cachedBlock -match '\$script:GitHubApiWorkingIp = \$ip')) -Detail 'broken cache assignment remains'
    Assert-True -Name 'known GitHub IP list is present' -Condition ($bRaw -match "140\.82\.121\.6") -Detail 'known IP list missing'
    Assert-True -Name 'transport failure codes include 28 (timeout)' -Condition ($bRaw -match '@\(6, 7, 28, 35, 52, 55, 56\)') -Detail 'transport codes missing'

    # ── T18: version floor for Layero, GitFlic and GitLab ────────────
    Write-Host 'T18: GitFlic/GitLab mirrors must not install older releases' -ForegroundColor Cyan
    $mirrorFn = $ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Test-MirrorIsBehind'
    }, $true) | Select-Object -First 1
    if (-not $mirrorFn) { throw 'Test-MirrorIsBehind function not found in bootstrap-update.ps1' }
    . ([scriptblock]::Create($mirrorFn.Extent.Text))
    $latestFn = $ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-LatestGitHubTag'
    }, $true) | Select-Object -First 1
    if (-not $latestFn) { throw 'Get-LatestGitHubTag function not found in bootstrap-update.ps1' }
    $latestText = $latestFn.Extent.Text
    Assert-True -Name 'version floor asks only GitHub releases/latest' -Condition ($latestText -match 'releases/latest') -Detail 'GitHub release lookup missing'
    Assert-True -Name 'version floor has no CDN fallback' -Condition (-not ($latestText -match 'cdn\.jsdelivr')) -Detail 'CDN fallback still present in the version floor'
    Assert-True -Name 'older mirror tag is behind' -Condition (Test-MirrorIsBehind -MirrorTag 'v10.4.105' -LatestTag 'v10.4.106') -Detail 'older tag was not detected'
    Assert-True -Name 'equal tag is not behind' -Condition (-not (Test-MirrorIsBehind -MirrorTag 'v10.4.106' -LatestTag 'v10.4.106')) -Detail 'equal tag was treated as behind'
    Assert-True -Name 'newer mirror tag is not behind' -Condition (-not (Test-MirrorIsBehind -MirrorTag 'v10.4.107' -LatestTag 'v10.4.106')) -Detail 'newer tag was treated as behind'
    Assert-True -Name 'unknown mirror tag is not behind' -Condition (-not (Test-MirrorIsBehind -MirrorTag '' -LatestTag 'v10.4.106')) -Detail 'empty tag was treated as behind'
    Assert-True -Name 'unknown latest tag is not behind' -Condition (-not (Test-MirrorIsBehind -MirrorTag 'v10.4.106' -LatestTag '')) -Detail 'empty latest tag was treated as behind'
    Assert-True -Name 'GitFlic checks the version floor before install' -Condition ($bRaw -match 'Test-MirrorIsBehind -MirrorTag \$gitflicBundle\.Version -LatestTag \$latestTag') -Detail 'GitFlic freshness check missing'
    Assert-True -Name 'GitLab checks the version floor before install' -Condition ($bRaw -match 'Test-MirrorIsBehind -MirrorTag \$gitlabBundle\.Version -LatestTag \$latestTag') -Detail 'GitLab freshness check missing'
    Assert-True -Name 'Layero checks the version floor before install' -Condition ($bRaw -match 'Test-MirrorIsBehind -MirrorTag \$layeroBundle\.Version -LatestTag \$latestTag') -Detail 'Layero freshness check missing'
    Assert-True -Name 'unpkg checks the version floor before install' -Condition ($bRaw -match 'Test-MirrorIsBehind -MirrorTag \$unpkgBundle\.Version -LatestTag \$latestTag') -Detail 'unpkg freshness check missing'
    Assert-True -Name 'all mirrors fall back with the same refusal text' -Condition (([regex]::Matches($bRaw, 'Refusing to install an older version - using GitHub instead\.')).Count -eq 4) -Detail 'refusal text is missing from one mirror path'
    Assert-True -Name 'GitFlic clone has no stale proxy helper calls' -Condition (-not ($bRaw -match 'Get-GitProxyArgs|Get-GitProxyUrl|Get-CurlProxyArgs')) -Detail 'removed proxy helper is still called'

    # ── T19: Get-GitFlicUpdateBundle with a fake git ──────────────────
    # This catches missing helper functions in the real clone path, not only
    # stale names in the source text. The fake git creates the cloned layout
    # in the destination directory passed as the last argument.
    Write-Host 'T19: Get-GitFlicUpdateBundle runs with a fake git' -ForegroundColor Cyan
    $fakeGitDir = Join-Path $tmp 'fake-git'
    New-Item -ItemType Directory -Path $fakeGitDir -Force | Out-Null
    if ($IsWindows -or (-not (Test-Path variable:IsLinux))) {
        $fakeGit = Join-Path $fakeGitDir 'git.cmd'
        $fakeGitBody = @'
@echo off
setlocal
set "dest="
:loop
if "%~1"=="" goto done
set "dest=%~1"
shift
goto loop
:done
if "%dest%"=="" exit /b 2
if not exist "%dest%" mkdir "%dest%"
> "%dest%\.version" echo v1.2.3
> "%dest%\mumu-menu.ps1" echo $scriptVer = '1.2.3'
> "%dest%\git-args.txt" echo %*
exit /b 0
'@
    } else {
        $fakeGit = Join-Path $fakeGitDir 'git'
        $fakeGitBody = @'
#!/bin/sh
dest=""
for arg in "$@"; do dest="$arg"; done
if [ -z "$dest" ]; then exit 2; fi
mkdir -p "$dest"
printf 'v1.2.3\n' > "$dest/.version"
printf '\$scriptVer = '"'"'1.2.3'"'"'\n' > "$dest/mumu-menu.ps1"
printf '%s\n' "$*" > "$dest/git-args.txt"
exit 0
'@
    }
    [System.IO.File]::WriteAllText($fakeGit, $fakeGitBody, [System.Text.Encoding]::ASCII)
    if (-not ($IsWindows -or (-not (Test-Path variable:IsLinux)))) {
        # make executable on Unix
        & chmod +x $fakeGit
    }
    $gitFlicFn = $ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-GitFlicUpdateBundle'
    }, $true) | Select-Object -First 1
    Assert-True -Name 'Get-GitFlicUpdateBundle function found' -Condition ($null -ne $gitFlicFn) -Detail 'function missing in bootstrap-update.ps1'
    if ($gitFlicFn) {
        . ([scriptblock]::Create($gitFlicFn.Extent.Text))
        $script:FakeGitExe = $fakeGit
        function Find-GitExe { return $script:FakeGitExe }
        $bundle = $null
        try {
            $bundle = Get-GitFlicUpdateBundle -Files @('mumu-menu.ps1')
        } catch {
            Write-Host ("  fake-git run threw: " + $_.Exception.Message) -ForegroundColor Red
        }
        Assert-True -Name 'Get-GitFlicUpdateBundle succeeds with fake git' -Condition ($null -ne $bundle -and $bundle.Version -eq 'v1.2.3') -Detail 'clone path failed before or during the fake git call'
        $bundleDir = if ($bundle) { $bundle.Dir } else { '' }
        Assert-True -Name 'fake git was actually invoked' -Condition ($bundleDir -and (Test-Path -LiteralPath (Join-Path $bundleDir 'git-args.txt') -PathType Leaf)) -Detail 'fake git marker missing'
        if ($bundleDir -and (Test-Path -LiteralPath (Join-Path $bundleDir 'git-args.txt') -PathType Leaf)) {
            $gitArgs = Get-Content -LiteralPath (Join-Path $bundleDir 'git-args.txt') -Raw
            Assert-True -Name 'fake git got a GitFlic clone command' -Condition (($gitArgs -match 'clone') -and ($gitArgs -match 'gitflic\.ru')) -Detail "args: $gitArgs"
        }
        if ($bundleDir) { Remove-Item -LiteralPath $bundleDir -Recurse -Force -ErrorAction SilentlyContinue }
    }

    # ── T20: end-to-end bootstrap update against a local test release ──
    # Runs the real bootstrap-update.ps1 as a child process against a loopback
    # HTTP server that serves one release. Only the GitHub API base URL is
    # swapped in the temp copy; the update, backup, hash, .version, journal and
    # self-refresh code is the real script. Covers fresh install, repair of a
    # missing file, and rejection of a tampered file by SHA-256.
    Write-Host 'T20: bootstrap-update.ps1 full update against a local test release' -ForegroundColor Cyan
    $localReleaseServerScript = {
        param($listener, $fixtures, $tamperFile)
        try {
            while ($true) {
                $client = $listener.AcceptTcpClient()
                try {
                    $stream = $client.GetStream()
                    $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::ASCII, $false, 1024, $true)
                    $requestLine = $reader.ReadLine()
                    $accept = ''
                    while ($true) {
                        $line = $reader.ReadLine()
                        if (-not $line) { break }
                        if ($line -match '^Accept:\s*(.*)$') { $accept = $Matches[1].Trim() }
                    }
                    $status = '200 OK'
                    $ctype = 'application/json; charset=utf-8'
                    $body = '{}'
                    if ($requestLine -and $requestLine -match '^GET\s+(\S+)') {
                        $target = $Matches[1]
                        $path = ($target -split '\?')[0]
                        if ($path -eq '/rate_limit') {
                            $body = '{"rate":{"remaining":100}}'
                        } elseif ($path -eq '/repos/genrihx2/MuMuManager-CLI-Menu/releases/latest') {
                            $body = '{"tag_name":"v1.2.3","body":"local test release"}'
                        } elseif ($path -match '/git/ref/tags/') {
                            $body = '{"object":{"sha":"0123456789abcdef0123456789abcdef01234567","type":"commit"}}'
                        } elseif ($path -match '/contents/([^/]+)$') {
                            $name = [uri]::UnescapeDataString($Matches[1])
                            if ($fixtures.ContainsKey($name)) {
                                $body = [string]$fixtures[$name]
                                if ($tamperFile -and ($name -eq $tamperFile) -and ($accept -match 'vnd\.github\.v3\.raw')) {
                                    $body = "# tampered test content`n"
                                }
                                $ctype = 'application/octet-stream'
                            } else {
                                $status = '404 Not Found'
                                $body = '{"message":"Not Found"}'
                            }
                        } else {
                            $status = '404 Not Found'
                            $body = '{"message":"Not Found"}'
                        }
                    }
                    $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes($body)
                    $header = "HTTP/1.1 $status`r`nContent-Type: $ctype`r`nContent-Length: $($bodyBytes.Length)`r`nConnection: close`r`n`r`n"
                    $headerBytes = [System.Text.Encoding]::ASCII.GetBytes($header)
                    $stream.Write($headerBytes, 0, $headerBytes.Length)
                    if ($bodyBytes.Length -gt 0) { $stream.Write($bodyBytes, 0, $bodyBytes.Length) }
                    $stream.Flush()
                } finally {
                    $client.Close()
                }
            }
        } catch {
            Write-Verbose 'local release server stopped'
        }
    }
    function Start-LocalReleaseServer {
        param([hashtable]$Fixtures, [string]$TamperFile = '')
        $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
        $listener.Start()
        $port = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
        $shell = [System.Management.Automation.PowerShell]::Create()
        $null = $shell.AddScript($localReleaseServerScript).AddArgument($listener).AddArgument($Fixtures).AddArgument($TamperFile)
        $handle = $shell.BeginInvoke()
        return [pscustomobject]@{ Listener = $listener; Port = $port; Shell = $shell; Handle = $handle }
    }
    function Stop-LocalReleaseServer {
        param($Server)
        if (-not $Server) { return }
        try { $Server.Listener.Stop() } catch { Write-Verbose 'local release server already stopped' }
        try { $null = $Server.Handle.AsyncWaitHandle.WaitOne(5000) } catch { Write-Verbose 'local release server wait failed' }
        try { $Server.Shell.Dispose() } catch { Write-Verbose 'local release server already disposed' }
    }
    function New-LocalBootstrapCopy {
        param([string]$SourcePath, [int]$Port, [string]$DestPath)
        $text = [System.IO.File]::ReadAllText($SourcePath)
        $text = $text.Replace('https://api.github.com', "http://127.0.0.1:$Port") # DevSkim: ignore DS162092,DS137138 - loopback-only local release server in tests
        [System.IO.File]::WriteAllText($DestPath, $text, (New-Object System.Text.UTF8Encoding($true)))
    }

    $bootFileArrays = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.ArrayLiteralAst] }, $true) | Where-Object {
            ($_.Elements.Value -contains 'mumu-menu.ps1') -and ($_.Elements.Value -contains 'bootstrap-update.ps1')
        })
    $releaseFiles = if ($bootFileArrays.Count -gt 0) { @($bootFileArrays[0].Elements | ForEach-Object { [string]$_.Value }) } else { @() }
    Assert-True -Name 'release file list found for local test release' -Condition ($releaseFiles.Count -ge 2) -Detail 'no release file array found in bootstrap-update.ps1'
    if ($releaseFiles.Count -ge 2) {
        $releaseFixtures = @{}
        foreach ($f in $releaseFiles) {
            if ($f -eq 'mumu-menu.ps1') {
                $releaseFixtures[$f] = "# local test release`n`$scriptVer = '1.2.3'`n"
            } elseif ($f -eq 'bootstrap-update.ps1') {
                $releaseFixtures[$f] = "# local test release updater v1.2.3`n"
            } else {
                $releaseFixtures[$f] = "# local test release file $f v1.2.3`n"
            }
        }
        $engineExe = (Get-Process -Id $PID).Path
        if (-not $engineExe) { $engineExe = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh' } else { 'powershell.exe' } }

        # 1. Fresh install from the local release.
        $installDir = Join-Path $tmp 'e2e-install'
        New-Item -ItemType Directory -Path $installDir -Force | Out-Null
        $server = Start-LocalReleaseServer -Fixtures $releaseFixtures
        try {
            $patched = Join-Path $tmp 'bootstrap-e2e-install.ps1'
            New-LocalBootstrapCopy -SourcePath $bootstrap -Port $server.Port -DestPath $patched
            $out = & $engineExe -NoProfile -ExecutionPolicy Bypass -File $patched -TargetDir $installDir -NoAuth -Verify -Source github
            $code = $LASTEXITCODE
            $outText = (@($out) -join "`n")
            Assert-True -Name 'fresh install exits 0' -Condition ($code -eq 0) -Detail "exit code: $code"
            $missingAfterInstall = @($releaseFiles | Where-Object { -not (Test-Path -LiteralPath (Join-Path $installDir $_) -PathType Leaf) })
            Assert-True -Name 'fresh install wrote every release file' -Condition ($missingAfterInstall.Count -eq 0) -Detail ($missingAfterInstall -join ', ')
            $installedMenu = if (Test-Path -LiteralPath (Join-Path $installDir 'mumu-menu.ps1') -PathType Leaf) { [System.IO.File]::ReadAllText((Join-Path $installDir 'mumu-menu.ps1')) } else { '' }
            Assert-True -Name 'installed mumu-menu.ps1 matches the local release' -Condition ($installedMenu -match 'local test release') -Detail 'menu content missing'
            $installVersionPath = Join-Path $installDir '.version'
            $installedVersion = if (Test-Path -LiteralPath $installVersionPath -PathType Leaf) { (Get-Content -LiteralPath $installVersionPath -Raw).Trim() } else { '' }
            Assert-True -Name '.version is set to the local release tag' -Condition ($installedVersion -eq 'v1.2.3') -Detail "version: $installedVersion"
            $verBytes = if (Test-Path -LiteralPath $installVersionPath -PathType Leaf) { [System.IO.File]::ReadAllBytes($installVersionPath) } else { @() }
            $hasBom = ($verBytes.Length -ge 3 -and $verBytes[0] -eq 0xEF -and $verBytes[1] -eq 0xBB -and $verBytes[2] -eq 0xBF)
            Assert-True -Name '.version marker is written without a BOM' -Condition ($verBytes.Length -gt 0 -and -not $hasBom) -Detail 'missing marker or UTF-8 BOM found'
            $hashOkCount = ([regex]::Matches($outText, '\(hash OK\)')).Count
            Assert-True -Name 'SHA-256 verification passed for every downloaded file' -Condition ($hashOkCount -eq $releaseFiles.Count) -Detail "hash OK count $hashOkCount of $($releaseFiles.Count)"
            $installedUpdaterPath = Join-Path $installDir 'bootstrap-update.ps1'
            $installedUpdater = if (Test-Path -LiteralPath $installedUpdaterPath -PathType Leaf) { [System.IO.File]::ReadAllText($installedUpdaterPath) } else { '' }
            Assert-True -Name 'self-refresh applied the downloaded bootstrap-update.ps1' -Condition ($installedUpdater -match 'local test release updater v1\.2\.3') -Detail 'updater content was not replaced'
            Assert-True -Name 'self-refresh left no .new or .old file' -Condition ((-not (Test-Path -LiteralPath (Join-Path $installDir 'bootstrap-update.ps1.new'))) -and (-not (Test-Path -LiteralPath (Join-Path $installDir 'bootstrap-update.ps1.old')))) -Detail '.new or .old still exists'
            $jLines = @(Get-Content -LiteralPath (Join-Path $installDir 'update-journal.log') -Encoding UTF8 -ErrorAction SilentlyContinue)
            $okEvents = @($jLines | Where-Object { (($_ -split "`t")[2]) -eq 'update-ok' }).Count
            $refreshEvents = @($jLines | Where-Object { (($_ -split "`t")[2]) -eq 'updater-refresh' }).Count
            Assert-True -Name 'journal records update-ok and updater-refresh' -Condition (($okEvents -ge 1) -and ($refreshEvents -ge 1)) -Detail "update-ok=$okEvents updater-refresh=$refreshEvents"
        } finally {
            Stop-LocalReleaseServer -Server $server
        }

        # 2. Repair a missing file while .version already names the release.
        $repairMissing = if ($releaseFiles -contains 'mumu-token-manager.ps1') { 'mumu-token-manager.ps1' } else { $releaseFiles[-1] }
        Remove-Item -LiteralPath (Join-Path $installDir $repairMissing) -Force -ErrorAction SilentlyContinue
        [System.IO.File]::WriteAllText((Join-Path $installDir 'bootstrap-update.ps1'), "# old updater before repair`n", [System.Text.Encoding]::ASCII)
        $server = Start-LocalReleaseServer -Fixtures $releaseFixtures
        try {
            $patched = Join-Path $tmp 'bootstrap-e2e-repair.ps1'
            New-LocalBootstrapCopy -SourcePath $bootstrap -Port $server.Port -DestPath $patched
            $out = & $engineExe -NoProfile -ExecutionPolicy Bypass -File $patched -TargetDir $installDir -NoAuth -Verify -Source github
            $code = $LASTEXITCODE
            $outText = (@($out) -join "`n")
            Assert-True -Name 'repair run exits 0' -Condition ($code -eq 0) -Detail "exit code: $code"
            Assert-True -Name 'bootstrap detects the missing file and enters repair' -Condition (($outText -match '\(s\) are missing') -and ($outText -match 'Repairing: downloading the release file set')) -Detail 'repair wording missing from output'
            $restoredMissing = if (Test-Path -LiteralPath (Join-Path $installDir $repairMissing) -PathType Leaf) { [System.IO.File]::ReadAllText((Join-Path $installDir $repairMissing)) } else { '' }
            Assert-True -Name 'missing file was downloaded again' -Condition ($restoredMissing -eq [string]$releaseFixtures[$repairMissing]) -Detail "$repairMissing was not restored"
            $repairVersion = if (Test-Path -LiteralPath (Join-Path $installDir '.version') -PathType Leaf) { (Get-Content -LiteralPath (Join-Path $installDir '.version') -Raw).Trim() } else { '' }
            Assert-True -Name 'repair run keeps .version at the local release tag' -Condition ($repairVersion -eq 'v1.2.3') -Detail "version: $repairVersion"
            $repairedUpdater = if (Test-Path -LiteralPath (Join-Path $installDir 'bootstrap-update.ps1') -PathType Leaf) { [System.IO.File]::ReadAllText((Join-Path $installDir 'bootstrap-update.ps1')) } else { '' }
            Assert-True -Name 'repair run self-refreshes the updater' -Condition ($repairedUpdater -match 'local test release updater v1\.2\.3') -Detail 'updater was not refreshed during repair'
            Assert-True -Name 'repair run leaves no .new or .old updater file' -Condition ((-not (Test-Path -LiteralPath (Join-Path $installDir 'bootstrap-update.ps1.new'))) -and (-not (Test-Path -LiteralPath (Join-Path $installDir 'bootstrap-update.ps1.old')))) -Detail '.new or .old still exists'
        } finally {
            Stop-LocalReleaseServer -Server $server
        }

        # 3. A tampered download must fail SHA-256 verification, leave .version
        # absent and skip self-refresh (.new stays for the menu, not applied).
        $tamperFile = if ($releaseFiles -contains 'mumu-token-manager.ps1') { 'mumu-token-manager.ps1' } else { $releaseFiles[-1] }
        $tamperDir = Join-Path $tmp 'e2e-tamper'
        New-Item -ItemType Directory -Path $tamperDir -Force | Out-Null
        $server = Start-LocalReleaseServer -Fixtures $releaseFixtures -TamperFile $tamperFile
        try {
            $patched = Join-Path $tmp 'bootstrap-e2e-tamper.ps1'
            New-LocalBootstrapCopy -SourcePath $bootstrap -Port $server.Port -DestPath $patched
            $out = & $engineExe -NoProfile -ExecutionPolicy Bypass -File $patched -TargetDir $tamperDir -NoAuth -Verify -Source github
            $outText = (@($out) -join "`n")
            Assert-True -Name 'tampered download triggers a SHA-256 mismatch' -Condition ($outText -match 'HASH MISMATCH') -Detail 'no HASH MISMATCH in output'
            Assert-True -Name 'tampered release does not write .version' -Condition (-not (Test-Path -LiteralPath (Join-Path $tamperDir '.version'))) -Detail '.version exists after failed verification'
            $tamperJournal = @(Get-Content -LiteralPath (Join-Path $tamperDir 'update-journal.log') -Encoding UTF8 -ErrorAction SilentlyContinue)
            Assert-True -Name 'tampered release journals update-fail' -Condition (@($tamperJournal | Where-Object { (($_ -split "`t")[2]) -eq 'update-fail' }).Count -ge 1) -Detail 'no update-fail journal event'
            Assert-True -Name 'tampered release skips self-refresh and leaves .new pending' -Condition ((-not (Test-Path -LiteralPath (Join-Path $tamperDir 'bootstrap-update.ps1'))) -and (Test-Path -LiteralPath (Join-Path $tamperDir 'bootstrap-update.ps1.new') -PathType Leaf)) -Detail 'updater was applied or its .new is missing'
        } finally {
            Stop-LocalReleaseServer -Server $server
        }
    }

    $passCount = 0
    if ($script:failures -eq 0) { $passCount = 1 }
    Write-Host ''
    if ($script:failures -gt 0) {
        Write-Host "Regression tests FAILED ($script:failures failure(s))." -ForegroundColor Red
        exit 1
    }
    Write-Host 'All regression tests passed.' -ForegroundColor Green
    exit 0
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
