# Runner for the Pester unit tests (issue #20) - works on Windows PowerShell
# 5.1 and PowerShell 7+ (pwsh). Installs Pester 5.x to a user scope only if no
# suitable version exists - non-interactively (the stock PS 5.1 NuGet-provider
# prompt would hang unattended runs).
#
#   powershell -ExecutionPolicy Bypass -File tests/run-pester.ps1
#   pwsh -NoProfile -ExecutionPolicy Bypass -File tests/run-pester.ps1
#   The runner also sets the process-scope policy to Bypass itself, so a plain
#   'pwsh -NoProfile -File tests/run-pester.ps1' matches the CI result on a
#   RemoteSigned machine without changing the machine policy.
#   deployed layout (CI): tests/test-deployed-layout.ps1 - wraps this runner
#   with -ExcludeTag RepoFiles inside a copy holding only deployed files
#
# The CI matrix (.github/workflows/tests.yml + .github/actions/pester-unit)
# calls this same runner with -PesterVersion / -ModuleDir so the suite is
# proven on the exact Pester the repo documents, on BOTH engines, plus one
# unpinned canary leg that tracks whatever the runner image ships next.

param(
    # Exact Pester version to require (e.g. '5.7.1'). Empty = any 5.x+,
    # the historical developer behavior.
    [string]$PesterVersion = '',
    # Private module directory that already holds the pinned Pester
    # (prepared by the CI action or a local Save-Module). Prepended to
    # PSModulePath so the preinstalled Pester can never win resolution.
    [string]$ModuleDir = '',
    # Pester -ExcludeTag value (string array). The deployed-layout runner
    # (tests/test-deployed-layout.ps1) passes 'RepoFiles' so the suite can
    # run inside an installed fixture that carries no repo-only docs.
    [string[]]$ExcludeTag = @(),
    # Wildcard match against a test's full name (Describe > Context > It).
    # Empty = run everything. A filter that matches nothing is an error
    # instead of a silent no-op, so a typo cannot pass for a green run.
    [string]$Filter = '',
    # Sharding: run only one slice of the suite. ShardIndex is 1-based and
    # ShardCount is the number of slices. Both 0 = disabled (default, run
    # everything). Set both together. A shard unit is one top-level Describe
    # block, so the 514-test mumu-menu.Tests.ps1 is split too - not just the
    # file list. See tests/run-pester-sharded.ps1 for a local all-shards run.
    [int]$ShardIndex = 0,
    [int]$ShardCount = 0
)

$ErrorActionPreference = 'Stop'

# CI starts this runner with -ExecutionPolicy Bypass. On a default Windows box,
# where the machine policy blocks unsigned scripts, the tests that call
# Watch-MumuConnections.ps1 and
# Test-MumuTunnelAB.ps1 with '&' fail with PSSecurityException, because those
# repo scripts are unsigned - so a local run went red where CI was green. Set
# the policy for THIS process only: no admin rights, and the machine/user policy
# stays exactly as the user set it. '&' runs the script in this same process, so
# the setting reaches every script the suite calls.
$effectivePolicy = Get-ExecutionPolicy
if ($effectivePolicy -ne 'Bypass' -and $effectivePolicy -ne 'Unrestricted') {
    try {
        Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force -ErrorAction Stop # DevSkim: ignore DS113853 - process scope only, no policy on the machine is changed
        Write-Host "Execution policy for this run: Bypass (was $effectivePolicy). The machine policy is unchanged."
    } catch {
        # A Group Policy can forbid even the process scope. Do not stop the run:
        # only the tests that call repo scripts fail, and the warning says how.
        Write-Warning ("Could not set the process-scope execution policy: $($_.Exception.Message) " +
            "Tests that call repo scripts may fail with PSSecurityException while the policy is $effectivePolicy. " +
            'Rerun with: pwsh -NoProfile -ExecutionPolicy Bypass -File tests/run-pester.ps1')
    }
}

if ($ModuleDir) { $env:PSModulePath = "$ModuleDir;$env:PSModulePath" }

