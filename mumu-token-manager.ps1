#requires -Version 5.1
<#
.SYNOPSIS
    MuMu Manager - Token Manager (WPF window).

.DESCRIPTION
    Stores and removes tokens used by MuMu Manager: GitHub, GitLab, and
    Archil (api-key/mount-token). Tokens use the same DPAPI stores as
    mumu-menu.ps1, so values are shared between this window and the console
    menu. Plaintext is never written to disk.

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

$script:ArchilStorePath = Join-Path $script:BaseDir '.archil-tokens\tokens.dpapi'

$script:BrushCache = @{}
function Get-Brush {
    param([string]$Hex)
    if (-not $script:BrushCache.ContainsKey($Hex)) {
        $script:BrushCache[$Hex] = [System.Windows.Media.BrushConverter]::new().ConvertFromString($Hex)
    }
    return $script:BrushCache[$Hex]
}

$script:StatusColors = @{ Ok = '#6FCF6F'; Off = '#8A90A6'; Err = '#E06C6C'; Warn = '#E5B454' }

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
$script:TokenSpecs['api-key'] = @{ Kind = 'blob'; Label = 'Ключ API Archil'; Hint = 'Начинается с "key-".'; Path = $script:ArchilStorePath }
$script:TokenSpecs['mount-token'] = @{ Kind = 'blob'; Label = 'Токен монтирования Archil'; Hint = 'Часто начинается с "adt_".'; Path = $script:ArchilStorePath }

$script:TokenUi = @{}

function Test-TokenStored {
    param([string]$Type)
    $spec = $script:TokenSpecs[$Type]
    if ($spec.Kind -eq 'github') {
        return (Test-Path -LiteralPath $spec.Path -PathType Leaf)
    }
    $store = Read-TokenStore -Path $spec.Path
    return $store.ContainsKey($Type)
}
function Set-TokenStatus {
    param([string]$Type, [string]$Text, [string]$Kind = 'Off')
    $ui = $script:TokenUi[$Type]
    if (-not $ui -or -not $ui.Status) { return }
    $ui.Status.Text = $Text
    $color = $script:StatusColors[$Kind]
    if (-not $color) { $color = $script:StatusColors.Off }
    $ui.Status.Foreground = Get-Brush $color
}
function Update-AllStatus {
    foreach ($type in $script:TokenSpecs.Keys) {
        if (Test-TokenStored -Type $type) {
            Set-TokenStatus -Type $type -Text 'Сохранено (зашифровано)' -Kind Ok
        } else {
            Set-TokenStatus -Type $type -Text 'Не сохранено' -Kind Off
        }
    }
}

function Save-Token {
    param([string]$Type)
    $spec = $script:TokenSpecs[$Type]
    $box = $script:TokenUi[$Type].Box
    $plain = $box.Password
    if ([string]::IsNullOrWhiteSpace($plain)) {
        Set-TokenStatus -Type $Type -Text 'Пустой ввод' -Kind Warn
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
        Update-AllStatus
    } catch {
        Set-TokenStatus -Type $Type -Text ('Ошибка сохранения: ' + $_.Exception.Message) -Kind Err
    }
}
function Remove-Token {
    param([string]$Type)
    $spec = $script:TokenSpecs[$Type]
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
        Update-AllStatus
        Set-TokenStatus -Type $Type -Text 'Удалено' -Kind Off
    } catch {
        Set-TokenStatus -Type $Type -Text ('Ошибка удаления: ' + $_.Exception.Message) -Kind Err
    }
}

# ---------- UI ----------
$window = New-Object System.Windows.Window
$window.Title = 'Token Manager'
$window.Width = 800
$window.SizeToContent = 'Height'
$window.MaxHeight = 760
$window.WindowStartupLocation = 'CenterScreen'
$window.Background = Get-Brush '#0F1016'
$window.Foreground = Get-Brush '#E8E9EE'
$window.FontFamily = 'Segoe UI'
$window.UseLayoutRounding = $true

