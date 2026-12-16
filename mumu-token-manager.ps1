#requires -Version 5.1
<#
.SYNOPSIS
    MuMu Manager - Token Manager (WPF window).

.DESCRIPTION
    Stores and removes tokens used by MuMu Manager: GitHub, GitLab, Depot
    (org/project/pull) and Archil (api-key/mount-token). Tokens use the same
    DPAPI stores as mumu-menu.ps1, so values are shared between this window
    and the console menu. Plaintext is never written to disk.

.EXAMPLE
    pwsh -NoProfile -STA -File mumu-token-manager.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework

$script:BaseDir = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$script:GitHubTokenFile = Join-Path $script:BaseDir '.github-token.dpapi'
$script:GitLabStorePath = Join-Path $script:BaseDir '.gitlab-tokens\tokens.dpapi'
$script:DepotStorePath = Join-Path $script:BaseDir '.depot-tokens\tokens.dpapi'
$script:ArchilStorePath = Join-Path $script:BaseDir '.archil-tokens\tokens.dpapi'

function Protect-Bytes {
    param([byte[]]$Data)
    $null = [Reflection.Assembly]::LoadWithPartialName('System.Security')
    return [System.Security.Cryptography.ProtectedData]::Protect($Data, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
}
function Unprotect-Bytes {
    param([byte[]]$Data)
    $null = [Reflection.Assembly]::LoadWithPartialName('System.Security')
    try {
        return [System.Security.Cryptography.ProtectedData]::Unprotect($Data, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
    } catch {
        throw "Cannot decrypt token store (CurrentUser DPAPI)."
    }
}
function ConvertFrom-SecureToken {
    param([Security.SecureString]$Secure)
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secure)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

function Read-TokenStore {
    param([string]$Path)
    $out = @{}
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $out }
    try {
        $plain = Unprotect-Bytes -Data ([System.IO.File]::ReadAllBytes($Path))
        $decoded = ([System.Text.Encoding]::UTF8.GetString($plain)) | ConvertFrom-Json
        foreach ($p in $decoded.PSObject.Properties) {
            $out[$p.Name] = @{ Label = [string]$p.Value.Label; Cipher = [System.Convert]::FromBase64String($p.Value.Cipher) }
        }
    } catch { Write-Debug "Read-TokenStore failed: $($_.Exception.Message)" }
    return $out
}
function Write-TokenStore {
    param([string]$Path, [hashtable]$Store)
    $out = @{}
    foreach ($k in $Store.Keys) {
        $out[$k] = @{ Label = $Store[$k].Label; Cipher = [System.Convert]::ToBase64String($Store[$k].Cipher) }
    }
    $json = $out | ConvertTo-Json -Compress -Depth 6
    $protected = Protect-Bytes -Data ([System.Text.Encoding]::UTF8.GetBytes($json))
    $dir = [System.IO.Path]::GetDirectoryName($Path)
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllBytes($Path, $protected)
}

$script:TokenSpecs = [ordered]@{}
$script:TokenSpecs['github'] = @{ Kind = 'github'; Label = 'Токен GitHub'; Hint = 'Персональный токен доступа (ghp_/github_pat_/gho_).'; Path = $script:GitHubTokenFile }
$script:TokenSpecs['api-token'] = @{ Kind = 'blob'; Label = 'Токен доступа GitLab'; Hint = 'Токен с областью api или read_api.'; Path = $script:GitLabStorePath }
$script:TokenSpecs['org-token'] = @{ Kind = 'blob'; Label = 'Токен организации Depot'; Hint = 'Значение для DEPOT_TOKEN.'; Path = $script:DepotStorePath }
$script:TokenSpecs['project-token'] = @{ Kind = 'blob'; Label = 'Токен проекта Depot'; Hint = 'Токен в рамках проекта.'; Path = $script:DepotStorePath }
$script:TokenSpecs['pull-token'] = @{ Kind = 'blob'; Label = 'Токен pull Depot'; Hint = 'Токен только для чтения реестра.'; Path = $script:DepotStorePath }
$script:TokenSpecs['api-key'] = @{ Kind = 'blob'; Label = 'Ключ API Archil'; Hint = 'Начинается с "key-".'; Path = $script:ArchilStorePath }
$script:TokenSpecs['mount-token'] = @{ Kind = 'blob'; Label = 'Токен монтирования Archil'; Hint = 'Часто начинается с "adt_".'; Path = $script:ArchilStorePath }

$script:TokenUi = @{}

function Get-StoredStatus {
    param([string]$Type)
    $spec = $script:TokenSpecs[$Type]
    if ($spec.Kind -eq 'github') {
        if (Test-Path -LiteralPath $spec.Path -PathType Leaf) { return 'Сохранено (зашифровано)' }
        return 'Не сохранено'
    }
    $store = Read-TokenStore -Path $spec.Path
    if ($store.ContainsKey($Type)) { return 'Сохранено (зашифровано)' }
    return 'Не сохранено'
}
function Update-AllStatus {
    foreach ($type in $script:TokenSpecs.Keys) {
        $ui = $script:TokenUi[$type]
        if ($ui -and $ui.Status) { $ui.Status.Text = Get-StoredStatus -Type $type }
    }
}

function Save-Token {
    param([string]$Type)
    $spec = $script:TokenSpecs[$Type]
    $box = $script:TokenUi[$Type].Box
    $status = $script:TokenUi[$Type].Status
    $plain = $box.Password
    if ([string]::IsNullOrWhiteSpace($plain)) {
        $status.Text = 'Пустой ввод'
        return
    }
    try {
        if ($spec.Kind -eq 'github') {
            $sec = ConvertTo-SecureString $plain -AsPlainText -Force
            [System.IO.File]::WriteAllText($spec.Path, (ConvertFrom-SecureString $sec), (New-Object System.Text.UTF8Encoding($false)))
        } else {
            $store = Read-TokenStore -Path $spec.Path
            $store[$Type] = @{ Label = $spec.Label; Cipher = (Protect-Bytes -Data ([System.Text.Encoding]::UTF8.GetBytes($plain))) }
            Write-TokenStore -Path $spec.Path -Store $store
        }
        $box.Password = ''
        $status.Text = 'Сохранено (зашифровано)'
        Update-AllStatus
    } catch {
        $status.Text = 'Ошибка сохранения: ' + $_.Exception.Message
    }
}
function Remove-Token {
    param([string]$Type)
    $spec = $script:TokenSpecs[$Type]
    $status = $script:TokenUi[$Type].Status
    try {
        if ($spec.Kind -eq 'github') {
            if (Test-Path -LiteralPath $spec.Path -PathType Leaf) { Remove-Item -LiteralPath $spec.Path -Force }
        } else {
            $store = Read-TokenStore -Path $spec.Path
            if ($store.ContainsKey($Type)) { $store.Remove($Type) }
            if ($store.Count -gt 0) {
                Write-TokenStore -Path $spec.Path -Store $store
            } else {
                if (Test-Path -LiteralPath $spec.Path -PathType Leaf) { Remove-Item -LiteralPath $spec.Path -Force }
                $dir = [System.IO.Path]::GetDirectoryName($spec.Path)
                if ($dir -and (Test-Path -LiteralPath $dir) -and -not (Get-ChildItem -LiteralPath $dir -ErrorAction SilentlyContinue)) {
                    Remove-Item -LiteralPath $dir -Force
                }
            }
        }
        $script:TokenUi[$Type].Box.Password = ''
        $status.Text = 'Удалено'
        Update-AllStatus
    } catch {
        $status.Text = 'Ошибка удаления: ' + $_.Exception.Message
    }
}

# ---------- UI ----------
$window = New-Object System.Windows.Window
$window.Title = 'Token Manager'
$window.Width = 760
$window.Height = 720
$window.WindowStartupLocation = 'CenterScreen'

$scroll = New-Object System.Windows.Controls.ScrollViewer
$scroll.VerticalScrollBarVisibility = 'Auto'
$panel = New-Object System.Windows.Controls.StackPanel
$panel.Margin = '16'

$title = New-Object System.Windows.Controls.TextBlock
$title.Text = 'Менеджер токенов (DPAPI)'
$title.FontSize = 18
$title.FontWeight = 'SemiBold'
$title.Margin = '0,0,0,4'
$panel.Children.Add($title) | Out-Null

$subtitle = New-Object System.Windows.Controls.TextBlock
$subtitle.Text = 'Токены хранятся зашифрованными (CurrentUser DPAPI) рядом со скриптом. Значения не отображаются.'
$subtitle.FontSize = 12
$subtitle.Margin = '0,0,0,12'
$panel.Children.Add($subtitle) | Out-Null

function New-Section {
    param([string]$Header)
    $border = New-Object System.Windows.Controls.Border
    $border.Padding = '12'
    $border.Margin = '0,0,0,10'
    $inner = New-Object System.Windows.Controls.StackPanel
    $h = New-Object System.Windows.Controls.TextBlock
    $h.Text = $Header
    $h.FontSize = 14
    $h.FontWeight = 'SemiBold'
    $h.Margin = '0,0,0,8'
    $inner.Children.Add($h) | Out-Null
    $border.Child = $inner
    $panel.Children.Add($border) | Out-Null
    return $inner
}

function New-TokenRow {
    param($Parent, [string]$Type)
    $spec = $script:TokenSpecs[$Type]
    $grid = New-Object System.Windows.Controls.Grid
    $grid.Margin = '0,0,0,6'
    foreach ($w in @('200','*','Auto','Auto','Auto')) {
        $col = New-Object System.Windows.Controls.ColumnDefinition
        $col.Width = $w
        $grid.ColumnDefinitions.Add($col) | Out-Null
    }

    $lbl = New-Object System.Windows.Controls.TextBlock
    $lbl.Text = $spec.Label
    $lbl.VerticalAlignment = 'Center'
    $lbl.TextWrapping = 'Wrap'
    [System.Windows.Controls.Grid]::SetColumn($lbl, 0)
    $grid.Children.Add($lbl) | Out-Null

    $box = New-Object System.Windows.Controls.PasswordBox
    $box.Margin = '6,0'
    [System.Windows.Controls.Grid]::SetColumn($box, 1)
    $grid.Children.Add($box) | Out-Null

    $saveBtn = New-Object System.Windows.Controls.Button
    $saveBtn.Content = 'Сохранить'
    $saveBtn.Padding = '8,2'
    $saveBtn.Margin = '4,0'
    $saveBtn.Tag = $Type
    [System.Windows.Controls.Grid]::SetColumn($saveBtn, 2)
    $grid.Children.Add($saveBtn) | Out-Null

    $removeBtn = New-Object System.Windows.Controls.Button
    $removeBtn.Content = 'Удалить'
    $removeBtn.Padding = '8,2'
    $removeBtn.Margin = '4,0'
    $removeBtn.Tag = $Type
    [System.Windows.Controls.Grid]::SetColumn($removeBtn, 3)
    $grid.Children.Add($removeBtn) | Out-Null

    $status = New-Object System.Windows.Controls.TextBlock
    $status.FontSize = 11
    $status.VerticalAlignment = 'Center'
    $status.Margin = '6,0,0,0'
    $status.Text = Get-StoredStatus -Type $Type
    [System.Windows.Controls.Grid]::SetColumn($status, 4)
    $grid.Children.Add($status) | Out-Null

    $hint = New-Object System.Windows.Controls.TextBlock
    $hint.Text = $spec.Hint
    $hint.FontSize = 10
    $hint.TextWrapping = 'Wrap'
    $hint.Margin = '0,0,0,4'

    $script:TokenUi[$Type] = @{ Box = $box; Status = $status }

    $saveBtn.Add_Click({ param($s,$e) Save-Token -Type ([string]$s.Tag) })
    $removeBtn.Add_Click({ param($s,$e) Remove-Token -Type ([string]$s.Tag) })

    $Parent.Children.Add($grid) | Out-Null
    $Parent.Children.Add($hint) | Out-Null
}

$sec = New-Section -Header 'GitHub'
New-TokenRow -Parent $sec -Type 'github'

$sec = New-Section -Header 'GitLab'
New-TokenRow -Parent $sec -Type 'api-token'

$sec = New-Section -Header 'Depot'
foreach ($t in @('org-token','project-token','pull-token')) { New-TokenRow -Parent $sec -Type $t }

$sec = New-Section -Header 'Archil'
foreach ($t in @('api-key','mount-token')) { New-TokenRow -Parent $sec -Type $t }

$closeBtn = New-Object System.Windows.Controls.Button
$closeBtn.Content = 'Закрыть'
$closeBtn.Padding = '16,4'
$closeBtn.HorizontalAlignment = 'Right'
$closeBtn.Margin = '0,8,0,0'
$closeBtn.Add_Click({ $window.Close() })
$panel.Children.Add($closeBtn) | Out-Null

$scroll.Content = $panel
$window.Content = $scroll

Update-AllStatus
[void]$window.ShowDialog()