$versionOk = { param($v) ($v.Major -ge 5) -and (-not $PesterVersion -or $v -eq [version]$PesterVersion) }
$pester = Get-Module -ListAvailable Pester | Where-Object { & $versionOk $_.Version } | Select-Object -First 1
if (-not $pester) {
    $want = if ($PesterVersion) { "Pester $PesterVersion" } else { 'Pester 5.x' }
    Write-Host "$want not found - installing to a private directory (non-interactive)..."
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 # DevSkim: ignore DS440020,DS440001 - Windows PowerShell 5.1 test runner needs the explicit TLS 1.2 opt-in
    } catch {
        # Best-effort hardening only: pwsh 7 negotiates TLS 1.2+ by default
        # and may not expose ServicePointManager at all - never fatal here.
        Write-Debug "TLS 1.2 hardening not applied: $($_.Exception.Message)" # DevSkim: ignore DS440001 - prose mention, not a protocol setting
    }
    if (-not $ModuleDir) {
        $ModuleDir = Join-Path ([IO.Path]::GetTempPath()) 'pester-runner'
        # The default directory must be on PSModulePath too, or the module is
        # installed and then never discovered by the Get-Module call below -
        # which reported "installation failed" for a perfectly good install.
        $env:PSModulePath = "$ModuleDir;$env:PSModulePath"
    }
    New-Item -ItemType Directory -Path $ModuleDir -Force | Out-Null
    if ($PSVersionTable.PSEdition -eq 'Core') {
        # PowerShell 7+ ships PowerShellGet 2.x / PSResourceGet - no NuGet
        # provider bootstrap needed, and the gallery must be trusted or
        # Install-Module prompts (which would hang unattended runs).
        # The PSResourceGet store may not exist on a fresh profile - create
        # the directory and an empty store file (the cmdlets don't self-init).
        $storeDir = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'PSResourceGet'
        if (-not (Test-Path -LiteralPath $storeDir -PathType Container)) {
            New-Item -ItemType Directory -Path $storeDir -Force | Out-Null
        }
        $storeFile = Join-Path $storeDir 'PSResourceRepository.xml'
        if (-not (Test-Path -LiteralPath $storeFile -PathType Leaf)) {
            Set-Content -LiteralPath $storeFile -Value '<?xml version="1.0" encoding="utf-8"?><configuration><RepositoryStore /></configuration>' -Encoding UTF8
        }
        # PSGallery may already be registered (most pwsh installs pre-register
        # it); 'already exists' is the desired end state, not a failure. A
        # terminating register error surfaces only when the store file the
        # cmdlets would use is genuinely unusable.
        $already = Get-PSResourceRepository -Name PSGallery -ErrorAction SilentlyContinue
        if ($already) {
            Write-Debug "PSGallery already registered: $($already.Uri)"
        } else {
            Register-PSResourceRepository -PSGallery -Trusted -ErrorAction Stop
        }
        # Save-PSResource -Path refuses a nonexistent directory.
        New-Item -ItemType Directory -Path $ModuleDir -Force | Out-Null
        if ($PesterVersion) {
            # -SkipModuleManifestValidate exists in PSResourceGet 1.x but was
            # removed in 2.x. Probing the parameter table is not reliable: it
            # reports the parameter on cmdlets whose binder then rejects it
            # ("A parameter cannot be found..."), so the pinned save failed on
            # a clean profile. Ask the binder instead and retry without it.
            try {
                Save-PSResource -Name Pester -Version $PesterVersion -Path $ModuleDir -TrustRepository -SkipModuleManifestValidate -ErrorAction Stop
            } catch [System.Management.Automation.ParameterBindingException] {
                Save-PSResource -Name Pester -Version $PesterVersion -Path $ModuleDir -TrustRepository -ErrorAction Stop
            }
        } else {
            Install-Module Pester -MinimumVersion 5.0 -Scope CurrentUser -Force -SkipPublisherCheck -AllowClobber
        }
    } else {
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope CurrentUser | Out-Null
        Set-PSRepository -Name PSGallery -InstallationPolicy Trusted -ErrorAction SilentlyContinue
        if ($PesterVersion) {
            Save-Module -Name Pester -RequiredVersion $PesterVersion -Path $ModuleDir -Force
        } else {
            Install-Module Pester -MinimumVersion 5.0 -Scope CurrentUser -Force -SkipPublisherCheck -AllowClobber
        }
    }
    $pester = Get-Module -ListAvailable Pester | Where-Object { & $versionOk $_.Version } | Select-Object -First 1
    if (-not $pester) { throw "Pester installation failed (wanted: $(if ($PesterVersion) { $PesterVersion } else { '5.x or newer' }))" }
}
Import-Module Pester -MinimumVersion 5.0 -DisableNameChecking