$stylesXaml = @'
<ResourceDictionary xmlns="__WPFNS__"
                    xmlns:x="__XAMLNS__">
  <Style x:Key="PrimaryButton" TargetType="Button">
    <Setter Property="Foreground" Value="#FFFFFF"/>
    <Setter Property="FontWeight" Value="SemiBold"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
    <Setter Property="Padding" Value="12,5"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="Bd" Background="#2F7DF6" CornerRadius="6" Padding="{TemplateBinding Padding}">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True">
              <Setter TargetName="Bd" Property="Background" Value="#4A90F8"/>
            </Trigger>
            <Trigger Property="IsPressed" Value="True">
              <Setter TargetName="Bd" Property="Background" Value="#2466CE"/>
            </Trigger>
            <Trigger Property="IsEnabled" Value="False">
              <Setter TargetName="Bd" Property="Opacity" Value="0.5"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style x:Key="GhostButton" TargetType="Button">
    <Setter Property="Foreground" Value="#C9CAD3"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
    <Setter Property="Padding" Value="12,5"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="Bd" Background="#1C1D26" BorderBrush="#2A2C38" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True">
              <Setter TargetName="Bd" Property="Background" Value="#252736"/>
              <Setter TargetName="Bd" Property="BorderBrush" Value="#3A3E52"/>
            </Trigger>
            <Trigger Property="IsPressed" Value="True">
              <Setter TargetName="Bd" Property="Background" Value="#171821"/>
            </Trigger>
            <Trigger Property="IsEnabled" Value="False">
              <Setter TargetName="Bd" Property="Opacity" Value="0.5"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style x:Key="DangerButton" TargetType="Button">
    <Setter Property="Foreground" Value="#E06C6C"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
    <Setter Property="Padding" Value="12,5"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="Bd" Background="#1C1D26" BorderBrush="#3B2A30" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True">
              <Setter TargetName="Bd" Property="Background" Value="#2B1D22"/>
              <Setter TargetName="Bd" Property="BorderBrush" Value="#6B3A44"/>
            </Trigger>
            <Trigger Property="IsPressed" Value="True">
              <Setter TargetName="Bd" Property="Background" Value="#171821"/>
            </Trigger>
            <Trigger Property="IsEnabled" Value="False">
              <Setter TargetName="Bd" Property="Opacity" Value="0.5"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style x:Key="TokenInput" TargetType="PasswordBox">
    <Setter Property="Foreground" Value="#E3E6EE"/>
    <Setter Property="Background" Value="#0B0C12"/>
    <Setter Property="BorderBrush" Value="#2A2C38"/>
    <Setter Property="BorderThickness" Value="1"/>
    <Setter Property="CaretBrush" Value="#8CC4FF"/>
    <Setter Property="Padding" Value="8,5"/>
    <Setter Property="FontSize" Value="12"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="PasswordBox">
          <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6">
            <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="Center" Focusable="False" HorizontalScrollBarVisibility="Hidden" VerticalScrollBarVisibility="Hidden"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsKeyboardFocused" Value="True">
              <Setter TargetName="Bd" Property="BorderBrush" Value="#2F7DF6"/>
            </Trigger>
            <Trigger Property="IsMouseOver" Value="True">
              <Setter TargetName="Bd" Property="BorderBrush" Value="#3A3E52"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
</ResourceDictionary>
'@
$stylesXaml = $stylesXaml.Replace('__WPFNS__', ('http' + '://schemas.microsoft.com/winfx/2006/xaml/presentation')).Replace('__XAMLNS__', ('http' + '://schemas.microsoft.com/winfx/2006/xaml'))
$window.Resources = [System.Windows.Markup.XamlReader]::Parse($stylesXaml)

$scroll = New-Object System.Windows.Controls.ScrollViewer
$scroll.VerticalScrollBarVisibility = 'Auto'
$scroll.Background = Get-Brush '#0F1016'
$panel = New-Object System.Windows.Controls.StackPanel
$panel.Margin = '20,18,20,18'

$title = New-Object System.Windows.Controls.TextBlock
$title.Text = 'Менеджер токенов'
$title.FontSize = 20
$title.FontWeight = 'SemiBold'
$title.Foreground = Get-Brush '#E8E9EE'
$title.Margin = '0,0,0,4'
$panel.Children.Add($title) | Out-Null

$subtitle = New-Object System.Windows.Controls.TextBlock
$subtitle.Text = 'Хранение: DPAPI (CurrentUser), рядом со скриптом. Значения не отображаются.'
$subtitle.FontSize = 12
$subtitle.Foreground = Get-Brush '#8A90A6'
$subtitle.TextWrapping = 'Wrap'
$subtitle.Margin = '0,0,0,14'
$panel.Children.Add($subtitle) | Out-Null

function New-Section {
    param([string]$Header)
    $border = New-Object System.Windows.Controls.Border
    $border.Padding = '14,12,14,6'
    $border.Margin = '0,0,0,12'
    $border.Background = Get-Brush '#151722'
    $border.BorderBrush = Get-Brush '#242736'
    $border.BorderThickness = '1'
    $border.CornerRadius = New-Object System.Windows.CornerRadius(8)
    $inner = New-Object System.Windows.Controls.StackPanel
    $h = New-Object System.Windows.Controls.TextBlock
    $h.Text = $Header
    $h.FontSize = 13
    $h.FontWeight = 'SemiBold'
    $h.Foreground = Get-Brush '#8CC4FF'
    $h.Margin = '0,0,0,10'
    $inner.Children.Add($h) | Out-Null
    $border.Child = $inner
    $panel.Children.Add($border) | Out-Null
    return $inner
}

