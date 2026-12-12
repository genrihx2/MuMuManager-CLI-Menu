<#
.SYNOPSIS
  Depot (depot.dev) token storage with DPAPI encryption (CurrentUser scope).

  Mirrors the repo's existing token managers (archil-token.ps1, the GitHub
  token in mumu-menu.ps1):
    - plaintext never written to disk (only the DPAPI blob)
    - the token is read back only when the caller asks, never printed
    - plaintext lives only in memory for the duration of the operation

  Intended use:
    - store a Depot organization / project / pull token so the Depot CLI and
      scripts can authenticate without a plaintext value in a shell profile
      or .env file
    - the caller exports it to DEPOT_TOKEN when needed; this module never sets
      a process-wide environment variable by itself

  Depot token types (https://depot.dev/docs/cli/authentication):
    - org-token     organization token (ORG settings > API Tokens); full API
                    and Depot CI access - the value DEPOT_TOKEN usually holds
    - project-token project-scoped token for container builds / registry
    - pull-token    read-only registry pull token

  Short-lived OIDC tokens (depot_oidc_...) are not persisted here - they
  expire after minutes and belong to a running job, not a token store.

  Windows only: DPAPI CurrentUser is part of Windows. The store does not
  move between machines or users.
#>
# Tighten the session only when this file is RUN directly, not when it is
# dot-sourced. Dot-sourcing runs in the caller's scope, so an unconditional
# Set-StrictMode / $ErrorActionPreference would change the whole interactive
# session and make unrelated commands fail ("ничего не работает" after a
# plain  . .\depot-token.ps1 ). $MyInvocation.InvocationName is '.' when the
# file is dot-sourced.
if ($MyInvocation.InvocationName -ne '.') {
    Set-StrictMode -Version Latest
    $ErrorActionPreference = 'Stop'
}

# ---- paths (next to the script, like archil-token.ps1) ----
# Use $PSScriptRoot (this file's own directory). Do NOT use
# Split-Path -LiteralPath -Parent: that call fails here with
# AmbiguousParameterSet, and falling back to the current directory made the
# store depend on where the user ran the command, so a token saved from one
# folder was "not found" from another. $PSScriptRoot is empty only when the
# text is piped/eval'd with no file, where the current directory is the only
# sane fallback.
$ScriptDir = $PSScriptRoot
if ([string]::IsNullOrEmpty($ScriptDir)) { $ScriptDir = (Get-Location).Path }
$TokenDir = [System.IO.Path]::Combine($ScriptDir, '.depot-tokens')
$StoreFile = [System.IO.Path]::Combine($TokenDir, 'tokens.dpapi')

# ---- DPAPI helpers (CurrentUser scope; follows the repo's existing choice) ----
$null = [Reflection.Assembly]::LoadWithPartialName('System.Security')

function ConvertTo-Bytes {
    param([string]$Text, [System.Text.Encoding]$Encoding = [System.Text.Encoding]::UTF8)
    return $Encoding.GetBytes($Text)
}

function ConvertFrom-Bytes {
    param([byte[]]$Data, [System.Text.Encoding]$Encoding = [System.Text.Encoding]::UTF8)
    return $Encoding.GetString($Data)
}

function Protect-Bytes {
    param([byte[]]$Data)
    # Signature is Protect(Byte[] userData, Byte[] optionalEntropy,
    # DataProtectionScope scope). There is no string-description overload on this
    # CLR, so pass $null entropy.
    return [System.Security.Cryptography.ProtectedData]::Protect(
        $Data,
        $null,
        [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
}

function Unprotect-Bytes {
    param([byte[]]$Data)
    try {
        return [System.Security.Cryptography.ProtectedData]::Unprotect(
            $Data,
            $null,
            [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
    } catch {
        throw "Cannot decrypt the Depot token store. This is a CurrentUser DPAPI blob "
            + "and is not portable between machines/users. Re-create the token with "
            + "[O]/[P]/[L] from the menu instead of trying to read this file by hand."
    }
}

# ---- token store (one DPAPI blob per token type) ----

# Metadata token map (type -> { label, hint }). Only the label is stored inside
# the protected blob; the hint is display-only and never persisted.
$TokenMetadata = @{
    'org-token'     = @{
        Label = 'Depot organization token'
        Hint  = 'Organization Settings > API Tokens. This is the value DEPOT_TOKEN holds.'
    }
    'project-token' = @{
        Label = 'Depot project token'
        Hint  = 'Project-scoped token for container builds / registry pushes.'
    }
    'pull-token'    = @{
        Label = 'Depot pull token'
        Hint  = 'Read-only registry pull token.'
    }
}

function Save-TokenStore {
    param(
        [hashtable]$TokensByKey,
        [string]$Path = $StoreFile
    )
    # rebuild a stable, sortable JSON blob from the metadata + encrypted payloads
    $out = @{}
    foreach ($k in $TokensByKey.Keys | Sort-Object) {
        $out[$k] = @{
            Label  = $TokenMetadata[$k].Label
            Cipher = [System.Convert]::ToBase64String($TokensByKey[$k].Cipher)
        }
    }
    $json = ConvertTo-Json -InputObject $out -Depth 6 -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $protected = Protect-Bytes -Data $bytes
    $dir = [System.IO.Path]::GetDirectoryName($Path)
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllBytes($Path, $protected)
}

function Load-TokenStore {
    param([string]$Path = $StoreFile)
    if (-not (Test-Path $Path)) {
        return @{}
    }
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $plain = Unprotect-Bytes -Data $bytes
    $json = [System.Text.Encoding]::UTF8.GetString($plain)
    $decoded = ConvertFrom-Json -InputObject $json
    $out = @{}
    foreach ($k in $decoded.PSObject.Properties.Name) {
        $meta = $TokenMetadata[$k]
        if ($null -eq $meta) { continue }
        $out[$k] = @{
            Label  = $meta.Label
            Cipher = [System.Convert]::FromBase64String($decoded.($k).Cipher)
        }
    }
    return $out
}

# ---- public commands ----

function Store-DepotToken {
    <#
    .SYNOPSIS
        Store a Depot token (org/project/pull) encrypted under DPAPI.
    .DESCRIPTION
        Prompts for the token value once. The plaintext is encrypted immediately
        and only the DPAPI blob is written to disk.
    .EXAMPLE
        Store-DepotToken -Type org-token
        Store-DepotToken -Type project-token -Force
    #>
    param(
        [ValidateSet('org-token', 'project-token', 'pull-token')]
        [Parameter(Position = 0, Mandatory = $true)]
        [string]$Type,

        [switch]$Force
    )

    $existing = (Load-TokenStore)[$Type]
    if ($null -ne $existing -and -not $Force) {
        Write-Host "A $($TokenMetadata[$Type].Label) is already stored."
        Write-Host "Run with -Force to overwrite it."
        return
    }

    Write-Host "Storing $($TokenMetadata[$Type].Label)."
    Write-Host "  Hint: $($TokenMetadata[$Type].Hint)"
    $label = $TokenMetadata[$Type].Label

    # Read value once; plaintext exists only in memory for this duration.
    $value = Read-Host "Paste the $label (it will be encrypted immediately)"

    if ([string]::IsNullOrWhiteSpace($value)) {
        Write-Host "Empty input. Nothing stored."
        return
    }

    $bytes = ConvertTo-Bytes -Text $value
    $cipher = Protect-Bytes -Data $bytes

    $store = Load-TokenStore
    $store[$Type] = @{
        Label  = $TokenMetadata[$Type].Label
        Cipher = $cipher
    }
    Save-TokenStore -TokensByKey $store

    # Never print the value or the ciphertext.
    Write-Host "Stored $($TokenMetadata[$Type].Label) encrypted under DPAPI (CurrentUser)."
}

function Get-DepotToken {
    <#
    .SYNOPSIS
        Decrypt and return the stored Depot token (plaintext in memory only).
    .DESCRIPTION
        Returns the plaintext token to the caller. Never write it back to disk
        and never print it by default.
    .EXAMPLE
        $env:DEPOT_TOKEN = Get-DepotToken -Type org-token
    #>
    param(
        [ValidateSet('org-token', 'project-token', 'pull-token')]
        [Parameter(Mandatory = $true)]
        [string]$Type
    )

    $store = Load-TokenStore
    $entry = $store[$Type]
    if ($null -eq $entry) {
        Write-Warning "No stored $($TokenMetadata[$Type].Label)."
        return $null
    }
    try {
        $bytes = Unprotect-Bytes -Data $entry.Cipher
        return ConvertFrom-Bytes -Data $bytes
    } catch {
        Write-Error "Decryption failed for the stored $($TokenMetadata[$Type].Label): $_"
        return $null
    }
}

function Test-DepotToken {
    <#
    .SYNOPSIS
        Return $true if a given Depot token type is stored (encrypted) on disk.
    .EXAMPLE
        if (Test-DepotToken -Type org-token) { ... }
    #>
    param(
        [ValidateSet('org-token', 'project-token', 'pull-token')]
        [Parameter(Mandatory = $true)]
        [string]$Type
    )
    $null -ne (Load-TokenStore)[$Type]
}

function Remove-DepotToken {
    <#
    .SYNOPSIS
        Remove a stored Depot token (the DPAPI blob is deleted).
    .EXAMPLE
        Remove-DepotToken -Type org-token
    #>
    param(
        [ValidateSet('org-token', 'project-token', 'pull-token')]
        [Parameter(Position = 0, Mandatory = $true)]
        [string]$Type
    )
    $store = Load-TokenStore
    if ($null -eq $store -or $null -eq $store[$Type]) {
        Write-Host "No stored $($TokenMetadata[$Type].Label) to remove."
        return
    }
    $store.Remove($Type)
    $remaining = if ($null -ne $store) { $store.Count } else { 0 }
    if ($remaining -gt 0) {
        Save-TokenStore -TokensByKey $store
    } else {
        # clean store file when nothing remains
        if (Test-Path $StoreFile) { Remove-Item -LiteralPath $StoreFile -Force }
        $dir = [System.IO.Path]::GetDirectoryName($StoreFile)
        $children = if ($dir -and (Test-Path $dir)) { Get-ChildItem $dir -ErrorAction SilentlyContinue } else { $null }
        if ($null -ne $children -and $children.Count -eq 0) {
            Remove-Item -LiteralPath $dir -Force
        }
    }
    Write-Host "Removed $($TokenMetadata[$Type].Label) from the encrypted store."
}

function Show-DepotTokens {
    <#
    .SYNOPSIS
        List which Depot token types are stored, without revealing any value.
    #>
    $store = Load-TokenStore
    if ($store.Count -eq 0) {
        Write-Host "No Depot tokens stored."
        return
    }
    foreach ($k in $store.Keys | Sort-Object) {
        Write-Host "  [$k] $($store[$k].Label) (encrypted)"
    }
}

# ---- public API ----
# Export-ModuleMember is only meaningful inside a real module. When the file is
# dot-sourced as a script (the common interactive/test usage here), functions are
# already in scope and this call would throw - so run it as a no-op best effort.
try { Export-ModuleMember -Function Store-DepotToken, Get-DepotToken, Test-DepotToken, Remove-DepotToken, Show-DepotTokens -ErrorAction Stop } catch { Write-Debug 'swallowed - fallback to default' }

# ---- interactive menu (opt-in; run as:  & { Show-DepotTokenMenu } ) ----
function Show-DepotTokenMenu {
    <#
    .SYNOPSIS
        Interactive menu for storing / reading / removing / showing Depot tokens (DPAPI).
    .DESCRIPTION
        Console menu, repo-style: letter shortcuts, [0] Exit.
        Never prints a token value; reading a token returns the plaintext to the
        caller (so the caller can feed it to the Depot CLI as DEPOT_TOKEN).
        Run via:  & { Show-DepotTokenMenu }
    .EXAMPLE
        & { Show-DepotTokenMenu }
    #>
    Write-Host ""
    Write-Host "======================================" -ForegroundColor Cyan
    Write-Host "    Depot Token Manager (DPAPI)" -ForegroundColor Cyan
    Write-Host "======================================" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "Stored tokens are encrypted under DPAPI (CurrentUser)."
    Write-Host "Plaintext lives in memory only, briefly, when read."
    Write-Host ""
    $store = Load-TokenStore
    if ($store.Count -eq 0) {
        Write-Host "No tokens stored."
    } else {
        foreach ($k in $store.Keys | Sort-Object) {
            Write-Host "  [$($k.ToUpper())] $($store[$k].Label) (encrypted)"
        }
    }
    Write-Host ""
    Write-Host "  [O] Store  organization token (the value DEPOT_TOKEN holds)"
    Write-Host "  [P] Store  project token"
    Write-Host "  [L] Store  pull token"
    Write-Host "  [R] Read   organization token (returns plaintext to caller)"
    Write-Host "  [T] Test   token (is an organization token stored?)"
    Write-Host "  [D] Delete organization token"
    Write-Host "  [S] Show   tokens (show what is stored, no values)"
    Write-Host "  [0] Exit"
    Write-Host ""
    $choice = (Read-Host "Choice").Trim().ToLowerInvariant()
    switch ($choice) {
        { $_ -eq 'o' -or $_ -eq 'org' } {
            Store-DepotToken -Type org-token
        }
        { $_ -eq 'p' -or $_ -eq 'project' } {
            Store-DepotToken -Type project-token
        }
        { $_ -eq 'l' -or $_ -eq 'pull' } {
            Store-DepotToken -Type pull-token
        }
        { $_ -eq 'r' -or $_ -eq 'read' } {
            $k = Get-DepotToken -Type org-token
            if ($k) {
                Write-Host ""
                Write-Host "Organization token read into memory (do not paste it anywhere else)."
                # The plaintext now lives in $k only; do NOT write it out.
                # To use it:  $env:DEPOT_TOKEN = Get-DepotToken -Type org-token
            }
        }
        { $_ -eq 't' -or $_ -eq 'test' } {
            if (Test-DepotToken -Type org-token) {
                Write-Host "An organization token is stored (encrypted)."
            } else {
                Write-Host "No organization token stored."
            }
        }
        { $_ -eq 'd' -or $_ -eq 'delete' -or $_ -eq 'rm' } {
            Remove-DepotToken -Type org-token
        }
        { $_ -eq 's' -or $_ -eq 'show' -or $_ -eq 'list' } {
            Show-DepotTokens
        }
        { $_ -eq '0' -or $_ -eq 'exit' -or $_ -eq 'q' -or $_ -eq 'quit' } {
            Write-Host "Bye."
            return
        }
        default {
            Write-Host "Unknown choice '$choice'."
        }
    }
    Write-Host ""
    $again = (Read-Host "Another operation? (y/n)").Trim().ToLowerInvariant()
    if ($again -eq 'y') {
        Show-DepotTokenMenu
    }
}

# ---- self-test (opt-in; run only when explicitly called, never on import) ----
function Test-DepotTokenModule {
    # Use an isolated temp store so a real store is never touched.
    $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("depot-token-selftest-" + [Guid]::NewGuid().ToString('N'))
    $tmpFile = Join-Path $tmpDir 'tokens.dpapi'
    try {
        # 1) DPAPI round-trip on a throwaway value
        $plain = [System.Text.Encoding]::UTF8.GetBytes('self-test-depot-token-9f3a')
        $enc = Protect-Bytes -Data $plain
        $dec = Unprotect-Bytes -Data $enc
        $rt = [System.Text.Encoding]::UTF8.GetString($dec)
        if ($rt -ne 'self-test-depot-token-9f3a') { return $false, "DPAPI round-trip failed" }

        # 2) store / load round-trip for org-token against the temp store
        $store = @{
            'org-token' = @{ Label = $TokenMetadata['org-token'].Label; Cipher = Protect-Bytes -Data $plain }
        }
        Save-TokenStore -TokensByKey $store -Path $tmpFile
        $loaded = (Load-TokenStore -Path $tmpFile)['org-token']
        if ($null -eq $loaded) { return $false, "store/load failed" }
        $back = ConvertFrom-Bytes -Data (Unprotect-Bytes -Data $loaded.Cipher)
        if ($back -ne 'self-test-depot-token-9f3a') { return $false, "store/load value mismatch" }
        return $true, "module self-test OK"
    } finally {
        if (Test-Path $tmpDir) { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