$loaded = (Get-Module Pester).Version
if ($PesterVersion -and $loaded -ne [version]$PesterVersion) {
    throw "Pester pin failed: loaded $loaded, wanted $PesterVersion (PSModulePath order or stale module?)"
}
Write-Host "Pester $loaded on PowerShell $($PSVersionTable.PSVersion) ($($PSVersionTable.PSEdition))"

$config = New-PesterConfiguration
# Every Pester file in tests/ goes in this list. A new file is added here, not
# matched by a wildcard, so a scratch file can never join the suite by accident.
$testFiles = @(
    (Join-Path $PSScriptRoot 'mumu-menu.Tests.ps1'),
    (Join-Path $PSScriptRoot 'test-mumu-ui-async.ps1'),
    (Join-Path $PSScriptRoot 'test-mumu-ui-broken-instances.ps1'),
    (Join-Path $PSScriptRoot 'test-mumu-ui-repair.ps1'),
    (Join-Path $PSScriptRoot 'test-mumu-ui-invoke-mgr.ps1'),
    (Join-Path $PSScriptRoot 'test-mumu-ui-apps-load-read.ps1'),
    (Join-Path $PSScriptRoot 'test-mumu-ui-update-source.ps1'),
    (Join-Path $PSScriptRoot 'test-mumu-ui-settings.ps1'),
    (Join-Path $PSScriptRoot 'test-mumu-ui-control-vars.ps1'),
    (Join-Path $PSScriptRoot 'test-mumu-ui-settings-render.ps1'),
    (Join-Path $PSScriptRoot 'test-mumu-ui-localization.ps1'),
    (Join-Path $PSScriptRoot 'test-menu-language.ps1'),
    (Join-Path $PSScriptRoot 'test-mumu-ui-network.ps1'),
    (Join-Path $PSScriptRoot 'test-mumu-ui-hosts-diagnostic.ps1'),
    (Join-Path $PSScriptRoot 'test-mumu-ui-oneshot.ps1'),
    (Join-Path $PSScriptRoot 'test-mumu-ui-settings-persistence.ps1'),
    (Join-Path $PSScriptRoot 'test-verify-network-bridge-ui.ps1'),
    (Join-Path $PSScriptRoot 'test-gitlab-update-source.ps1'),
    (Join-Path $PSScriptRoot 'test-mumu-ui-gitlab.ps1'),
    (Join-Path $PSScriptRoot 'test-gitlab-repo-download.ps1'),
    (Join-Path $PSScriptRoot 'test-layero-update-source.ps1'),
    (Join-Path $PSScriptRoot 'test-unpkg-update-source.ps1')
)
$config.Run.Path = $testFiles

if (($ShardIndex -gt 0) -xor ($ShardCount -gt 0)) {
    throw 'Sharding needs both -ShardIndex and -ShardCount (or neither).'
}
if ($ShardCount -gt 0 -and ($ShardIndex -lt 1 -or $ShardIndex -gt $ShardCount)) {
    throw "-ShardIndex must be between 1 and -ShardCount ($ShardCount), got $ShardIndex."
}
if ($ShardCount -gt 0 -and $Filter) {
    throw 'Use either -Filter or -ShardIndex/-ShardCount, not both.'
}