function New-TokenRow {
    param($Parent, [string]$Type)
    $spec = $script:TokenSpecs[$Type]
    $grid = New-Object System.Windows.Controls.Grid
    $grid.Margin = '0,0,0,2'
    foreach ($w in @('190','*','Auto','Auto','190')) {
        $col = New-Object System.Windows.Controls.ColumnDefinition
        $col.Width = $w
        $grid.ColumnDefinitions.Add($col) | Out-Null
    }

    $lbl = New-Object System.Windows.Controls.TextBlock
    $lbl.Text = $spec.Label
    $lbl.VerticalAlignment = 'Center'
    $lbl.Foreground = Get-Brush '#E3E6EE'
    $lbl.FontSize = 12
    $lbl.TextWrapping = 'Wrap'
    $lbl.Margin = '0,0,10,0'
    [System.Windows.Controls.Grid]::SetColumn($lbl, 0)
    $grid.Children.Add($lbl) | Out-Null

    $box = New-Object System.Windows.Controls.PasswordBox
    $box.Style = $window.Resources['TokenInput']
    $box.Height = 28
    $box.Tag = $Type
    $box.Margin = '0,0,8,0'
    $box.Add_KeyDown({
        param($s, $e)
        if ($e.Key -eq 'Return') {
            Save-Token -Type ([string]$s.Tag)
            $e.Handled = $true
        }
    })
    [System.Windows.Controls.Grid]::SetColumn($box, 1)
    $grid.Children.Add($box) | Out-Null

    $saveBtn = New-Object System.Windows.Controls.Button
    $saveBtn.Content = 'Сохранить'
    $saveBtn.Style = $window.Resources['PrimaryButton']
    $saveBtn.MinWidth = 96
    $saveBtn.Margin = '0,0,6,0'
    $saveBtn.Tag = $Type
    $saveBtn.Add_Click({ param($s, $e) Save-Token -Type ([string]$s.Tag) })
    [System.Windows.Controls.Grid]::SetColumn($saveBtn, 2)
    $grid.Children.Add($saveBtn) | Out-Null

    $removeBtn = New-Object System.Windows.Controls.Button
    $removeBtn.Content = 'Удалить'
    $removeBtn.Style = $window.Resources['DangerButton']
    $removeBtn.MinWidth = 88
    $removeBtn.Margin = '0,0,10,0'
    $removeBtn.Tag = $Type
    $removeBtn.Add_Click({ param($s, $e) Remove-Token -Type ([string]$s.Tag) })
    [System.Windows.Controls.Grid]::SetColumn($removeBtn, 3)
    $grid.Children.Add($removeBtn) | Out-Null

    $status = New-Object System.Windows.Controls.TextBlock
    $status.FontSize = 11
    $status.VerticalAlignment = 'Center'
    $status.TextWrapping = 'Wrap'
    [System.Windows.Controls.Grid]::SetColumn($status, 4)
    $grid.Children.Add($status) | Out-Null

    $hint = New-Object System.Windows.Controls.TextBlock
    $hint.Text = $spec.Hint
    $hint.FontSize = 10
    $hint.Foreground = Get-Brush '#7C8196'
    $hint.TextWrapping = 'Wrap'
    $hint.Margin = '0,2,0,10'

    $script:TokenUi[$Type] = @{ Box = $box; Status = $status }

    $Parent.Children.Add($grid) | Out-Null
    $Parent.Children.Add($hint) | Out-Null
}

$sec = New-Section -Header 'GitHub'
New-TokenRow -Parent $sec -Type 'github'

$sec = New-Section -Header 'GitLab'
New-TokenRow -Parent $sec -Type 'api-token'

$sec = New-Section -Header 'Archil'
foreach ($t in @('api-key','mount-token')) { New-TokenRow -Parent $sec -Type $t }

$closeBtn = New-Object System.Windows.Controls.Button
$closeBtn.Content = 'Закрыть'
$closeBtn.Style = $window.Resources['GhostButton']
$closeBtn.MinWidth = 100
$closeBtn.HorizontalAlignment = 'Right'
$closeBtn.Margin = '0,2,0,0'
$closeBtn.IsCancel = $true
$closeBtn.Add_Click({ $window.Close() })
$panel.Children.Add($closeBtn) | Out-Null

$scroll.Content = $panel
$window.Content = $scroll

$window.Add_ContentRendered({ $script:TokenUi['github'].Box.Focus() | Out-Null })

Update-AllStatus
[void]$window.ShowDialog()