# A shard unit is one top-level Describe block. On files where a Describe is
# indented it stays part of the outer unit. Round-robin assignment keeps the
# shards close in size without parsing the block bodies.
if ($ShardCount -gt 0) {
    $units = @()
    foreach ($file in $testFiles) {
        $text = Get-Content -LiteralPath $file -Raw
        # (?im): case-insensitive - Pester accepts 'describe' as well as
        # 'Describe', and a lowercase block missed by this parser was silently
        # run in NO shard (4 tests fell through in the first version).
        $names = @([regex]::Matches($text, '(?im)^Describe\s+[''"]([^''"]+)[''"]') | ForEach-Object { $_.Groups[1].Value })
        if ($names.Count -eq 0) {
            $units += [pscustomobject]@{ File = $file; Name = $null }
        } else {
            foreach ($n in $names) { $units += [pscustomobject]@{ File = $file; Name = $n } }
        }
    }
    $shardFullNames = @()
    for ($i = 0; $i -lt $units.Count; $i++) {
        if (($i % $ShardCount) -ne ($ShardIndex - 1)) { continue }
        $u = $units[$i]
        if ($null -ne $u.Name) {
            # Escape PowerShell wildcard characters, then anchor at the start of
            # the expanded path (Describe.It or Describe.Context.It) so a
            # Describe whose name is a prefix of another cannot leak across.
            $escaped = [System.Management.Automation.WildcardPattern]::Escape($u.Name)
            $shardFullNames += ($escaped + '.*')
        }
    }
    if ($shardFullNames.Count -eq 0) {
        throw "Shard $ShardIndex/$ShardCount contains no Describe blocks."
    }
    $config.Filter.FullName = $shardFullNames
    Write-Host "Shard ${ShardIndex}/${ShardCount}: $($shardFullNames.Count) Describe block(s)"
}
$config.Run.PassThru = $true
# Exit only after the -Filter checks below: Run.Exit = $true would end the
# process inside Invoke-Pester, so a filter matching nothing would never be
# reported as an error.
$config.Run.Exit = $false
$config.Output.Verbosity = 'Detailed'
if ($ExcludeTag.Count -gt 0) { $config.Filter.ExcludeTag = $ExcludeTag }
if ($Filter) {
    if (-not $config.Filter.PSObject.Properties['FullName']) {
        throw "Pester $loaded has no Filter.FullName - cannot honor -Filter '$Filter' (needs Pester 5.2+)."
    }
    $config.Filter.FullName = $Filter
}

$result = Invoke-Pester -Configuration $config

# $result.Tests lists every discovered test (Result 'NotRun' for the ones the
# filter excluded), and TotalCount counts them all, so neither can tell a
# matched run from a filter that selected nothing - only the Executed flag can.
$executed = if ($result) { @($result.Tests | Where-Object { $_.Executed }).Count } else { 0 }
if ($Filter -and $executed -eq 0) {
    throw ("-Filter '$Filter' matched no tests. Full-name matching uses wildcards (-like), " +
        "so escape [ and ] : -Filter '*``[RepoFiles``]*' instead of -Filter '[RepoFiles]'")
}
if ($ShardCount -gt 0 -and $executed -eq 0) {
    throw "Shard $ShardIndex/$ShardCount matched no tests - check the Describe parser."
}

# GitHub Actions shows only the failed test NAME on the run page, and the reason
# lives in the job log, which needs a token to download. Emit each failure's
# message as a workflow annotation when running inside Actions, so the reason is
# visible on the run page (and readable by tooling) without the log.
if ($env:GITHUB_ACTIONS -eq 'true' -and $result -and $result.FailedCount -gt 0) {
    foreach ($failed in @($result.Tests | Where-Object { $_.Result -eq 'Failed' })) {
        $name = if ($failed.ExpandedPath) { $failed.ExpandedPath } else { $failed.Name }
        $reason = ''
        if ($failed.ErrorRecord) {
            $reason = ($failed.ErrorRecord | Out-String).Trim()
        } elseif ($failed.Result) {
            $reason = [string]$failed.Result
        }
        # One annotation line per failure: fold the newlines and cap the length.
        $reason = ($reason -replace "`r`n", ' | ' -replace "`n", ' | ' -replace '::', ':')
        if ($reason.Length -gt 900) { $reason = $reason.Substring(0, 900) + ' ...' }
        Write-Host "::error title=Pester failure::${name} :: ${reason}"
    }
}

if ($result -and $result.FailedCount -gt 0) { exit 1 }
exit 0
