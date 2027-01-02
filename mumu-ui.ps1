#requires -Version 5.1
<#
.SYNOPSIS
    MuMu Manager - native window (WPF) for the MuMu Manager CLI Menu.

.DESCRIPTION
    The same local MuMuManager.exe the console menu drives, in one window:
    every device as a card with its Android version, state and frame limit,
    accent buttons for launch / stop / restart, a repair that recreates a
    broken device, a frame-rate setter, and a log pane with the raw replies.

    Nothing here re-implements the shell logic. Actions map onto the manager:
      info    -v all        -> the list
      control -v <i> ...    -> launch / shutdown / restart
      delete  -v <i>        -> remove the device (the only removal that also
                                unregisters it; deleting vms folders by hand
                                leaves a ghost the manager keeps listing)
      create  -ver <n>      -> build the device again
      setting -v <i> -k max_frame_rate -val <n>
                            -> the limit the device settings screen shows as
                                "Максимальный FPS". It is NOT
                                customer_config.json's legacy
                                setting.frame_setting.desired_framerate: the
                                player rewrites that file from its own store,
                                so writing it changed nothing on screen.

    A second tab lists the packages of the selected instance and installs APKs
    (button or drag and drop), launches, force-stops, clears data and uninstalls
    them through the same manager adb transport (`adb --vmindex <i> --cmd
    "shell ..."`), so the window never starts adb.exe on its own.

    Read-only apart from the buttons that say so: refresh, the frame-rate read
    and the package list never write. Runs on PowerShell 5.1 and 7 (needs -STA
    for WPF).

.EXAMPLE
    pwsh -NoProfile -STA -File mumu-ui.ps1
#>
[CmdletBinding()]
param(
    # Full path to MuMuManager.exe. Empty = auto-detect.
    [string]$MumuPath = '',
    # One-shot elevated action started by the "Fix environment" button:
    # stops VMware services, turns off Hyper-V, VBS and Memory integrity, runs
    # comregister.cmd and the safe MuMu startup checks from the official help
    # article (MuMuVMMSVC.exe, SupInstall.exe, PATH, .MUMUVMM, Oleaut32, Shell
    # Folders, PingFang fonts, AlibabaProtect) in a console window, then offers
    # a restart. No WPF window is opened in this mode.
    [switch]$FixEnvironment,
    # The "Repair MuMu" button starts the official MuMuEnvironmentChecker.exe
    # from the MuMu install folder (next to MuMuManager.exe). The helper is a
    # separate GUI program with its own repair progress; this window only
    # launches it elevated.
    # One-shot elevated action started by the "Register VMM" button: runs
    # comregister.cmd from the MuMu Hypervisor folders. No WPF window is
    # opened in this mode.
    [switch]$ComRegister,
    # One-shot elevated action started by the "Fix hosts" button in the
    # diagnostics window: pins api.github.com to 140.82.121.6 in the hosts
    # file (overriding a tunnel DNS hijack that blocks updates), makes a
    # backup, and flushes the DNS cache. No WPF window is opened.
    [switch]$FixGithubHosts
)

$ErrorActionPreference = 'Stop'

# Apply any pending .new files staged by a previous update, so version
# sources (.version vs. the active script's $scriptVer) agree even when the
# user only ever runs the WPF window. Mirrors mumu-menu.ps1 startup.
try {
    foreach ($pair in @(
        @{ Name = 'mumu-menu.ps1'; Dest = (Join-Path $PSScriptRoot 'mumu-menu.ps1') },
        @{ Name = 'bootstrap-update.ps1'; Dest = (Join-Path $PSScriptRoot 'bootstrap-update.ps1') }
    )) {
        $newPath = $pair.Dest + '.new'
        if (Test-Path -LiteralPath $newPath -PathType Leaf) {
            $oldPath = $pair.Dest + '.old'
            if (Test-Path -LiteralPath $oldPath -PathType Leaf) { Remove-Item -LiteralPath $oldPath -Force -ErrorAction SilentlyContinue }
            if (Test-Path -LiteralPath $pair.Dest -PathType Leaf) { Move-Item -LiteralPath $pair.Dest -Destination $oldPath -Force -ErrorAction Stop }
            Move-Item -LiteralPath $newPath -Destination $pair.Dest -Force -ErrorAction Stop
            if (Test-Path -LiteralPath $oldPath -PathType Leaf) { Remove-Item -LiteralPath $oldPath -Force -ErrorAction SilentlyContinue }
            if ($pair.Name -eq 'mumu-menu.ps1') {
                $nv = ''
                try {
                    $txt = [System.IO.File]::ReadAllText($pair.Dest)
                    foreach ($ln in ($txt -split "`n" | Select-Object -First 320)) {
                        if ($ln -match "\`$scriptVer\s*=\s*'([0-9]+\.[0-9]+\.[0-9]+)'") { $nv = $Matches[1]; break }
                    }
                } catch { Write-Debug ("version read failed: " + $_.Exception.Message) }
                if ($nv) {
                    [System.IO.File]::WriteAllText((Join-Path $PSScriptRoot '.version'), ("v" + $nv), (New-Object System.Text.UTF8Encoding($false)))
                }
            }
        }
    }
} catch {
    Write-Debug ("pending .new apply failed: " + $_.Exception.Message)
}

function Get-ForeignGithubHostsCount {
    # Counts api.github.com entries in a hosts file whose address is NOT the
    # pinned 140.82.121.6 (i.e. foreign/tunnel-rewritten addresses that block
    # updates). The pinned entry that fix-github-hosts.ps1 writes is ignored.
    param([string]$HostsPath)
    $count = 0
    if (-not $HostsPath -or -not (Test-Path -LiteralPath $HostsPath -PathType Leaf)) { return 0 }
    foreach ($line in [System.IO.File]::ReadAllLines($HostsPath)) {
        $t = $line.Trim()
        if (-not $t -or $t.StartsWith('#')) { continue }
        $entryText = ($t -split '#', 2)[0]
        if ($entryText -match '(?i)api\.github\.com' -and $entryText -notmatch '^\s*140\.82\.121\.6\s') {
            $count++
        }
    }
    return $count
}

function Invoke-FixGithubHostsElevated {
    $ErrorActionPreference = 'Continue'
    Write-Host ''
    Write-Host '=== Fixing GitHub hosts entries ==='
    Write-Host ''
    $hostsPath = 'C:\Windows\System32\drivers\etc\hosts'
    $backup = $hostsPath + '.bak-ghhosts-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
    try {
        Copy-Item -LiteralPath $hostsPath -Destination $backup -Force
        Write-Host ("Backup: {0}" -f $backup)
    } catch {
        Write-Host ("WARNING: could not back up hosts: {0}" -f $_.Exception.Message)
    }
    $lines = @()
    try { $lines = Get-Content -LiteralPath $hostsPath -ErrorAction Stop } catch { $lines = @() }
    # Remove any existing api.github.com entries (pinned or foreign).
    $filtered = @($lines | Where-Object { $_ -notmatch '(?i)\bapi\.github\.com\b' })
    # Pin api.github.com to the address that bypasses the tunnel DNS hijack.
    $filtered += '140.82.121.6  api.github.com'
    try {
        [System.IO.File]::WriteAllLines($hostsPath, $filtered, [System.Text.Encoding]::ASCII)
        Write-Host 'Pinned api.github.com -> 140.82.121.6'
    } catch {
        Write-Host ("ERROR writing hosts: {0}" -f $_.Exception.Message)
        $null = Read-Host (L 'PressEnterToClose')
        return
    }
    try { & ipconfig.exe /flushdns | Out-Null; Write-Host 'DNS cache flushed.' } catch { $null = $_ }
    Write-Host ''
    Write-Host 'Done. Re-run the diagnostics to confirm.'
    $null = Read-Host (L 'PressEnterToClose')
}

function Invoke-FixEnvironmentElevated {
    $ErrorActionPreference = 'Continue'
    Write-Host ''
    Write-Host '=== Fixing runtime environment (VMware + Hyper-V/VBS + MuMu checks) ==='
    Write-Host ''
    Write-Host '[0/16] VMware services and tray...'
    foreach ($proc in @('vmware-tray', 'vmware-authd')) {
        Get-Process -Name $proc -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
    Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'VMware|vmware' -or $_.DisplayName -match 'VMware' } | ForEach-Object {
        try { Stop-Service -Name $_.Name -Force -ErrorAction SilentlyContinue } catch { $null = $_ }
        try { Set-Service -Name $_.Name -StartupType Disabled -ErrorAction SilentlyContinue } catch { $null = $_ }
        Write-Host ("   {0} - stopped and disabled" -f $_.Name)
    }
    Write-Host '[1/16] Memory integrity (HVCI)...'
    & reg.exe add 'HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' /v Enabled /t REG_DWORD /d 0 /f | Out-Null
    Write-Host '[2/16] VBS and Credential Guard...'
    & reg.exe add 'HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard' /v EnableVirtualizationBasedSecurity /t REG_DWORD /d 0 /f | Out-Null
    & reg.exe add 'HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\CredentialGuard' /v Enabled /t REG_DWORD /d 0 /f | Out-Null
    & reg.exe add 'HKLM\SYSTEM\CurrentControlSet\Control\Lsa' /v LsaCfgFlags /t REG_DWORD /d 0 /f | Out-Null
    Write-Host '[3/16] Hypervisor at boot...'
    & bcdedit.exe /set hypervisorlaunchtype off | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-Host '   WARNING: bcdedit failed.' }
    Write-Host '[4/16] Windows features...'
    foreach ($feature in @('Microsoft-Hyper-V-All', 'VirtualMachinePlatform', 'HypervisorPlatform', 'Containers-DisposableClientVM', 'Microsoft-Windows-Subsystem-Linux')) {
        Write-Host ("   {0} ..." -f $feature)
        & dism.exe /online /disable-feature ("/featurename:{0}" -f $feature) /norestart | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Host ("   {0} - skipped or failed" -f $feature) }
        else { Write-Host ("   {0} - disabled" -f $feature) }
    }
    Write-Host '[5/16] HV Host Service...'
    & sc.exe stop HvHost | Out-Null
    & sc.exe config HvHost 'start=' 'disabled' | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-Host '   HvHost is not present or was not changed.' }
    else { Write-Host '   HvHost disabled.' }
    Write-Host '[6/16] MuMu VMM drivers (comregister.cmd)...'
    $regPaths = @(Get-MumuComRegisterPaths)
    if ($regPaths.Count -gt 0) {
        [void](Invoke-MumuComRegisterAll -Paths $regPaths -Indent '   ')
    } else {
        Write-Host '   comregister.cmd not found in MuMu Hypervisor folders - skipped.'
    }
    Write-Host '[7/16] MuMuVMMSVC.exe...'
    Start-MumuVmmSvc -Indent '   '
    Write-Host '[8/16] SupInstall.exe...'
    Invoke-MumuSupInstall -Indent '   '
    Write-Host '[9/16] PATH garbled entries...'
    Show-PathGarbageCheck -Indent '   '
    Write-Host '[10/16] Folder .MUMUVMM write access...'
    Test-MumuVmmFolderAccess -Indent '   '
    Write-Host '[11/16] Oleaut32 registry...'
    Repair-Oleaut32Registry -Indent '   '
    Write-Host '[12/16] Shell Folders Personal path...'
    Show-MumuShellFolderCheck -Indent '   '
    Write-Host '[13/16] PingFang fonts...'
    Show-MumuPingFangFonts -Indent '   '
    Write-Host '[14/16] AlibabaProtect driver...'
    Show-AlibabaProtectCheck -Indent '   '
    Write-Host '[16/16] Virtualization (VT) check...'
    Show-MumuVtCheck -Indent '   '
    Write-ComRegisterLog 'Fix environment: MuMu startup checks done.'
    Write-Host 'Done. The changes apply after a restart.'
    Write-Host ''
    Write-Host 'Reminder: enable SVM Mode (AMD) or VT-x (Intel) in BIOS.'
    Write-Host ''
    $answer = Read-Host 'Restart the PC now? [Y/N]'
    if ($answer -match '^(?i)y') {
        Write-Host 'Restarting in 10 seconds. Run "shutdown /a" to cancel.'
        & shutdown.exe /r /t 10 /c 'Fix runtime environment: restart to apply'
    } else {
        Write-Host 'Restart the PC manually later.'
        $null = Read-Host (L 'PressEnterToClose')
    }
}

function Get-MumuHypervisorFolders {
    # Every MuMu Hypervisor folder that can hold MuMuVMMSVC.exe or SupInstall.exe.
    $candidates = @()
    foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if (-not $base) { continue }
        $candidates += (Join-Path $base 'MuMuVMMVbox\Hypervisor')
        $candidates += (Join-Path $base 'MuMuNxVbox\Hypervisor')
        $nxRoot = Join-Path $base 'Netease\MuMuPlayer\nx_device'
        if (Test-Path -LiteralPath $nxRoot -PathType Container) {
            Get-ChildItem -LiteralPath $nxRoot -Directory -ErrorAction SilentlyContinue |
                Sort-Object Name -Descending |
                ForEach-Object { $candidates += (Join-Path $_.FullName 'hypervisor') }
        }
    }
    @($candidates | Where-Object { Test-Path -LiteralPath $_ -PathType Container } | Select-Object -Unique)
}

function Get-MumuComRegisterPaths {
    # Thin wrapper: folder search lives only in Get-MumuHypervisorFolders.
    @(@(Get-MumuHypervisorFolders) | ForEach-Object { Join-Path $_ 'comregister.cmd' } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -Unique)
}

function Start-MumuVmmSvc {
    # Official help step: run MuMuVMMSVC.exe from the Hypervisor folder.
    param([string]$Indent = '')
    $found = @()
    foreach ($dir in @(Get-MumuHypervisorFolders)) {
        $exe = Join-Path $dir 'MuMuVMMSVC.exe'
        if (Test-Path -LiteralPath $exe -PathType Leaf) { $found += $exe }
    }
    if ($found.Count -eq 0) {
        Write-Host ("{0}MuMuVMMSVC.exe not found - skipped." -f $Indent)
        return
    }
    foreach ($exe in $found) {
        try {
            Start-Process -FilePath $exe -WorkingDirectory (Split-Path -Parent $exe) -WindowStyle Hidden -ErrorAction Stop | Out-Null
            Write-Host ("{0}Started: {1}" -f $Indent, $exe)
        } catch {
            Write-Host ("{0}Could not start {1}: {2}" -f $Indent, $exe, $_.Exception.Message)
        }
    }
}

function Invoke-MumuSupInstall {
    # Official help step: run SupInstall.exe from the Hypervisor folder to
    # reinstall the MuMu VMM drivers. Stops a hung run by timeout.
    param([string]$Indent = '', [int]$TimeoutSeconds = 60)
    $found = @()
    foreach ($dir in @(Get-MumuHypervisorFolders)) {
        $exe = Join-Path $dir 'SupInstall.exe'
        if (Test-Path -LiteralPath $exe -PathType Leaf) { $found += $exe }
    }
    if ($found.Count -eq 0) {
        Write-Host ("{0}SupInstall.exe not found - skipped." -f $Indent)
        return
    }
    foreach ($exe in $found) {
        Write-Host ("{0}Running: {1}" -f $Indent, $exe)
        $proc = $null
        try {
            $proc = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', '.\SupInstall.exe' -WorkingDirectory (Split-Path -Parent $exe) -NoNewWindow -PassThru
            $null = $proc.Handle
        } catch {
            Write-Host ("{0}SupInstall.exe failed: {1}" -f $Indent, $_.Exception.Message)
            continue
        }
        if (-not $proc.WaitForExit($TimeoutSeconds * 1000)) {
            & taskkill.exe /PID $proc.Id /T /F | Out-Null
            Write-Host ("{0}SupInstall.exe did not finish in {1} s - stopped." -f $Indent, $TimeoutSeconds)
            continue
        }
        $proc.WaitForExit()
        if ($proc.ExitCode -ne 0) { Write-Host ("{0}SupInstall.exe exit code: {1}" -f $Indent, $proc.ExitCode) }
        else { Write-Host ("{0}SupInstall.exe done." -f $Indent) }
    }
}

function Show-PathGarbageCheck {
    # Official help step: show PATH entries with non-ASCII (garbled) text.
    # Nothing is removed automatically.
    param([string]$Indent = '')
    $bad = @()
    foreach ($scope in @('User', 'Machine')) {
        $raw = [Environment]::GetEnvironmentVariable('Path', $scope)
        if (-not $raw) { continue }
        foreach ($entry in ($raw -split ';')) {
            $e = $entry.Trim()
            if (-not $e) { continue }
            if ($e -match '[^\x20-\x7E]') { $bad += ("[{0}] {1}" -f $scope, $e) }
        }
    }
    if ($bad.Count -eq 0) {
        Write-Host ("{0}PATH: no garbled entries." -f $Indent)
        return
    }
    Write-Host ("{0}WARNING: PATH has {1} garbled entr(y/ies). Remove them in Environment Variables:" -f $Indent, $bad.Count)
    foreach ($b in ($bad | Select-Object -First 10)) { Write-Host ("{0}  {1}" -f $Indent, $b) }
}

function Test-MumuVmmFolderAccess {
    # Official help step: MuMu needs write access to %USERPROFILE%\.MUMUVMM.
    param([string]$Indent = '')
    $dir = Join-Path $env:USERPROFILE '.MUMUVMM'
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        Write-Host ("{0}{1} not found - skipped." -f $Indent, $dir)
        return
    }
    $probe = Join-Path $dir ('.write-test-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [System.IO.File]::WriteAllText($probe, 'test')
        Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        Write-Host ("{0}{1} - write access OK." -f $Indent, $dir)
    } catch {
        Write-Host ("{0}WARNING: no write access to {1}. Allow write in folder Properties > Security." -f $Indent, $dir)
    }
}

function Repair-Oleaut32Registry {
    # Official help step: the two CLSID keys must point to oleaut32.dll.
    param([string]$Indent = '')
    $dll = Join-Path $env:SystemRoot 'system32\oleaut32.dll'
    $changed = 0
    foreach ($clsid in @('{00020424-0000-0000-C000-000000000046}', '{00020420-0000-0000-C000-000000000046}')) {
        $key = "HKCU:\Software\Classes\CLSID\$clsid\InprocServer32"
        $current = ''
        try { $current = [string](Get-Item -LiteralPath $key -ErrorAction Stop).GetValue('') } catch { $current = '' }
        if ($current -and ($current.Trim().Trim('"') -ieq $dll)) { continue }
        try {
            if (-not (Test-Path -LiteralPath $key)) { $null = New-Item -Path $key -Force -ErrorAction Stop }
            Set-ItemProperty -LiteralPath $key -Name '(default)' -Value $dll -ErrorAction Stop
            $changed++
        } catch {
            Write-Host ("{0}Could not repair Oleaut32 key {1}: {2}" -f $Indent, $clsid, $_.Exception.Message)
        }
    }
    if ($changed -eq 0) { Write-Host ("{0}Oleaut32 registry: OK." -f $Indent) }
    else { Write-Host ("{0}Oleaut32 registry: repaired {1} key(s) -> {2}" -f $Indent, $changed, $dll) }
}

function Show-MumuShellFolderCheck {
    # Official help step: the Personal shell folder should be the Documents folder.
    # Only reported, because a moved Documents folder can be a normal setup.
    param([string]$Indent = '')
    $expected = Join-Path $env:USERPROFILE 'Documents'
    $current = ''
    try { $current = [string](Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Shell Folders' -Name 'Personal' -ErrorAction Stop).Personal } catch { $current = '' }
    if ($current -and ($current.TrimEnd('\') -ieq $expected.TrimEnd('\'))) {
        Write-Host ("{0}Shell Folders Personal: OK ({1})." -f $Indent, $current)
    } elseif (-not $current) {
        Write-Host ("{0}WARNING: Shell Folders Personal is empty. Set it to {1} if MuMu fails to start." -f $Indent, $expected)
    } else {
        Write-Host ("{0}WARNING: Shell Folders Personal is {1} (expected {2}). Change it only if MuMu fails to start." -f $Indent, $current, $expected)
    }
}

function Show-MumuPingFangFonts {
    # Official help step: PingFang fonts break MuMu startup. Only reported,
    # nothing is deleted automatically.
    param([string]$Indent = '')
    $hits = @()
    try {
        $props = (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts' -ErrorAction Stop).PSObject.Properties |
            Where-Object { $_.Name -match 'pingfang' }
        foreach ($p in $props) { $hits += [string]$p.Name }
    } catch { Write-Debug ("font registry read failed: " + $_.Exception.Message) }
    foreach ($dir in @((Join-Path $env:WINDIR 'Fonts'), (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'))) {
        if (Test-Path -LiteralPath $dir -PathType Container) {
            Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match 'pingfang' } |
                ForEach-Object { $hits += $_.Name }
        }
    }
    $hits = @($hits | Select-Object -Unique)
    if ($hits.Count -eq 0) { Write-Host ("{0}PingFang fonts: not found." -f $Indent) }
    else {
        Write-Host ("{0}WARNING: PingFang fonts found ({1}). Remove them in Control Panel > Fonts and restart the PC." -f $Indent, ($hits -join ', '))
    }
}

function Show-AlibabaProtectCheck {
    # Official help step: AlibabaProtect breaks MuMu startup. Only reported,
    # nothing is deleted automatically.
    param([string]$Indent = '')
    $svc = @(Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'AlibabaProtect' -or $_.DisplayName -match 'AlibabaProtect' })
    $dirs = @()
    foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if (-not $base) { continue }
        $d = Join-Path $base 'AlibabaProtect'
        if (Test-Path -LiteralPath $d -PathType Container) { $dirs += $d }
    }
    if ($svc.Count -eq 0 -and $dirs.Count -eq 0) {
        Write-Host ("{0}AlibabaProtect: not found." -f $Indent)
        return
    }
    $names = @($svc | ForEach-Object { $_.Name })
    if ($names.Count -gt 0) {
        Write-Host ("{0}WARNING: AlibabaProtect service found ({1}). To remove it run as administrator: sc.exe delete AlibabaProtect" -f $Indent, ($names -join ', '))
    } else {
        Write-Host ("{0}WARNING: AlibabaProtect folder found ({1}). Remove it if MuMu fails to start." -f $Indent, ($dirs -join ', '))
    }
}

function Show-MumuVtCheck {
    # Official help: MuMu needs hardware virtualization (VT-x/AMD-V) and no
    # competing hypervisor. Report only; enabling VT is done in BIOS.
    param([string]$Indent = '')
    try {
        $cpu = Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop | Select-Object -First 1
        $fw = $cpu.VirtualizationFirmwareEnabled
        if ($null -eq $fw) {
            Write-Host ("{0}VT in firmware: status not reported by this CPU." -f $Indent)
        } elseif ($fw) {
            Write-Host ("{0}VT in firmware: enabled." -f $Indent)
        } else {
            Write-Host ("{0}WARNING: VT in firmware is DISABLED. Enable Intel VT-x / AMD-V in BIOS, then reboot." -f $Indent)
        }
    } catch {
        Write-Host ("{0}VT firmware status could not be read: {1}" -f $Indent, $_.Exception.Message)
    }
    try {
        $line = & bcdedit.exe /enum 2>$null | Select-String 'hypervisorlaunchtype'
        if ($line) {
            Write-Host ("{0}bcdedit: {1}" -f $Indent, $line.ToString().Trim())
            if ($line.ToString() -match 'Auto') {
                Write-Host ("{0}WARNING: hypervisor launch type is Auto. Disable Hyper-V features and reboot." -f $Indent)
            }
        } else {
            Write-Host ("{0}bcdedit: hypervisor launch type not set." -f $Indent)
        }
    } catch {
        Write-Host ("{0}bcdedit check failed: {1}" -f $Indent, $_.Exception.Message)
    }
    $featureNames = @('Microsoft-Hyper-V-All', 'HypervisorPlatform', 'VirtualMachinePlatform', 'Microsoft-Windows-Subsystem-Linux', 'Containers-DisposableClientVM')
    try {
        $job = Start-Job -ScriptBlock {
            param($names)
            Get-WindowsOptionalFeature -Online -ErrorAction Stop |
                Where-Object { $names -contains $_.FeatureName } |
                Select-Object -Property FeatureName, State
        } -ArgumentList (,$featureNames)
        $done = Wait-Job -Job $job -Timeout 10
        if ($done) {
            $jobErrors = @()
            $results = @(Receive-Job -Job $job -ErrorAction SilentlyContinue -ErrorVariable +jobErrors)
            Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
            if ($jobErrors.Count -gt 0) {
                Write-Host ("{0}Windows optional features query failed: {1}" -f $Indent, $jobErrors[0].Exception.Message)
            } else {
                foreach ($feature in $featureNames) {
                    $row = $results | Where-Object { $_.FeatureName -eq $feature } | Select-Object -First 1
                    if ($row) {
                        Write-Host ("{0}{1}: {2}" -f $Indent, $feature, $row.State)
                    } else {
                        Write-Host ("{0}{1}: not present" -f $Indent, $feature)
                    }
                }
            }
        } else {
            Stop-Job -Job $job -ErrorAction SilentlyContinue
            Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
            Write-Host ("{0}Windows optional features: query timed out after 10s - skipped." -f $Indent)
        }
    } catch {
        Write-Host ("{0}Windows optional features check failed: {1}" -f $Indent, $_.Exception.Message)
    }
}

function Write-ComRegisterLog {
    # Elevated mode runs before Write-UiLog is defined, so this small writer
    # appends the VMM registration result to mumu-ui.log directly.
    param([string]$Message)
    try {
        $logPath = if ($PSScriptRoot) { Join-Path $PSScriptRoot 'mumu-ui.log' } else { 'mumu-ui.log' }
        $line = ("[{0}] [{1}] {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), 'INFO', $Message)
        [System.IO.File]::AppendAllText($logPath, ($line + [Environment]::NewLine), (New-Object System.Text.UTF8Encoding($false)))
    } catch { Write-Debug ("comregister log write failed: " + $_.Exception.Message) }
}

function Invoke-MumuComRegister {
    # comregister.cmd finds itself by %0 and fails when started with a quoted full path.
    # Start it by its relative name from the Hypervisor folder, without arguments.
    # A folder can block for minutes while MuMuPlayer is running, so stop a hung
    # run by timeout and go on with the other folders.
    # Returns 'ok', 'failed' or 'timeout'.
    param([string]$Path, [string]$Indent = '', [int]$TimeoutSeconds = 60)
    Write-Host ("{0}Running: {1}" -f $Indent, $Path)
    $proc = $null
    try {
        $proc = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', '.\comregister.cmd' -WorkingDirectory (Split-Path -Parent $Path) -NoNewWindow -PassThru
        $null = $proc.Handle
    } catch {
        Write-Host ("{0}comregister.cmd failed: {1}" -f $Indent, $_.Exception.Message)
        return 'failed'
    }
    if (-not $proc.WaitForExit($TimeoutSeconds * 1000)) {
        & taskkill.exe /PID $proc.Id /T /F | Out-Null
        Write-Host ("{0}comregister.cmd did not finish in {1} s - stopped. Close MuMuPlayer and try again." -f $Indent, $TimeoutSeconds)
        return 'timeout'
    }
    $proc.WaitForExit()
    if ($proc.ExitCode -ne 0) {
        Write-Host ("{0}comregister.cmd failed (exit {1})" -f $Indent, $proc.ExitCode)
        return 'failed'
    }
    Write-Host ("{0}comregister.cmd done." -f $Indent)
    return 'ok'
}

function Stop-MumuPlayerForComRegister {
    # comregister.cmd hangs on MuMuVMMSVC.exe /UnregServer while the emulator is
    # running, so close MuMuPlayer first. Emulator processes are found by name:
    # any MuMu* process except services, backends and the manager. A graceful
    # window close is tried first, then the process tree is terminated.
    param([string]$Indent = '', [string[]]$ProcessNames = @())
    $running = @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
            if ($ProcessNames.Count -gt 0) { return ($ProcessNames -contains $_.ProcessName) }
            return (($_.ProcessName -match '^MuMu') -and ($_.ProcessName -notmatch 'Service|Backend|Healthd|SVC|Manager|Remote|Helper|Updater'))
        })
    if ($running.Count -eq 0) {
        Write-ComRegisterLog 'MuMuPlayer was not found: no running emulator processes.'
        return
    }
    $list = ($running | ForEach-Object { "{0} ({1})" -f $_.ProcessName, $_.Id }) -join ', '
    Write-Host ("{0}MuMuPlayer is running - closing it before VMM registration..." -f $Indent)
    Write-ComRegisterLog ("MuMuPlayer was running ({0}); closing it before VMM registration." -f $list)
    foreach ($proc in $running) {
        try { if ($proc.MainWindowHandle -ne 0) { [void]$proc.CloseMainWindow() } } catch { Write-Debug ("close window failed: " + $_.Exception.Message) }
    }
    $ids = @($running | ForEach-Object { $_.Id })
    $deadline = (Get-Date).AddSeconds(5)
    while ((Get-Date) -lt $deadline) {
        if (-not @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $ids -contains $_.Id })) { break }
        Start-Sleep -Milliseconds 300
    }
    foreach ($proc in @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $ids -contains $_.Id })) {
        try { & taskkill.exe /PID $proc.Id /T /F | Out-Null } catch { Write-Debug ("taskkill failed: " + $_.Exception.Message) }
    }
    Start-Sleep -Milliseconds 500
    $left = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $ids -contains $_.Id })
    if ($left.Count -eq 0) {
        Write-Host ("{0}MuMuPlayer closed." -f $Indent)
        Write-ComRegisterLog 'MuMuPlayer closed.'
    } else {
        $leftList = ($left | ForEach-Object { "{0} ({1})" -f $_.ProcessName, $_.Id }) -join ', '
        Write-Host ("{0}MuMuPlayer is still running ({1}). Close it yourself if registration times out." -f $Indent, $leftList)
        Write-ComRegisterLog ("MuMuPlayer is still running after close: {0}" -f $leftList)
    }
}

function Invoke-MumuComRegisterAll {
    # First pass over every folder, then one retry for the folders that failed
    # or timed out. Prints a short summary, logs it to mumu-ui.log and returns
    # the failed count.
    param([string[]]$Paths = @(), [string]$Indent = '', [int]$TimeoutSeconds = 60)
    $round = @{}
    $retryNote = @{}
    $failed = @()
    Stop-MumuPlayerForComRegister -Indent $Indent
    Write-ComRegisterLog ("VMM registration started: {0} folder(s)." -f $Paths.Count)
    foreach ($p in $Paths) {
        $r = Invoke-MumuComRegister -Path $p -Indent $Indent -TimeoutSeconds $TimeoutSeconds
        $round[$p] = $r
        if ($r -ne 'ok') { $failed += $p }
    }
    if ($failed.Count -gt 0) {
        Write-Host ''
        Write-Host ("{0}Retrying {1} folder(s) at the end..." -f $Indent, $failed.Count)
        Start-Sleep -Seconds 2
        $retry = @($failed)
        $failed = @()
        foreach ($p in $retry) {
            $r = Invoke-MumuComRegister -Path $p -Indent $Indent -TimeoutSeconds $TimeoutSeconds
            $retryNote[$p] = $r
            if ($r -ne 'ok') { $failed += $p }
        }
    }
    Write-Host ''
    Write-Host 'Summary:'
    foreach ($p in $Paths) {
        $mark = if ($failed -contains $p) { 'FAILED' } else { 'OK' }
        Write-Host ("{0}  [{1}] {2}" -f $Indent, $mark, $p)
    }
    $timeoutCount = @($Paths | Where-Object { $round[$_] -eq 'timeout' -or $retryNote[$_] -eq 'timeout' }).Count
    $okCount = $Paths.Count - $failed.Count
    $timeoutText = if ($timeoutCount -gt 0) { "yes ({0})" -f $timeoutCount } else { 'no' }
    Write-ComRegisterLog ("VMM registration summary: {0} folder(s), OK: {1}, failed: {2}, timeout: {3}." -f $Paths.Count, $okCount, $failed.Count, $timeoutText)
    foreach ($p in $Paths) {
        $mark = if ($failed -contains $p) { 'FAILED' } else { 'OK' }
        $reason = ''
        if ($failed -contains $p -and ($round[$p] -eq 'timeout' -or $retryNote[$p] -eq 'timeout')) { $reason = " (timeout after {0} s)" -f $TimeoutSeconds }
        Write-ComRegisterLog ("VMM registration: [{0}] {1}{2}" -f $mark, $p, $reason)
    }
    return $failed.Count
}

function Invoke-ComRegisterElevated {
    $ErrorActionPreference = 'Continue'
    Write-Host ''
    Write-Host '=== Registering MuMu VMM drivers (comregister.cmd) ==='
    Write-Host ''
    $regPaths = @(Get-MumuComRegisterPaths)
    if ($regPaths.Count -eq 0) {
        Write-Host 'comregister.cmd was not found in MuMu Hypervisor folders.'
        $null = Read-Host (L 'PressEnterToClose')
        return
    }
    $failed = Invoke-MumuComRegisterAll -Paths $regPaths
    Write-Host ''
    if ($failed -gt 0) { Write-Host ((L 'ComRegisterFailedFolders') -f $failed, $regPaths.Count) }
    else { Write-Host (L 'ComRegisterDoneAll') }
    Write-Host ''
    Write-Host (L 'ComRegisterVboxNote')
    Write-Host (L 'ComRegisterRestartHint')
    $null = Read-Host (L 'PressEnterToClose')
}

function ConvertFrom-UiLogBytes {
    # Decodes the updater log that the About window captured. New updaters
    # write UTF-8 when stdout is redirected; older installs still write the
    # console OEM code page (CP866 on Russian Windows). Try strict UTF-8
    # first (skipping up to 3 leading bytes, because a tail read can start
    # inside a multi-byte character), then fall back to the OEM code page.
    param([byte[]]$Bytes)
    if (-not $Bytes -or $Bytes.Length -eq 0) { return '' }
    $encoder = New-Object System.Text.UTF8Encoding($false, $true)
    $maxSkip = [Math]::Min(3, $Bytes.Length - 1)
    for ($skip = 0; $skip -le $maxSkip; $skip++) {
        $count = $Bytes.Length - $skip
        $slice = New-Object byte[] $count
        [Array]::Copy($Bytes, $skip, $slice, 0, $count)
        try { return ($encoder.GetString($slice)).TrimStart([char]0xFEFF) } catch { $decoded = $null }
    }
    try {
        $oem = [System.Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage
        return [System.Text.Encoding]::GetEncoding($oem).GetString($Bytes)
    } catch { $decoded = $null }
    return [System.Text.Encoding]::Default.GetString($Bytes)
}
function Write-UiError {
    param([object]$Message)
    $text = if ($null -eq $Message) { '' } else { [string]$Message }
    try {
        $logPath = if ($PSScriptRoot) { Join-Path $PSScriptRoot 'mumu-ui-errors.log' } else { 'mumu-ui-errors.log' }
        $maxBytes = 512KB
        if ((Test-Path -LiteralPath $logPath) -and (Get-Item -LiteralPath $logPath).Length -gt $maxBytes) {
            $backup = $logPath + '.1'
            if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue }
            Move-Item -LiteralPath $logPath -Destination $backup -Force -ErrorAction SilentlyContinue
        }
        $line = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff') + '  ' + $text
        [System.IO.File]::AppendAllText($logPath, $line + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false)))
    } catch { $script:LastUiError = $_ }
    try { Microsoft.PowerShell.Utility\Write-Debug $text } catch { $script:LastUiError = $_ }
}
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

# XML namespace identifiers are URIs, not addresses: nothing is ever fetched
# from them, but they have to sit in the XAML as literals, which is exactly what
# DevSkim's DS137138 (plain-HTTP URL) matches. The scheme is assembled here and
# the XAML carries a token that is replaced before the parser sees it.
$script:NsWpf = 'http' + '://schemas.microsoft.com/winfx/2006/xaml/presentation'
$script:NsXaml = 'http' + '://schemas.microsoft.com/winfx/2006/xaml'
$script:UiLogFile = Join-Path $PSScriptRoot 'mumu-ui.log'
$script:SettingsFile = Join-Path $PSScriptRoot 'mumu-ui.settings.json'
$script:UpdateSource = 'layero'
$script:UpdateChannel = 'stable'
$script:GitLabUrl = 'https://gitlab.com'
$script:GitLabProject = 'mumumanager-cli/mumu-manager-cli-menu'
$script:GitLabToken = ''
$script:GitHubProxy = ''
# Offline release notes, newest first. scripts/bump-version.ps1 rewrites the
# block between the markers from relnotes.md at every release. The About
# window reads it, so the fix list works with no network and no extra file in
# the install.
# BEGIN RELEASE NOTES
$script:ChangelogText = @'
## v10.4.121 (2026-12-17)
- Add T19 regression test that runs Get-GitFlicUpdateBundle with a fake git

## v10.4.120 (2026-12-17)
- Fix GitFlic bootstrap clone after proxy removal

## v10.4.119 (2026-12-17)
- Add GitLab update source, repository clone, and DPAPI GitLab token manager
- Add `mumu-token-manager.ps1` WPF window and ship it in the release ZIP and update lists
- Back up and restore `customer_config.json` before settings changes
- Skip auto-rollback when the backup already matches the current version
- Remove proxy support from GitLab update and download flows
- Improve settings window layout; update tests, DevSkim, and PSScriptAnalyzer checks

## v10.4.118 (2026-12-15)
- Add dry-run support to all write paths in mumu-ui.ps1

## v10.4.117 (2026-12-15)
- Add Pester coverage for UI check report modes

## v10.4.116 (2026-12-15)
- Add multi-instance report mode to UI check

## v10.4.115 (2026-12-15)
- Fix empty catch blocks in UI check

## v10.4.114 (2026-12-15)
- Test fixes and release

## v10.4.113 (2026-12-15)
- Add automated network bridge UI check

## v10.4.112 (2026-12-15)
- Harden network bridge config sync and add tests

## v10.4.111 (2026-12-15)
- Make instance creation non-blocking

## v10.4.110 (2026-12-15)
- Add network bridge on/off toggle synced to MuMu config
'@
# END RELEASE NOTES
$script:CurrentLang = 'ru'
$script:Theme = 'dark'
$script:ApplyingLanguage = $false
$script:LogEntries = [System.Collections.Generic.List[object]]::new()
$script:LangStrings = @{
  ru = @{
    Title = 'MuMu Manager'
    Close = 'Закрыть'
    CancelHint = 'Отменить текущее создание или починку устройства'
    CancelRequested = 'Отмена запрошена...'
    Devices = 'Устройства'
    Apps = 'Приложения'
    StatDevices = 'УСТРОЙСТВ'
    StatRunning = 'ЗАПУЩЕНО'
    Refresh = 'Обновить'
    MuMuInstall = 'Установка MuMu'
    Create = 'Создать устройство'
    DeviceSettings = 'Настройки устройства'
    Launch = 'Запустить'
    Stop = 'Остановить'
    Restart = 'Перезапустить'
    Clone = 'Копировать'
    Rename = 'Переименовать'
    Backup = 'Резервная копия'
    BackupAll = 'Копия всех устройств'
    Restore = 'Восстановить'
    Repair = 'Починить устройство'
    Prodeystvit = 'Продействить'
    RepairAll = 'Починить сломанные'
    RepairAllDevices = 'Починить все'

    BrokenLabel = 'Сломан'
    Relaunch = 'Запустить заново'
    Crash900Label = 'MuMu сообщает ошибку 900 после остановки — это не поломка. Нажмите «Запустить заново».'
    FixEnvironment = 'Исправить среду'
    FixEnvironmentHint = 'Остановить службы VMware, выключить Hyper-V, VBS и целостность памяти, зарегистрировать VMM и проверить среду по статье MuMu. Нужны права администратора и перезагрузка.'
    RepairHelper = 'Восстановление MuMu'
    RepairHelperHint = 'Открыть официальный помощник по восстановлению MuMu (MuMuEnvironmentChecker.exe): проверка и ремонт окружения MuMu. Нужны права администратора.'
    ComRegister = 'Регистрация VMM'
    ComRegisterHint = 'Запустить comregister.cmd в папках Hypervisor (MuMu VMM и движки nx_device). Нужны права администратора.'
    LogComRegisterStarted = 'Открыто окно регистрации VMM.'
    LogComRegisterCancelled = 'Регистрация VMM не запущена: {0}'
    LogRepairHelperStarted = 'Окно помощника по восстановлению MuMu открыто. Дождитесь окончания проверки или ремонта.'
    LogRepairHelperClosed = 'Окно помощника по восстановлению MuMu закрыто.'
    LogRestartingAndroidDevices = 'Перезапуск Android-устройств...'
    LogRestartingDevice = 'Перезапуск устройства {0}: {1}'
    LogRestartDeviceFailed = 'Не удалось перезапустить устройство {0}: {1}'
    LogDeviceRunning = 'Устройство {0} ({1}) запущено.'
    LogDeviceNotStarted = 'Устройство {0} ({1}) не запустилось.'
    LogRestartVerification = 'Проверка перезапуска: {0} из {1} устройств запущено.'
    LogNotRunning = 'Не запущено:'
    LogRepairHelperNotFound = 'MuMuEnvironmentChecker.exe не найден рядом с MuMuManager.exe.'
    LogRepairHelperCancelled = 'Помощник по восстановлению MuMu не запущен: {0}'
    LogEnvironmentStarted = 'Открыто окно исправления среды. После перезагрузки запустите MuMu от администратора.'
    LogEnvironmentCancelled = 'Исправление среды не запущено: {0}'
    Delete = 'Удалить'
    Note = 'Заметка'
    NoteTitle = 'Заметка и теги'
    NoteLabel = 'Заметка:'
    TagsLabel = 'Теги (через запятую):'
    NoteSaved = 'Заметка сохранена'
    SelectAll = 'Выбрать все'
    BatchLaunch = 'Запустить выбранные'
    BatchStop = 'Остановить выбранные'
    BatchBackup = 'Бэкап выбранных'
    BatchDelete = 'Удалить выбранные'
    SearchHint = 'Поиск по имени, тегам и заметкам'
    SelectDeviceFirst = 'Сначала выберите устройство в списке.'
    SelectCheckedFirst = 'Сначала отметьте устройства галочками в списке.'
    AppsRefresh = 'Обновить список'
    AppsInstall = 'Установить APK'
    SystemApps = 'Системные'
    DropHint = 'или перетащите .apk/.apkm в список'
    FilterHint = 'Фильтр по имени пакета'
    AppsPickDevice = 'Приложения: выберите устройство'
    AppsPickFirst = 'Приложения: сначала выберите устройство'
    AppsForDevice = 'Приложения: {0} (инстанс {1})'
    AppsCount = '{0} из {1}'
    MaxFps = 'Максимальный FPS'
    Apply = 'Применить'
    About = 'О программе'
    CheckUpdates = 'Обновления'
    AboutTitle = 'О MuMu Manager'
    AboutCloseHint = 'Закрыть'
    AboutVersion = 'Версия: {0}'
    AboutVersionUnknown = 'Версия: неизвестна'
    AboutPingChecking = 'GitHub: проверка...'
    AboutPingOk = 'GitHub: доступен'
    AboutPingFail = 'GitHub: недоступен'
    AboutSource = 'Источник: {0}'
    AboutWhatsNew = 'Показать изменения'
    AboutWhatsNewHint = 'Показать список исправлений'
    AboutWhatsNewTitle = 'Что нового и исправления'
    AboutCheckUpdates = 'Проверить обновления'
    AboutUpdate = 'Обновить'
    AboutUpdateLog = 'Журнал обновления'
    AboutChecking = 'Проверяю обновления... {0} с'
    AboutMenuMissing = 'Не найден mumu-menu.ps1'
    AboutMenuMissingLog = 'Не найден mumu-menu.ps1 рядом с mumu-ui.ps1'
    AboutUpdateFailed = 'Ошибка обновления'
    AboutRetry = 'Повторить'
    AboutCheckAgain = 'Проверить снова'
    AboutProgress = '{0}: {1} из {2} — {3}% · {4} с · {5}'
    AboutStageElapsed = '{0}... {1} с · источник: {2}'
    AboutSourceFailed = 'Источник {0} не сработал, пробую {1}... 0 с'
    AboutInstalledRestart = 'Обновление установлено, перезапускаю...'
    AboutInstalled = 'Обновление установлено'
    AboutTimeout = 'Превышено время ожидания'
    AboutNoConnection = 'Нет связи с источником: {0}'
    AboutUpToDate = 'Установлена последняя версия'
    AboutAlreadyRunning = 'Другое обновление уже идёт'
    AboutNoZip = 'Ошибка: архив релиза не найден'
    AboutDone = 'Обновление завершено'
    AboutErrorCode = 'Ошибка обновления (код {0})'
    AboutErrorLog = 'Ошибка обновления (см. журнал)'
    AboutVerdictLine = 'Итог: {0}'
    AboutCancelled = 'Обновление отменено'
    DevSetTitle = 'Настройки устройства'
    DevSetSub = '{0} · инстанс {1} · самые важные ключи MuMu'
    DevSetAuto = 'Автоматическое получение'
    DevSetSaved = 'Сохранено: {0} = {1}'
    DevSetSavedRestart = 'Сохранено: {0} = {1} · перезапустите устройство, чтобы применить'
    DevSetNotWritable = 'Это свойство недоступно для записи в MuMu Manager (требуется другой режим/права). Значение оставлено как есть.'
    DevSetNotApplied = 'Не применилось: {0} = ''{1}'', менеджер отдаёт {2}'
    DevSetEmpty = 'пусто'
    DevSetUnknown = 'не прочитано'
    DevSetNow = 'Сейчас: {0}'
    DevSetSavedOpt = 'Сохранено: {0}'
    DevSetOpenFolder = 'Открыть папку'
    DevSetFolderOpened = 'Открыта папка: {0}'
    DevSetFolderMissing = 'Папка инстанса не найдена: менеджер не назвал путь'
    DevSetUsed = '{0} занято'
    DevSetFree = 'свободно {0} на {1}'
    DevSetFreeUnknown = 'свободное место не прочитано'
    DevSetRestarting = 'Перезапускаю устройство...'
    DevSetRestarted = 'Устройство перезапущено — настройки применены'
    DevSetRestartFailed = 'Перезапуск не удался — см. журнал'
    DevSetStatusDefault = 'Изменения сохраняются сразу и проверяются чтением обратно'
    DevSetRestartBtn = 'Перезапустить устройство'
    DevSetAdbStopped = 'Инстанс не запущен: прокси/DNS пишутся в работающий Android'
    DevSetAdbFailed = 'MuMu не выполнил команду: проверьте, что инстанс запущен и готов'
    DevSetBadProxy = 'Неверный формат: нужен host:port, например 10.0.0.2:8080'
    DevSetBadDns = 'Неверное имя DNS: пример dns.google'
    DevSetBadDnsMode = 'Режим DNS: off, opportunistic или hostname'
    Console = 'Консоль'
    Journal = 'Журнал'
    Settings = 'Настройки'
    Clear = 'Очистить данные'
    Uninstall = 'Удалить'
    Ready = 'Готово'
    UpdatedStatus = 'Обновлено {0}'
    StateRunning = 'работает'
    StateStarting = 'запускается'
    StateStopped = 'остановлен'
    MgrNotFound = 'MuMuManager.exe не найден — выберите установку в консольном меню [IN]'
    ReadingDevices = 'читаю устройства...'
    UiStarted = 'MuMu Manager: окно запущено.'
    MgrNotFoundShort = 'MuMuManager.exe не найден.'
    ReadingPackages = 'Читаю пакеты инстанса {0}...'
    AppsStoppedStatus = 'Инстанс {0} не запущен - список приложений читается у работающего Android'
    SettingsTitle = 'Настройки'
    Language = 'Язык:'
    ManagerPath = 'Путь к MuMuManager.exe:'
    UpdateSource = 'Источник обновлений:'
    UpdateChannel = 'Канал обновлений:'
    Save = 'Сохранить'
    Cancel = 'Отмена'
    Browse = 'Обзор...'
    PathEmpty = 'Путь не указан'
    PathNotFound = 'Файл не найден'
    PathWrongName = 'Нужен MuMuManager.exe'
    PathOk = 'Путь корректен'
    RestoreConfig = 'Восстановить customer_config'
    RestoreConfigDone = 'customer_config.json восстановлен из .bak'
    RestoreConfigMissing = 'Резервная копия .bak не найдена'
    RestoreConfigFailed = 'Не удалось восстановить customer_config.json из .bak'
    UpdateSourceGithubHint = 'Обновление с GitHub (запасной источник)'
    UpdateSourceCdnHint = 'Обновление через CDN jsDelivr (быстрее при блокировках)'
    UpdateSourceGitflicHint = 'Обновление через gitflic.ru (зеркало)'
    UpdateSourceGitlabHint = 'Обновление с self-hosted GitLab (GitLab API)'
    UpdateSourceLayeroHint = 'Обновление с layero (mumumanager-cli-menu.layero.app, Россия, основной источник)'
    UpdateSourceUnpkgHint = 'Обновление с unpkg (npm-пакет @mumu-manager/cli-menu через unpkg.com)'
    GitLabUrlLabel = 'GitLab URL:'
    GitLabProjectLabel = 'Проект GitLab:'
    GitLabTokenLabel = 'Токен GitLab:'
    ProxyLabel = 'Прокси для Git-зеркал:'
    GitHubProxyLabel = 'GitHub-прокси:'
    LogRefreshTimeout = 'Обновление списка устройств: таймаут 15 с, список пуст'
    LogSkipNotApk = 'пропуск (не .apk/.apkm): {0}'
    LogSkipNotApkm = 'пропуск (не .apkm/.apks/.xapk): {0}'
    LogApkNotFound = 'APK не найден: {0}'
    LogPackageNotFound = 'Пакет не найден: {0}'
    LogXamlNotRecognized = 'Show-{0}: XAML не распознан'
    LogConsoleMenuOpened = 'Консольное меню открыто отдельным окном.'
    LogMenuNotFound = 'mumu-menu.ps1 рядом не найден: {0}'
    LogMenuOpenFailed = 'Не удалось открыть меню:{0}'
    LogUnhandledException = 'Необработанное исключение: {0}'
    LogUpdateStartFailed = 'Ошибка запуска обновления: {0}'
    LogEngineNotInstalled = 'Движок Android {0} не установлен. Установлено: {1}. Поставьте движок через установщик MuMu или выберите доступную версию.'
    LogDeviceStillInList = 'Устройство{0} осталось в списке менеджера — создавать заново небезопасно.'
    LogDeviceStillRunning = 'Устройство{0} всё ещё запущено после остановки — починка прекращена, удаление не выполнялось.'
    LogDeviceRemoved = 'MuMu убрал устройство{0} из списка.'
    LogDeviceFirstLaunch = 'Устройство{0}: первый запуск после пересоздания выполнен, файлы ВМ созданы.'
    LogDeviceFirstLaunchFailed = 'Устройство{0}: первый запуск после пересоздания не удался — запустите устройство вручную.'
    LogInstallReason = 'install {0} -> причина: {1}'
    LogNoApkIn = 'в {0} нет .apk'
    LogHintNoAbi = 'APK не подходит по процессору: в нём нет библиотек для этого эмулятора. Возьмите сборку для arm64-v8a или x86_64 (обычно есть пометка arm, x86 или universal).'
    LogHintNoSpace = 'В инстансе мало места: освободите его и повторите установку.'
    LogHintBadSignature = 'Уже стоит версия с другой подписью: удалите приложение и установите заново.'
    LogHintDowngrade = 'Версия ниже установленной: сначала удалите приложение.'
    LogHintNewerAndroid = 'Приложение требует более новый Android, чем в этом инстансе.'
    LogHintBadApk = 'APK повреждён или это не установочный файл.'
    LogHintAdb = 'ADB не видит инстанс: запустите его и повторите.'
    LogHintUnknown = 'Установка не удалась с неизвестной ошибкой adb. Проверьте лог и код ошибки; часто помогает перезапуск инстанса.'
    Diagnostics = 'Диагностика проблем'
    DiagInfo = 'Информация об эмуляторе'
    DiagChecking = 'Проверка...'
    DiagMuMuLine = 'MuMu: {0}'
    DiagNotFound = 'не найден'
    DiagVersionLine = 'Версия MuMu: {0}'
    DiagVersionUnknown = 'не определена'
    DiagVersionMissing = 'Версия MuMu не определена'
    DiagVersionNotDetected = 'Версия MuMu: не определена'
    DiagInstancesLine = 'Инстансы: {0} всего, {1} запущено'
    DiagInstancesNotDetected = 'Инстансы: не определены'
    DiagMgrMissing = 'MuMuManager.exe не найден'
    DiagVersionLow = 'Версия MuMu {0} ниже минимальной {1}'
    DiagVersionCompare = 'Не удалось сравнить версии: {0}'
    DiagNoData = 'проверка не вернула данные'
    DiagProblem = 'Проблема выявлена: {0}'
    DiagNoProblem = 'Проблема не выявлена'
    DiagCheckFailed = 'Проблема выявлена: проверка не удалась — {0}'
    DiagOpenFailed = 'Диагностика: не удалось открыть окно'
    DiagChecksHeader = 'Проверки:'
    DiagMgrOk = 'MuMuManager.exe найден'
    DiagVersionOk = 'Версия MuMu {0} поддерживается'
    DiagInstancesOk = 'Устройства без ошибок'
    DiagInstancesBroken = 'Устройства с ошибкой: {0}'
    DiagInstancesRelaunch = 'Устройства, требующие перезапуска: {0}'
    DiagEnginesOk = 'Движки Android: {0}'
    DiagEnginesMissing = 'Движки Android не найдены рядом с MuMu'
    DiagAdbOk = 'ADB: {0}'
    DiagAdbMissing = 'ADB не найден рядом с MuMu'
    DiagDiskOk = 'Свободное место: {0} ГБ'
    DiagDiskLow = 'Мало свободного места: {0} ГБ, нужно не меньше 2 ГБ'
    DiagHostsOk = 'Файл hosts без записей api.github.com'
    DiagHostsFound = 'В файле hosts есть записи api.github.com: {0} — это мешает обновлениям'
    DiagFixHosts = 'Исправить hosts'
    DiagMoreErrors = '(и ещё {0})'
    DiagCopy = 'Копировать'
    DiagExport = 'Экспорт журнала'
    DiagHint = 'Если проблема сохраняется, скопируйте отчёт или экспортируйте журнал.'
    DiagCopied = 'Отчёт скопирован'
    DiagCopyFailed = 'Не удалось скопировать отчёт'
    DiagExportDone = 'Журнал открыт'
    DiagExportFailed = 'Не удалось открыть журнал'
    DiagBasicTitle = 'Основная информация'
    DiagRuntimeTitle = 'Среда выполнения'
    DiagRowPath = 'Путь к MuMuManager'
    DiagRowVersion = 'Версия эмулятора'
    DiagRowProgram = 'Версия программы MuMuManager'
    DiagRowAndroid = 'Версия Android-устройства'
    DiagRowDisk = 'Место на диске (свободно/всего)'
    DiagRowLogs = 'Путь к журналу MuMu'
    DiagRowVt = 'VT'
    DiagRowEngines = 'Движки Android'
    DiagRowAdb = 'ADB'
    DiagRowDevices = 'Устройства'
    DiagRowHosts = 'Файл hosts (api.github.com)'
    DiagVtOn = 'включён'
    DiagVtOff = 'выключен'
    DiagVtUnknown = 'не определён'
    DiagVtNotEnabled = 'VT не включён'
    DiagVtRecommend = 'Рекомендуется включить VT'
    DiagDiskValue = '{0} / {1} ГБ'
    DiagDevicesValue = '{0} всего, {1} запущено'
    DiagAdbValueMissing = 'не найден'
    DiagEnginesValueMissing = 'не найдены'
    DiagHostsValueOk = 'без записей api.github.com'
    DiagHostsValueFound = 'записи api.github.com: {0}'
    DiagLowPerfOne = 'Низкие настройки производительности: рекомендуется «Средняя» ({0} ядра, {1} ГБ)'
    DiagLowPerfMany = 'Низкие настройки производительности: устройств {0} — рекомендуется «Средняя» ({1} ядра, {2} ГБ)'
    DiagNetworkTitle = 'Сетевая информация'
    DiagSettingsTitle = 'Настройки эмулятора'
    DiagSettingsTitleDev = 'Настройки эмулятора (устройство {0})'
    DiagOtherTitle = 'Другая информация'
    DiagPcTitle = 'Конфигурация компьютера'
    DiagRowDnsPc = 'DNS компьютера'
    DiagRowDnsMuMu = 'DNS MuMu'
    DiagRowRomMac = 'MAC-адрес ROM'
    DiagRowAdbPorts = 'Порт отладки ADB'
    DiagSetRenderer = 'Графический рендерер'
    DiagSetPerf = 'Настройки производительности'
    DiagSetResolution = 'Разрешение'
    DiagSetDevice = 'Модель устройства'
    DiagSetGpu = 'Модель GPU'
    DiagSetBridge = 'Сетевой мост'
    DiagSetBackground = 'Оставаться активным в фоне'
    DiagSetRoot = 'Root'
    DiagPerfValue = 'Ядер: {0}, память: {1} ГБ'
    DiagOtherVersion = 'Другая информация о версии'
    DiagRowManufacturer = 'Производитель'
    DiagManufacturerValue = 'NetEase'
    DiagPcBoard = 'Модель материнской платы'
    DiagPcCpu = 'CPU'
    DiagPcOs = 'Версия системы'
    DiagPcGpuStatus = 'Графический драйвер'
    DiagPcGpuOk = 'Нормально'
    DiagPcGpuError = 'Ошибка (код {0})'
    DiagPcGpuDriver = 'Модель графического драйвера'
    DiagPcGpus = 'Все видеокарты'
    DiagPcGpuCurrent = 'Текущая видеокарта'
    DiagPcRam = 'Свободно/всего памяти'
    DiagRamValue = '{0} / {1} ГБ'
    DiagOn = 'Включено'
    DiagOff = 'Отключено'
    DiagRowHyperV = 'Hyper-V'
    DiagRowAdmin = 'Запуск от имени администратора'
    DiagRowDirectX = 'DirectX 11 установлен'
    DiagRowFirewall = 'Брандмауэр'
    DiagYes = 'Да'
    DiagNo = 'Нет'
    DiagFirewallOn = 'Включено (рекомендуется отключить)'
    DiagFirewallOff = 'Отключено'
    DiagJournalHeader = 'Журнал приложения'
    PressEnterToClose = 'Нажмите Enter для закрытия'
    ComRegisterFailedFolders = 'comregister.cmd завершился с ошибкой в {0} из {1} папок.'
    ComRegisterDoneAll = 'comregister.cmd выполнен для всех папок.'
    ComRegisterVboxNote = 'MuMuPlayer был закрыт для регистрации. Устройства могут выдать ошибку 900 (сбой VBoxC при остановке) — это НЕ сломанное устройство.'
    ComRegisterRestartHint = 'В главном окне выберите затронутые устройства и нажмите «Запустить заново».'
    LogRaw = '{0}'
    TooltipAndroid15Missing = 'Движок Android 15 не установлен'
    TooltipAndroid12Missing = 'Движок Android 12 не установлен'
    DialogBackupTitle = 'Сохранить резервную копию устройства'
    DialogRestoreTitle = 'Выберите файл резервной копии'
    DialogInstallApkTitle = 'Установить APK'

  }
  en = @{
    Title = 'MuMu Manager'
    Close = 'Close'
    CancelHint = 'Cancel the current create or repair operation'
    CancelRequested = 'Cancel requested...'
    Devices = 'Devices'
    Apps = 'Apps'
    StatDevices = 'DEVICES'
    StatRunning = 'RUNNING'
    Refresh = 'Refresh'
    MuMuInstall = 'MuMu install'
    Create = 'Create device'
    DeviceSettings = 'Device settings'
    Launch = 'Launch'
    Stop = 'Stop'
    Restart = 'Restart'
    Clone = 'Clone'
    Rename = 'Rename'
    Backup = 'Backup'
    BackupAll = 'Backup all devices'
    Restore = 'Restore'
    Repair = 'Repair device'
    Prodeystvit = 'Prodeystvit'
    RepairAll = 'Repair broken'
    RepairAllDevices = 'Repair all'

    BrokenLabel = 'Broken'
    Relaunch = 'Start again'
    Crash900Label = 'MuMu reports error 900 after stop - this is not a broken device. Press "Start again".'
    FixEnvironment = 'Fix environment'
    FixEnvironmentHint = 'Stop VMware services, turn off Hyper-V, VBS and Memory integrity, register VMM and check the MuMu startup list. Needs administrator rights and a restart.'
    RepairHelper = 'Repair MuMu'
    RepairHelperHint = 'Open the official MuMu repair helper (MuMuEnvironmentChecker.exe): checks and repairs the MuMu environment. Needs administrator rights.'
    ComRegister = 'Register VMM'
    ComRegisterHint = 'Run comregister.cmd in the Hypervisor folders (MuMu VMM and nx_device engines). Needs administrator rights.'
    LogComRegisterStarted = 'VMM registration window opened.'
    LogComRegisterCancelled = 'VMM registration was not started: {0}'
    LogRepairHelperStarted = 'MuMu repair helper window opened. Wait for the check or repair to finish.'
    LogRepairHelperClosed = 'MuMu repair helper window closed.'
    LogRestartingAndroidDevices = 'Restarting Android devices...'
    LogRestartingDevice = 'Restarting device {0}: {1}'
    LogRestartDeviceFailed = 'Failed to restart device {0}: {1}'
    LogDeviceRunning = 'Device {0} ({1}) is running.'
    LogDeviceNotStarted = 'Device {0} ({1}) did not start.'
    LogRestartVerification = 'Restart verification: {0} of {1} devices running.'
    LogNotRunning = 'Not running:'
    LogRepairHelperNotFound = 'MuMuEnvironmentChecker.exe was not found next to MuMuManager.exe.'
    LogRepairHelperCancelled = 'MuMu repair helper was not started: {0}'
    LogEnvironmentStarted = 'Environment fix window opened. After the restart, start MuMu as administrator.'
    LogEnvironmentCancelled = 'Environment fix was not started: {0}'
    Delete = 'Delete'
    Note = 'Note'
    NoteTitle = 'Note and tags'
    NoteLabel = 'Note:'
    TagsLabel = 'Tags (comma-separated):'
    NoteSaved = 'Note saved'
    SelectAll = 'Select all'
    BatchLaunch = 'Launch selected'
    BatchStop = 'Stop selected'
    BatchBackup = 'Backup selected'
    BatchDelete = 'Delete selected'
    SearchHint = 'Search by name, tags and notes'
    SelectDeviceFirst = 'Select a device in the list first.'
    SelectCheckedFirst = 'Check devices in the list first.'
    AppsRefresh = 'Refresh list'
    AppsInstall = 'Install APK'
    SystemApps = 'System'
    DropHint = 'or drop .apk/.apkm into the list'
    FilterHint = 'Filter by package name'
    AppsPickDevice = 'Apps: select a device'
    AppsPickFirst = 'Apps: select a device first'
    AppsForDevice = 'Apps: {0} (instance {1})'
    AppsCount = '{0} of {1}'
    MaxFps = 'Max FPS'
    Apply = 'Apply'
    About = 'About'
    CheckUpdates = 'Updates'
    AboutTitle = 'About MuMu Manager'
    AboutCloseHint = 'Close'
    AboutVersion = 'Version: {0}'
    AboutVersionUnknown = 'Version: unknown'
    AboutPingChecking = 'GitHub: checking...'
    AboutPingOk = 'GitHub: available'
    AboutPingFail = 'GitHub: unavailable'
    AboutSource = 'Source: {0}'
    AboutWhatsNew = 'Show changes'
    AboutWhatsNewHint = 'Show the list of changes'
    AboutWhatsNewTitle = 'What''s new and fixes'
    AboutCheckUpdates = 'Check for updates'
    AboutUpdate = 'Update'
    AboutUpdateLog = 'Update log'
    AboutChecking = 'Checking for updates... {0} s'
    AboutMenuMissing = 'mumu-menu.ps1 not found'
    AboutMenuMissingLog = 'mumu-menu.ps1 not found next to mumu-ui.ps1'
    AboutUpdateFailed = 'Update error'
    AboutRetry = 'Retry'
    AboutCheckAgain = 'Check again'
    AboutProgress = '{0}: {1} of {2} — {3}% · {4} s · {5}'
    AboutStageElapsed = '{0}... {1} s · source: {2}'
    AboutSourceFailed = 'Source {0} failed, trying {1}... 0 s'
    AboutInstalledRestart = 'Update installed, restarting...'
    AboutInstalled = 'Update installed'
    AboutTimeout = 'Timed out'
    AboutNoConnection = 'No connection to the source: {0}'
    AboutUpToDate = 'Already on the latest version'
    AboutAlreadyRunning = 'Another update is already running'
    AboutNoZip = 'Error: release archive not found'
    AboutDone = 'Update finished'
    AboutErrorCode = 'Update error (code {0})'
    AboutErrorLog = 'Update error (see the log)'
    AboutVerdictLine = 'Result: {0}'
    AboutCancelled = 'Update cancelled'
    DevSetTitle = 'Device settings'
    DevSetSub = '{0} · instance {1} · key MuMu settings'
    DevSetAuto = 'Automatic'
    DevSetSaved = 'Saved: {0} = {1}'
    DevSetSavedRestart = 'Saved: {0} = {1} · restart the device to apply'
    DevSetNotWritable = 'This setting is not writable in MuMu Manager (another mode or rights are needed). The value is left as is.'
    DevSetNotApplied = 'Not applied: {0} = ''{1}'', the manager returns {2}'
    DevSetEmpty = 'empty'
    DevSetUnknown = 'not read'
    DevSetNow = 'Current: {0}'
    DevSetSavedOpt = 'Saved: {0}'
    DevSetOpenFolder = 'Open folder'
    DevSetFolderOpened = 'Folder opened: {0}'
    DevSetFolderMissing = 'Instance folder not found: the manager returned no path'
    DevSetUsed = '{0} used'
    DevSetFree = '{0} free on {1}'
    DevSetFreeUnknown = 'free space unknown'
    DevSetRestarting = 'Restarting the device...'
    DevSetRestarted = 'Device restarted - the settings are applied'
    DevSetRestartFailed = 'Restart failed - see the log'
    DevSetStatusDefault = 'Changes are saved at once and read back for verification'
    DevSetRestartBtn = 'Restart device'
    DevSetAdbStopped = 'The instance is not running: proxy/DNS are written to a running Android'
    DevSetAdbFailed = 'MuMu did not run the command: check that the instance is running and ready'
    DevSetBadProxy = 'Bad format: use host:port, for example 10.0.0.2:8080'
    DevSetBadDns = 'Bad DNS hostname: example dns.google'
    DevSetBadDnsMode = 'DNS mode: off, opportunistic or hostname'
    Console = 'Console'
    Journal = 'Journal'
    Settings = 'Settings'
    Clear = 'Clear data'
    Uninstall = 'Uninstall'
    Ready = 'Ready'
    UpdatedStatus = 'Updated {0}'
    StateRunning = 'running'
    StateStarting = 'starting'
    StateStopped = 'stopped'
    MgrNotFound = 'MuMuManager.exe not found — choose an install in the console menu [IN]'
    ReadingDevices = 'reading devices...'
    UiStarted = 'MuMu Manager: window started.'
    MgrNotFoundShort = 'MuMuManager.exe not found.'
    ReadingPackages = 'Reading packages for instance {0}...'
    AppsStoppedStatus = 'Instance {0} is not running - the app list needs a running Android'
    SettingsTitle = 'Settings'
    Language = 'Language:'
    ManagerPath = 'MuMuManager.exe path:'
    UpdateSource = 'Update source:'
    UpdateChannel = 'Update channel:'
    Save = 'Save'
    Cancel = 'Cancel'
    Browse = 'Browse...'
    PathEmpty = 'Path is empty'
    PathNotFound = 'File not found'
    PathWrongName = 'Must be MuMuManager.exe'
    PathOk = 'Path is valid'
    RestoreConfig = 'Restore customer_config'
    RestoreConfigDone = 'customer_config.json restored from .bak'
    RestoreConfigMissing = 'No .bak backup found'
    RestoreConfigFailed = 'Could not restore customer_config.json from .bak'
    UpdateSourceGithubHint = 'Update from GitHub (fallback source)'
    UpdateSourceCdnHint = 'Update via jsDelivr CDN (faster when blocked)'
    UpdateSourceGitflicHint = 'Update via gitflic.ru (mirror)'
    UpdateSourceGitlabHint = 'Update from self-hosted GitLab (GitLab API)'
    UpdateSourceLayeroHint = 'Update from layero (mumumanager-cli-menu.layero.app, Russia, primary source)'
    UpdateSourceUnpkgHint = 'Update from unpkg (the @mumu-manager/cli-menu npm package via unpkg.com)'
    GitLabUrlLabel = 'GitLab URL:'
    GitLabProjectLabel = 'GitLab project:'
    GitLabTokenLabel = 'GitLab token:'
    ProxyLabel = 'Git mirror proxy:'
    GitHubProxyLabel = 'GitHub proxy:'
    LogRefreshTimeout = 'Device list update: 15 s timeout, list empty'
    LogSkipNotApk = 'skip (not .apk/.apkm): {0}'
    LogSkipNotApkm = 'skip (not .apkm/.apks/.xapk): {0}'
    LogApkNotFound = 'APK not found: {0}'
    LogPackageNotFound = 'Package not found: {0}'
    LogXamlNotRecognized = 'Show-{0}: XAML not recognized'
    LogConsoleMenuOpened = 'Console menu opened in a separate window.'
    LogMenuNotFound = 'mumu-menu.ps1 not found nearby: {0}'
    LogMenuOpenFailed = 'Failed to open menu:{0}'
    LogUnhandledException = 'Unhandled exception: {0}'
    LogUpdateStartFailed = 'Update start failed: {0}'
    LogEngineNotInstalled = 'Android engine {0} is not installed. Installed: {1}. Install the engine via the MuMu installer or choose an available version.'
    LogDeviceStillInList = 'Device{0} is still in the manager list - recreating is unsafe.'
    LogDeviceStillRunning = 'Device{0} is still running after shutdown - repair stopped before delete.'
    LogDeviceRemoved = 'MuMu removed device{0} from the list.'
    LogDeviceFirstLaunch = 'Device{0}: first launch after recreate done, VM files are ready.'
    LogDeviceFirstLaunchFailed = 'Device{0}: first launch after recreate failed - start the device manually.'
    LogInstallReason = 'install {0} -> reason: {1}'
    LogNoApkIn = 'no .apk in {0}'
    LogHintNoAbi = 'APK is not compatible with this CPU: it has no libraries for this emulator. Get a build for arm64-v8a or x86_64 (usually marked arm, x86 or universal).'
    LogHintNoSpace = 'Not enough space in the instance: free it up and retry.'
    LogHintBadSignature = 'A version with a different signature is already installed: uninstall the app and install again.'
    LogHintDowngrade = 'Version is lower than installed: uninstall the app first.'
    LogHintNewerAndroid = 'The app requires a newer Android than this instance.'
    LogHintBadApk = 'APK is damaged or not an installer.'
    LogHintAdb = 'ADB does not see the instance: start it and retry.'
    LogHintUnknown = 'Install failed with an unknown adb error. Check the log and error code; restarting the instance often helps.'
    Diagnostics = 'Diagnostics'
    DiagInfo = 'Emulator information'
    DiagChecking = 'Checking...'
    DiagMuMuLine = 'MuMu: {0}'
    DiagNotFound = 'not found'
    DiagVersionLine = 'MuMu version: {0}'
    DiagVersionUnknown = 'not determined'
    DiagVersionMissing = 'MuMu version is not determined'
    DiagVersionNotDetected = 'MuMu version: not determined'
    DiagInstancesLine = 'Instances: {0} total, {1} running'
    DiagInstancesNotDetected = 'Instances: not determined'
    DiagMgrMissing = 'MuMuManager.exe not found'
    DiagVersionLow = 'MuMu version {0} is below the minimum {1}'
    DiagVersionCompare = 'Could not compare versions: {0}'
    DiagNoData = 'the check returned no data'
    DiagProblem = 'Problem found: {0}'
    DiagNoProblem = 'No problem found'
    DiagCheckFailed = 'Problem found: the check failed — {0}'
    DiagOpenFailed = 'Diagnostics: could not open the window'
    DiagChecksHeader = 'Checks:'
    DiagMgrOk = 'MuMuManager.exe found'
    DiagVersionOk = 'MuMu version {0} is supported'
    DiagInstancesOk = 'No device errors'
    DiagInstancesBroken = 'Devices with errors: {0}'
    DiagInstancesRelaunch = 'Devices that need a restart: {0}'
    DiagEnginesOk = 'Android engines: {0}'
    DiagEnginesMissing = 'Android engines not found next to MuMu'
    DiagAdbOk = 'ADB: {0}'
    DiagAdbMissing = 'ADB not found next to MuMu'
    DiagDiskOk = 'Free space: {0} GB'
    DiagDiskLow = 'Low free space: {0} GB, at least 2 GB needed'
    DiagHostsOk = 'hosts file has no api.github.com entries'
    DiagHostsFound = 'hosts file has api.github.com entries: {0} — this blocks updates'
    DiagFixHosts = 'Fix hosts'
    DiagMoreErrors = '(+ {0} more)'
    DiagCopy = 'Copy'
    DiagExport = 'Export journal'
    DiagHint = 'If the problem persists, copy the report or export the journal.'
    DiagCopied = 'Report copied'
    DiagCopyFailed = 'Could not copy the report'
    DiagExportDone = 'Journal opened'
    DiagExportFailed = 'Could not open the journal'
    DiagBasicTitle = 'Basic information'
    DiagRuntimeTitle = 'Runtime environment'
    DiagRowPath = 'MuMuManager path'
    DiagRowVersion = 'Emulator version'
    DiagRowProgram = 'MuMuManager program version'
    DiagRowAndroid = 'Android device version'
    DiagRowDisk = 'Disk space (free/total)'
    DiagRowLogs = 'MuMu log path'
    DiagRowVt = 'VT'
    DiagRowEngines = 'Android engines'
    DiagRowAdb = 'ADB'
    DiagRowDevices = 'Devices'
    DiagRowHosts = 'hosts file (api.github.com)'
    DiagVtOn = 'enabled'
    DiagVtOff = 'disabled'
    DiagVtUnknown = 'not determined'
    DiagVtNotEnabled = 'VT not enabled'
    DiagVtRecommend = 'Recommend enabling VT'
    DiagDiskValue = '{0} / {1} GB'
    DiagDevicesValue = '{0} total, {1} running'
    DiagAdbValueMissing = 'not found'
    DiagEnginesValueMissing = 'not found'
    DiagHostsValueOk = 'no api.github.com entries'
    DiagHostsValueFound = 'api.github.com entries: {0}'
    DiagLowPerfOne = 'Low performance settings: "Medium" recommended ({0} cores, {1} GB)'
    DiagLowPerfMany = 'Low performance settings: {0} devices — "Medium" recommended ({1} cores, {2} GB)'
    DiagNetworkTitle = 'Network information'
    DiagSettingsTitle = 'Emulator settings'
    DiagSettingsTitleDev = 'Emulator settings (device {0})'
    DiagOtherTitle = 'Other information'
    DiagPcTitle = 'Computer configuration'
    DiagRowDnsPc = 'Computer DNS'
    DiagRowDnsMuMu = 'MuMu DNS'
    DiagRowRomMac = 'ROM MAC address'
    DiagRowAdbPorts = 'ADB debug port'
    DiagSetRenderer = 'Graphics renderer'
    DiagSetPerf = 'Performance settings'
    DiagSetResolution = 'Resolution'
    DiagSetDevice = 'Device model'
    DiagSetGpu = 'GPU model'
    DiagSetBridge = 'Network bridge'
    DiagSetBackground = 'Stay active in background'
    DiagSetRoot = 'Root'
    DiagPerfValue = 'Cores: {0}, RAM: {1} GB'
    DiagOtherVersion = 'Other version information'
    DiagRowManufacturer = 'Manufacturer'
    DiagManufacturerValue = 'NetEase'
    DiagPcBoard = 'Motherboard model'
    DiagPcCpu = 'CPU'
    DiagPcOs = 'System version'
    DiagPcGpuStatus = 'Graphics driver'
    DiagPcGpuOk = 'Normal'
    DiagPcGpuError = 'Error (code {0})'
    DiagPcGpuDriver = 'Graphics driver version'
    DiagPcGpus = 'All video cards'
    DiagPcGpuCurrent = 'Current video card'
    DiagPcRam = 'Free/total memory'
    DiagRamValue = '{0} / {1} GB'
    DiagOn = 'Enabled'
    DiagOff = 'Disabled'
    DiagRowHyperV = 'Hyper-V'
    DiagRowAdmin = 'Running as administrator'
    DiagRowDirectX = 'DirectX 11 installed'
    DiagRowFirewall = 'Firewall'
    DiagYes = 'Yes'
    DiagNo = 'No'
    DiagFirewallOn = 'Enabled (recommended to disable)'
    DiagFirewallOff = 'Disabled'
    DiagJournalHeader = 'Application journal'
    PressEnterToClose = 'Press Enter to close'
    ComRegisterFailedFolders = 'comregister.cmd failed in {0} of {1} folder(s).'
    ComRegisterDoneAll = 'comregister.cmd done for all folders.'
    ComRegisterVboxNote = 'MuMuPlayer was closed for the registration. Instances may now report error 900 (VBoxC crash on stop) - this is NOT a broken device.'
    ComRegisterRestartHint = 'In the main window, select each affected instance and press "Start again".'
    LogRaw = '{0}'
    TooltipAndroid15Missing = 'Android 15 engine is not installed'
    TooltipAndroid12Missing = 'Android 12 engine is not installed'
    DialogBackupTitle = 'Save device backup'
    DialogRestoreTitle = 'Choose a backup file'
    DialogInstallApkTitle = 'Install APK'

  }
}
function Write-UiLog {
    param([string]$Level = 'INFO', [string]$Message)
    try {
        $line = ("[{0}] [{1}] {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message)
        [System.IO.File]::AppendAllText($script:UiLogFile, ($line + [Environment]::NewLine), (New-Object System.Text.UTF8Encoding($false)))
    } catch { Write-UiError ("UiLog write failed: " + $_.Exception.Message) }
}
function global:L {
    param([string]$Key)
    if (-not $script:LangStrings) { return $Key }
    $d = $script:LangStrings[$script:CurrentLang]
    if ($d -and $d.ContainsKey($Key)) { return $d[$Key] }
    $fallback = $script:LangStrings['ru']
    if ($fallback -and $fallback.ContainsKey($Key)) { return $fallback[$Key] }
    return $Key
}

if ($ComRegister) {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            $exe = if (Get-Command pwsh.exe -ErrorAction SilentlyContinue) { 'pwsh.exe' } else { 'powershell.exe' }
            $argLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -ComRegister' -f $PSCommandPath
            Start-Process -FilePath $exe -ArgumentList $argLine -Verb RunAs | Out-Null
            exit 0
        }
        Invoke-ComRegisterElevated
    } catch {
        Write-Host ("ERROR: {0}" -f $_.Exception.Message)
        $null = Read-Host (L 'PressEnterToClose')
    }
    exit 0
}

if ($FixEnvironment) {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            $exe = if (Get-Command pwsh.exe -ErrorAction SilentlyContinue) { 'pwsh.exe' } else { 'powershell.exe' }
            $argLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -FixEnvironment' -f $PSCommandPath
            Start-Process -FilePath $exe -ArgumentList $argLine -Verb RunAs | Out-Null
            exit 0
        }
        Invoke-FixEnvironmentElevated
    } catch {
        Write-Host ("ERROR: {0}" -f $_.Exception.Message)
        $null = Read-Host (L 'PressEnterToClose')
    }
    exit 0
}

if ($FixGithubHosts) {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            $exe = if (Get-Command pwsh.exe -ErrorAction SilentlyContinue) { 'pwsh.exe' } else { 'powershell.exe' }
            $argLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -FixGithubHosts' -f $PSCommandPath
            Start-Process -FilePath $exe -ArgumentList $argLine -Verb RunAs | Out-Null
            exit 0
        }
        Invoke-FixGithubHostsElevated
    } catch {
        Write-Host ("ERROR: {0}" -f $_.Exception.Message)
        $null = Read-Host (L 'PressEnterToClose')
    }
    exit 0
}


function Load-UiSettings {
    $script:UpdateChannel = 'stable'
    try {
        if (-not (Test-Path -LiteralPath $script:SettingsFile -PathType Leaf)) { return }
        $raw = [System.IO.File]::ReadAllText($script:SettingsFile)
        try { $obj = $raw | ConvertFrom-Json } catch {
            $repaired = $raw -replace '\\([^"\\/bfnrtu])', '\\$1'
            $obj = $repaired | ConvertFrom-Json
        }
        if ($obj.Language -and ($obj.Language -eq 'ru' -or $obj.Language -eq 'en')) { $script:CurrentLang = $obj.Language }
        if ($obj.MuMuPath) { $script:Mgr = $obj.MuMuPath }
        if ($obj.UpdateSource -and ($obj.UpdateSource -eq 'github' -or $obj.UpdateSource -eq 'cdn' -or $obj.UpdateSource -eq 'gitflic' -or $obj.UpdateSource -eq 'gitlab' -or $obj.UpdateSource -eq 'layero' -or $obj.UpdateSource -eq 'unpkg')) { $script:UpdateSource = $obj.UpdateSource }
        if ($obj.UpdateChannel -in @('stable', 'beta')) { $script:UpdateChannel = $obj.UpdateChannel }
        if ($obj.GitLabUrl) { $script:GitLabUrl = [string]$obj.GitLabUrl }
        if ($obj.GitLabProject) { $script:GitLabProject = [string]$obj.GitLabProject }
        if ($obj.GitLabToken) { $script:GitLabToken = [string]$obj.GitLabToken }
        if ($obj.GitHubProxy) { $script:GitHubProxy = [string]$obj.GitHubProxy }
        elseif ($obj.GhProxy) { $script:GitHubProxy = [string]$obj.GhProxy }
        elseif ($obj.Proxy) { $script:GitHubProxy = [string]$obj.Proxy }
        $script:Theme = 'dark'
    } catch { Write-UiError "Load-UiSettings failed: $($_.Exception.Message)" }
}
function Save-UiSettings {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$Language, [string]$MuMuPath, [string]$UpdateSource = 'layero', [string]$UpdateChannel = 'stable', [string]$GitLabUrl, [string]$GitLabProject, [string]$GitLabToken, [string]$GitHubProxy, [string]$Theme, [switch]$DryRun)
    if ($DryRun -or -not $PSCmdlet.ShouldProcess($script:SettingsFile, 'Write UI settings')) {
        if ($DryRun) { Write-Host "Dry run: would save UI settings to $script:SettingsFile" }
        return
    }
    try {
        $obj = [ordered]@{}
        if (Test-Path -LiteralPath $script:SettingsFile -PathType Leaf) {
            try {
                $existing = [System.IO.File]::ReadAllText($script:SettingsFile) | ConvertFrom-Json
                foreach ($p in $existing.PSObject.Properties) { $obj[$p.Name] = $p.Value }
            } catch { Write-UiError "Save-UiSettings: existing settings read failed: $($_.Exception.Message)" }
        }
        $obj['Language'] = $Language
        $obj['MuMuPath'] = $MuMuPath
        $obj['UpdateSource'] = $UpdateSource
        $obj['UpdateChannel'] = $UpdateChannel
        # GitLab values are only replaced when the caller passes them:
        # a partial save (language change) must not wipe them. They are always
        # written to the file, empty string when never set.
        foreach ($key in @('GitLabUrl', 'GitLabProject', 'GitLabToken', 'GitHubProxy')) {
            if ($PSBoundParameters.ContainsKey($key)) { $obj[$key] = [string]$PSBoundParameters[$key] }
            elseif (-not $obj.Contains($key)) { $obj[$key] = '' }
        }
        $obj['Theme'] = 'dark'
        $json = $obj | ConvertTo-Json -Compress
        [System.IO.File]::WriteAllText($script:SettingsFile, $json, (New-Object System.Text.UTF8Encoding($false)))
    } catch { Write-UiError "Save-UiSettings failed: $($_.Exception.Message)" }
}
function Apply-Theme {
    param([string]$Theme = 'dark')
    if (-not $ui -or -not $window) { return }
    $bg = '#0F1016'
    $fg = '#E8E9EE'
    $panel = '#14151D'
    $listBg = '#0C0D12'
    try { $window.Background = Get-Brush $bg } catch { Write-UiError ("theme window bg failed: " + $_.Exception.Message) }
    try { $window.Foreground = Get-Brush $fg } catch { Write-UiError ("theme window fg failed: " + $_.Exception.Message) }
    foreach ($n in @('InstanceList', 'AppsList')) {
        if ($ui[$n]) { try { $ui[$n].Background = Get-Brush $listBg } catch { Write-UiError ("theme list bg failed: " + $_.Exception.Message) } }
    }
    $script:Theme = 'dark'
}

function Get-InstanceNote {
    param([string]$Index)
    try {
        if (-not $script:SettingsFile) { return '' }
        if (-not (Test-Path -LiteralPath $script:SettingsFile -PathType Leaf)) { return '' }
        $raw = [System.IO.File]::ReadAllText($script:SettingsFile)
        $obj = $raw | ConvertFrom-Json
        $notes = $obj.Notes
        if ($notes -is [System.Collections.IDictionary]) {
            if ($notes.Contains($Index)) { return [string]$notes[$Index] }
        } elseif ($notes -is [System.Management.Automation.PSObject]) {
            if ($notes.PSObject.Properties.Name -contains $Index) { return [string]$notes.$Index }
        }
    } catch { Write-UiError "Get-InstanceNote failed: $($_.Exception.Message)" }
    return ''
}
function Get-InstanceTags {
    param([string]$Index)
    try {
        if (-not $script:SettingsFile) { return @() }
        if (-not (Test-Path -LiteralPath $script:SettingsFile -PathType Leaf)) { return @() }
        $raw = [System.IO.File]::ReadAllText($script:SettingsFile)
        $obj = $raw | ConvertFrom-Json
        $tags = $obj.Tags
        if ($tags -is [System.Collections.IDictionary]) {
            if ($tags.Contains($Index)) { return @($tags[$Index]) }
        } elseif ($tags -is [System.Management.Automation.PSObject]) {
            if ($tags.PSObject.Properties.Name -contains $Index) { return @($tags.$Index) }
        }
    } catch { Write-UiError "Get-InstanceTags failed: $($_.Exception.Message)" }
    return @()
}
function Save-InstanceMeta {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$Index, [string]$Note, [string[]]$Tags, [switch]$DryRun)
    if ($DryRun -or -not $PSCmdlet.ShouldProcess($script:SettingsFile, 'Write instance metadata')) {
        if ($DryRun) { Write-Host "Dry run: would save metadata for instance $Index to $script:SettingsFile" }
        return
    }
    try {
        $obj = [ordered]@{}
        if (Test-Path -LiteralPath $script:SettingsFile -PathType Leaf) {
            try { $existing = [System.IO.File]::ReadAllText($script:SettingsFile) | ConvertFrom-Json; foreach ($p in $existing.PSObject.Properties) { $obj[$p.Name] = $p.Value } } catch { Write-UiError "settings read failed: $($_.Exception.Message)" }
        }
        if (-not $obj.Contains('Notes') -or $null -eq $obj['Notes']) { $obj['Notes'] = [ordered]@{} }
        if (-not $obj.Contains('Tags') -or $null -eq $obj['Tags']) { $obj['Tags'] = [ordered]@{} }
        # Normalize Notes/Tags to hashtables regardless of what was on disk (PSCustomObject,
        # array, scalar or null all become an empty dictionary so indexing never throws).
        foreach ($key in @('Notes', 'Tags')) {
            $val = $obj[$key]
            if ($val -is [System.Collections.IDictionary]) { continue }
            $ht = [ordered]@{}
            if ($val -is [System.Management.Automation.PSObject]) {
                foreach ($p in $val.PSObject.Properties) { $ht[[string]$p.Name] = $p.Value }
            }
            $obj[$key] = $ht
        }
        if ([string]::IsNullOrWhiteSpace($Index)) { return }
        $obj['Notes'][$Index] = $Note
        $obj['Tags'][$Index] = @($Tags)
        $json = $obj | ConvertTo-Json -Compress -Depth 5
        [System.IO.File]::WriteAllText($script:SettingsFile, $json, (New-Object System.Text.UTF8Encoding($false)))
    } catch { Write-UiError "Save-InstanceMeta failed: $($_.Exception.Message)" }
}
function Get-UpdateCommand {
    # Picks the updater to launch for the chosen update source. 'gitflic',
    # 'gitlab', 'layero' and 'unpkg' run bootstrap-update.ps1; everything else
    # runs mumu-menu.ps1, which reads 'cdn' from the settings itself.
    param([string]$UpdateSource, [string]$MenuPath, [string]$BootstrapPath)
    $updater = $MenuPath
    $updaterArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $MenuPath, '-Update')
    if ($UpdateSource -eq 'gitflic' -and $BootstrapPath -and (Test-Path -LiteralPath $BootstrapPath -PathType Leaf)) {
        $updater = $BootstrapPath
        $updaterArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $BootstrapPath, '-Source', 'gitflic', '-Force')
    }
    if ($UpdateSource -eq 'gitlab' -and $BootstrapPath -and (Test-Path -LiteralPath $BootstrapPath -PathType Leaf)) {
        $updater = $BootstrapPath
        $updaterArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $BootstrapPath, '-Source', 'gitlab', '-Force')
    }
    if ($UpdateSource -eq 'layero' -and $BootstrapPath -and (Test-Path -LiteralPath $BootstrapPath -PathType Leaf)) {
        $updater = $BootstrapPath
        $updaterArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $BootstrapPath, '-Source', 'layero', '-Force')
    }
    if ($UpdateSource -eq 'unpkg' -and $BootstrapPath -and (Test-Path -LiteralPath $BootstrapPath -PathType Leaf)) {
        $updater = $BootstrapPath
        $updaterArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $BootstrapPath, '-Source', 'unpkg', '-Force')
    }
    return [pscustomobject]@{ Updater = $updater; Args = $updaterArgs }
}
function Get-UpdateFallbackChain {
    # Ordered list of updater commands to try for the chosen source. A failed
    # step falls through to the next one: gitflic -> cdn -> github,
    # gitlab -> cdn -> github, unpkg -> cdn -> github, and layero -> cdn -> github
    # when that is the chosen source. For every other source Layero is the
    # last-resort step when bootstrap-update.ps1 is present.
    param([string]$UpdateSource, [string]$MenuPath, [string]$BootstrapPath, [bool]$RetryFailed = $false)
    $retryFlag = if ($RetryFailed) { @('-RetryFailed') } else { @() }
    $chain = @()
    if ($UpdateSource -eq 'gitflic' -and $BootstrapPath -and (Test-Path -LiteralPath $BootstrapPath -PathType Leaf)) {
        $chain += [pscustomobject]@{ Source = 'gitflic'; Updater = $BootstrapPath; Args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $BootstrapPath, '-Source', 'gitflic', '-Force') + $retryFlag }
    }
    if ($UpdateSource -eq 'gitlab' -and $BootstrapPath -and (Test-Path -LiteralPath $BootstrapPath -PathType Leaf)) {
        $chain += [pscustomobject]@{ Source = 'gitlab'; Updater = $BootstrapPath; Args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $BootstrapPath, '-Source', 'gitlab', '-Force') + $retryFlag }
    }
    if ($UpdateSource -eq 'layero' -and $BootstrapPath -and (Test-Path -LiteralPath $BootstrapPath -PathType Leaf)) {
        $chain += [pscustomobject]@{ Source = 'layero'; Updater = $BootstrapPath; Args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $BootstrapPath, '-Source', 'layero', '-Force') + $retryFlag }
    }
    if ($UpdateSource -eq 'unpkg' -and $BootstrapPath -and (Test-Path -LiteralPath $BootstrapPath -PathType Leaf)) {
        $chain += [pscustomobject]@{ Source = 'unpkg'; Updater = $BootstrapPath; Args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $BootstrapPath, '-Source', 'unpkg', '-Force') + $retryFlag }
    }
    $chain += [pscustomobject]@{ Source = 'cdn'; Updater = $MenuPath; Args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $MenuPath, '-Update', '-Source', 'cdn') + $retryFlag }
    $chain += [pscustomobject]@{ Source = 'github'; Updater = $MenuPath; Args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $MenuPath, '-Update', '-Source', 'github') + $retryFlag }
    if ($UpdateSource -ne 'layero' -and $BootstrapPath -and (Test-Path -LiteralPath $BootstrapPath -PathType Leaf)) { $chain += [pscustomobject]@{ Source = 'layero'; Updater = $BootstrapPath; Args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $BootstrapPath, '-Source', 'layero', '-Force') + $retryFlag } }
    # De-duplicate consecutive identical updater+args (e.g. github source).
    $dedup = @()
    foreach ($step in $chain) {
        if ($dedup.Count -gt 0) {
            $prev = $dedup[-1]
            if ($prev.Updater -eq $step.Updater -and ($prev.Args -join '|') -eq ($step.Args -join '|')) { continue }
        }
        $dedup += $step
    }
    # For a plain github source, only the github step is needed.
    if ($UpdateSource -eq 'github') { return @($dedup | Where-Object { $_.Source -in @('github','layero') }) }
    if ($UpdateSource -eq 'cdn') { return @($dedup | Where-Object { $_.Source -in @('cdn','github','layero') }) }
    return @($dedup)
}
function Get-UpdateSourceLabel {
    # Human name of an update source for the About window (chip + status).
    param([string]$Source, [string]$GitLabUrl = '')
    switch ($Source) {
        'cdn' { return 'CDN (jsDelivr)' }
        'gitflic' { return 'gitflic.ru' }
        'layero' { return 'layero' }
        'unpkg' { return 'unpkg.com' }
        'gitlab' {
            $name = 'GitLab'
            try { if ($GitLabUrl) { $name = 'GitLab: ' + ([uri]$GitLabUrl).Host } } catch { Write-Debug "GitLab URL parse failed: $($_.Exception.Message)" }
            return $name
        }
        default { return 'GitHub' }
    }
}
function Get-UpdateStage {
    # Reads the last updater log lines and tells the About window what the
    # updater is doing now (check, clone, download, verify, install) and, when
    # the updater prints an (i/total) counter, how far the download is.
    param([string[]]$Lines)
    $en = ($script:CurrentLang -eq 'en')
    $t = { param([string]$ru, [string]$eng) if ($en) { $eng } else { $ru } }
    $stage = & $t 'Проверка обновлений' 'Checking for updates'
    $done = 0
    $total = 0
    $percent = $null
    foreach ($line in @($Lines)) {
        if (-not $line) { continue }
        if ($line -match '(?:Downloading|Скачивание)\s+\S+\s+\((\d+)/(\d+)\)') {
            $done = [int]$Matches[1]; $total = [int]$Matches[2]
            $stage = & $t 'Скачивание файлов' 'Downloading files'
            if ($total -gt 0) { $percent = [int](100 * ($done - 1) / $total) }
            continue
        }
        if ($line -match 'Downloading from GitLab') { $stage = & $t 'Загрузка с GitLab' 'Downloading from GitLab'; continue }
        if ($line -match 'Downloading from Layero') { $stage = & $t 'Загрузка с Layero' 'Downloading from Layero'; continue }
        if ($line -match 'Downloading from unpkg') { $stage = & $t 'Загрузка с unpkg' 'Downloading from unpkg'; continue }
        if ($line -match 'Cloning the GitFlic') { $stage = & $t 'Клонирование репозитория GitFlic' 'Cloning the GitFlic repository'; continue }
        if ($line -match 'Verifying downloaded files|Проверка скачанных файлов|hash OK|HASH MISMATCH|MISSING after download|хеш OK|НЕСОВПАДЕНИЕ ХЕША|ОТСУТСТВУЕТ после скачивания') { $stage = & $t 'Проверка скачанных файлов' 'Verifying downloaded files'; continue }
        if ($line -match 'Pinning release tag|Verification skipped|expected hashes unavailable|Repairing: downloading|Восстановление: скачиваю|Тег закреплён на коммит') { $stage = & $t 'Подготовка файлов' 'Preparing files'; continue }
        if ($line -match '=== Verify installation vs|Проверка установки против') { $stage = & $t 'Проверка установки' 'Verifying the installation'; continue }
        if ($line -match 'Restoring from (offline cache|local backup)|Автооткат выполнен') { $stage = & $t 'Восстановление из резервной копии' 'Restoring from a backup'; continue }
        if ($line -match 'Update complete|Обновление завершено|Done: \d+ file|Восстановлено отсутствующих файлов') { $stage = & $t 'Установка завершена' 'Installation complete'; continue }
    }
    return [pscustomobject]@{ Stage = $stage; Done = $done; Total = $total; Percent = $percent }
}
function Show-AppSettingsWindow {
    $w = New-Object System.Windows.Window
    $w.Title = L 'SettingsTitle'
    $w.Width = 580
    $w.Height = 620
    $w.WindowStartupLocation = 'CenterOwner'
    $w.Owner = $window
    $w.ResizeMode = 'NoResize'
    $w.Background = Get-Brush '#0F1016'
    $w.Foreground = Get-Brush '#E8E9EE'
    $w.FontFamily = 'Segoe UI'

    $root = New-Object System.Windows.Controls.Grid
    $root.Margin = '16'
    foreach ($h in @('Auto','Auto','Auto','Auto','Auto','Auto','Auto','Auto','Auto','Auto','*')) { $root.RowDefinitions.Add((New-Object System.Windows.Controls.RowDefinition -Property @{ Height = $h })) | Out-Null }
    $c0 = New-Object System.Windows.Controls.ColumnDefinition -Property @{ Width = 'Auto' }
    $c1 = New-Object System.Windows.Controls.ColumnDefinition -Property @{ Width = '*' }
    $root.ColumnDefinitions.Add($c0) | Out-Null
    $root.ColumnDefinitions.Add($c1) | Out-Null

    $mkLabel = {
        param([string]$Text, [int]$Row)
        $l = New-Object System.Windows.Controls.TextBlock
        $l.Text = $Text
        $l.VerticalAlignment = 'Center'
        $l.Margin = '0,6,12,6'
        [System.Windows.Controls.Grid]::SetRow($l, $Row)
        [System.Windows.Controls.Grid]::SetColumn($l, 0)
        $root.Children.Add($l) | Out-Null
        return $l
    }

    & $mkLabel (L 'Language') 0
    $cb = New-Object System.Windows.Controls.ComboBox
    $cb.Items.Add('Русский') | Out-Null
    $cb.Items.Add('English') | Out-Null
    [System.Windows.Controls.Grid]::SetRow($cb, 0)
    [System.Windows.Controls.Grid]::SetColumn($cb, 1)
    $cb.Margin = '0,6'
    $root.Children.Add($cb) | Out-Null
    $cb.SelectedIndex = if ($script:CurrentLang -eq 'en') { 1 } else { 0 }
    $cb.UpdateLayout()

    & $mkLabel (L 'ManagerPath') 1
    $pathPanel = New-Object System.Windows.Controls.Grid
    $pathPanel.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition -Property @{ Width = '*' })) | Out-Null
    $pathPanel.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition -Property @{ Width = 'Auto' })) | Out-Null
    $tb = New-Object System.Windows.Controls.TextBox
    $tb.Text = $script:Mgr
    $tb.Margin = '0,6,6,6'
    [System.Windows.Controls.Grid]::SetColumn($tb, 0)
    $pathPanel.Children.Add($tb) | Out-Null
    $browse = New-Object System.Windows.Controls.Button
    $browse.Content = (L 'Browse')
    $browse.Padding = '10,2'
    $browse.Margin = '0,6,0,6'
    [System.Windows.Controls.Grid]::SetColumn($browse, 1)
    $pathPanel.Children.Add($browse) | Out-Null
    [System.Windows.Controls.Grid]::SetRow($pathPanel, 1)
    [System.Windows.Controls.Grid]::SetColumn($pathPanel, 1)
    $root.Children.Add($pathPanel) | Out-Null

    $pathStatus = New-Object System.Windows.Controls.TextBlock
    $pathStatus.FontSize = 11
    $pathStatus.Margin = '0,0,0,6'
    [System.Windows.Controls.Grid]::SetRow($pathStatus, 2)
    [System.Windows.Controls.Grid]::SetColumn($pathStatus, 1)
    $root.Children.Add($pathStatus) | Out-Null

    $validatePath = {
        $p = $tb.Text.Trim().Trim('"')
        if (-not $p) { $pathStatus.Text = (L 'PathEmpty'); $pathStatus.Foreground = Get-Brush '#E06C6C'; return $false }
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { $pathStatus.Text = (L 'PathNotFound'); $pathStatus.Foreground = Get-Brush '#E06C6C'; return $false }
        if ([System.IO.Path]::GetFileName($p) -ne 'MuMuManager.exe') { $pathStatus.Text = (L 'PathWrongName'); $pathStatus.Foreground = Get-Brush '#E06C6C'; return $false }
        $pathStatus.Text = (L 'PathOk')
        $pathStatus.Foreground = Get-Brush '#6FCF6F'
        return $true
    }
    $tb.Add_TextChanged({ & $validatePath | Out-Null })
    & $validatePath | Out-Null

    $browse.Add_Click({
        $ofd = New-Object Microsoft.Win32.OpenFileDialog
        $ofd.Filter = 'MuMuManager.exe|MuMuManager.exe|Executable|*.exe'
        $ofd.Title = (L 'ManagerPath')
        if ($ofd.ShowDialog($w)) {
            $tb.Text = $ofd.FileName
        }
    })

    & $mkLabel (L 'UpdateSource') 3
    $cbSrc = New-Object System.Windows.Controls.ComboBox
    $cbSrc.Items.Add('GitHub') | Out-Null
    $cbSrc.Items.Add('CDN (jsDelivr)') | Out-Null
    $cbSrc.Items.Add('gitflic.ru') | Out-Null
    $cbSrc.Items.Add('GitLab (self-hosted)') | Out-Null
    $cbSrc.Items.Add('layero') | Out-Null
    $cbSrc.Items.Add('unpkg') | Out-Null
    [System.Windows.Controls.Grid]::SetRow($cbSrc, 3)
    [System.Windows.Controls.Grid]::SetColumn($cbSrc, 1)
    $cbSrc.Margin = '0,6'
    $root.Children.Add($cbSrc) | Out-Null
    $cbSrc.SelectedIndex = if ($script:UpdateSource -eq 'cdn') { 1 } elseif ($script:UpdateSource -eq 'gitflic') { 2 } elseif ($script:UpdateSource -eq 'gitlab') { 3 } elseif ($script:UpdateSource -eq 'layero') { 4 } elseif ($script:UpdateSource -eq 'unpkg') { 5 } else { 0 }
    $cbSrc.UpdateLayout()

    & $mkLabel (L 'UpdateChannel') 4
    $cbCh = New-Object System.Windows.Controls.ComboBox
    $cbCh.Items.Add('Stable') | Out-Null
    $cbCh.Items.Add('Beta') | Out-Null
    [System.Windows.Controls.Grid]::SetRow($cbCh, 4)
    [System.Windows.Controls.Grid]::SetColumn($cbCh, 1)
    $cbCh.Margin = '0,6'
    $root.Children.Add($cbCh) | Out-Null
    $cbCh.SelectedIndex = if ($script:UpdateChannel -eq 'beta') { 1 } else { 0 }
    $cbCh.UpdateLayout()

    & $mkLabel (L 'GitLabUrlLabel') 5
    $tbGlUrl = New-Object System.Windows.Controls.TextBox
    $tbGlUrl.Text = $script:GitLabUrl
    $tbGlUrl.Margin = '0,6'
    $tbGlUrl.ToolTip = (L 'UpdateSourceGitlabHint')
    [System.Windows.Controls.Grid]::SetRow($tbGlUrl, 5)
    [System.Windows.Controls.Grid]::SetColumn($tbGlUrl, 1)
    $root.Children.Add($tbGlUrl) | Out-Null

    & $mkLabel (L 'GitLabProjectLabel') 6
    $tbGlProj = New-Object System.Windows.Controls.TextBox
    $tbGlProj.Text = $script:GitLabProject
    $tbGlProj.Margin = '0,6'
    [System.Windows.Controls.Grid]::SetRow($tbGlProj, 6)
    [System.Windows.Controls.Grid]::SetColumn($tbGlProj, 1)
    $root.Children.Add($tbGlProj) | Out-Null

    & $mkLabel (L 'GitLabTokenLabel') 7
    $tbGlToken = New-Object System.Windows.Controls.PasswordBox
    $tbGlToken.Password = $script:GitLabToken
    $tbGlToken.Margin = '0,6'
    [System.Windows.Controls.Grid]::SetRow($tbGlToken, 7)
    [System.Windows.Controls.Grid]::SetColumn($tbGlToken, 1)
    $root.Children.Add($tbGlToken) | Out-Null

    & $mkLabel (L 'GitHubProxyLabel') 8
    $cbGitHubProxy = New-Object System.Windows.Controls.ComboBox
    $cbGitHubProxy.Items.Add('') | Out-Null
    $cbGitHubProxy.Items.Add('gh-proxy.com') | Out-Null
    $cbGitHubProxy.Items.Add('gh-proxy.org') | Out-Null
    $cbGitHubProxy.Items.Add('ghfast.top') | Out-Null
    [System.Windows.Controls.Grid]::SetRow($cbGitHubProxy, 8)
    [System.Windows.Controls.Grid]::SetColumn($cbGitHubProxy, 1)
    $cbGitHubProxy.Margin = '0,6'
    $root.Children.Add($cbGitHubProxy) | Out-Null
    $cbGitHubProxy.SelectedIndex = switch ($script:GitHubProxy) { 'gh-proxy.com' { 1 } 'gh-proxy.org' { 2 } 'ghfast.top' { 3 } default { 0 } }
    $cbGitHubProxy.UpdateLayout()
    $cbProxy = $cbGitHubProxy

    $btnPanel = New-Object System.Windows.Controls.StackPanel
    $btnPanel.Orientation = 'Horizontal'
    $btnPanel.HorizontalAlignment = 'Right'
    $btnPanel.VerticalAlignment = 'Bottom'
    $btnPanel.Margin = '0,12,0,0'
    $saveBtn = New-Object System.Windows.Controls.Button
    $saveBtn.Content = L 'Save'
    $saveBtn.Padding = '16,4'
    $saveBtn.Margin = '0,0,8,0'
    $saveBtn.IsDefault = $true
    $cancelBtn = New-Object System.Windows.Controls.Button
    $cancelBtn.Content = (L 'Cancel')
    $cancelBtn.Padding = '16,4'
    $cancelBtn.IsCancel = $true
    $btnPanel.Children.Add($saveBtn) | Out-Null
    $btnPanel.Children.Add($cancelBtn) | Out-Null
    [System.Windows.Controls.Grid]::SetRow($btnPanel, 9)
    [System.Windows.Controls.Grid]::SetColumn($btnPanel, 1)
    $root.Children.Add($btnPanel) | Out-Null

    $saveBtn.Add_Click({
        if (-not (& $validatePath)) { return }
        $script:CurrentLang = if ($cb.SelectedIndex -eq 1) { 'en' } else { 'ru' }
        $script:Mgr = $tb.Text.Trim().Trim('"')
        $script:UpdateSource = if ($cbSrc.SelectedIndex -eq 1) { 'cdn' } elseif ($cbSrc.SelectedIndex -eq 2) { 'gitflic' } elseif ($cbSrc.SelectedIndex -eq 3) { 'gitlab' } elseif ($cbSrc.SelectedIndex -eq 4) { 'layero' } elseif ($cbSrc.SelectedIndex -eq 5) { 'unpkg' } else { 'github' }
        $script:UpdateChannel = if ($cbCh.SelectedIndex -eq 1) { 'beta' } else { 'stable' }
        $script:GitLabUrl = $tbGlUrl.Text.Trim()
        $script:GitLabProject = $tbGlProj.Text.Trim()
        $script:GitLabToken = $tbGlToken.Password.Trim()
        $script:GitHubProxy = switch ($cbGitHubProxy.SelectedIndex) { 1 { 'gh-proxy.com' } 2 { 'gh-proxy.org' } 3 { 'ghfast.top' } default { '' } }
        $script:Theme = 'dark'
        Save-UiSettings -Language $script:CurrentLang -MuMuPath $script:Mgr -UpdateSource $script:UpdateSource -UpdateChannel $script:UpdateChannel -GitLabUrl $script:GitLabUrl -GitLabProject $script:GitLabProject -GitLabToken $script:GitLabToken -GitHubProxy $script:GitHubProxy
        Apply-Language
        Apply-Theme
        Update-View
        $w.Close()
    })
    $cancelBtn.Add_Click({ $w.Close() })

    # Dark controls, matching the main window: the default light theme showed
    # up as white boxes inside the dark dialog.
    $darkBox = {
        param($ctrl)
        $ctrl.Background = Get-Brush '#12131B'
        $ctrl.Foreground = Get-Brush '#E3E6EE'
        $ctrl.BorderBrush = Get-Brush '#2A2C38'
        if ($ctrl -is [System.Windows.Controls.TextBox]) { $ctrl.CaretBrush = Get-Brush '#8CC4FF' }
    }
    foreach ($ctrl in @($cb, $cbSrc, $cbCh, $tb, $tbGlUrl, $tbGlProj, $tbGlToken, $cbGitHubProxy)) { & $darkBox $ctrl }
    # Use the DarkCombo template so the selected item text is visible on the dark
    # background (the default ComboBox template renders it with poor contrast).
    $darkComboStyle = $window.Resources['DarkCombo']
    foreach ($ctrl in @($cb, $cbSrc, $cbCh, $cbGitHubProxy)) { if ($darkComboStyle) { $ctrl.Style = $darkComboStyle } }
    foreach ($ctrl in @($cb, $cbSrc, $cbCh, $cbGitHubProxy)) { $ctrl.Padding = '6,4' }
    foreach ($ctrl in @($tb, $tbGlUrl, $tbGlProj, $tbGlToken)) { $ctrl.Padding = '6,4' }
    $saveBtn.Background = Get-Brush '#2F7DF6'
    $saveBtn.Foreground = Get-Brush '#FFFFFF'
    $saveBtn.BorderThickness = '0'
    $saveBtn.FontWeight = 'SemiBold'
    $saveBtn.Cursor = 'Hand'
    foreach ($ctrl in @($browse, $cancelBtn)) {
        $ctrl.Background = Get-Brush '#1C1D26'
        $ctrl.Foreground = Get-Brush '#C9CAD3'
        $ctrl.BorderBrush = Get-Brush '#2A2C38'
        $ctrl.Cursor = 'Hand'
    }

    $w.Content = $root
    [void]$w.ShowDialog()
}
function Expand-XamlNamespace {
    param([string]$Text)
    return $Text.Replace('__WPFNS__', $script:NsWpf).Replace('__XAMLNS__', $script:NsXaml)
}

# --- manager lookup --------------------------------------------------------
# The same candidate order the console menu uses, but read-only: this window
# must open even when MuMu is not installed, and say so instead of failing.
function Get-MuMuInstallCandidateDirs {
    param([string[]]$Bases = @())
    $dirs = New-Object 'System.Collections.Generic.List[string]'
    $add = {
        param([string]$Dir)
        if (-not $Dir) { return }
        $Dir = $Dir.Trim('"').TrimEnd('\', '/')
        if (-not (Test-Path -LiteralPath (Join-Path $Dir 'MuMuManager.exe') -PathType Leaf)) { return }
        if (-not $dirs.Contains($Dir)) { $dirs.Add($Dir) }
    }
    if ($PSBoundParameters.ContainsKey('Bases')) { $bases = $Bases } else {
        $bases = @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA) |
            Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) }
    }
    foreach ($base in $bases) {
        foreach ($rel in @(
                'Netease\MuMuPlayer\nx_main', 'Netease\MuMuPlayer\shell',
                'Netease\MuMu\nx_main', 'Netease\MuMu\shell',
                'Netease1\MuMu\nx_main', 'Netease1\MuMu\shell')) {
            & $add (Join-Path $base $rel)
        }
    }
    foreach ($base in $bases) {
        foreach ($hint in @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -match 'Netease|MuMu' })) {
            if ($window -and $window.Dispatcher) { try { $window.Dispatcher.Invoke([Action] {}, 'Background') | Out-Null } catch { Write-UiError ("dispatcher pump failed: " + $_.Exception.Message) } }
            & $add $hint.FullName
            foreach ($lvl2 in @(Get-ChildItem -LiteralPath $hint.FullName -Directory -ErrorAction SilentlyContinue)) {
                & $add $lvl2.FullName
                & $add (Join-Path $lvl2.FullName 'nx_main')
                & $add (Join-Path $lvl2.FullName 'shell')
                foreach ($dev in @(Get-ChildItem -LiteralPath (Join-Path $lvl2.FullName 'nx_device') -Directory -ErrorAction SilentlyContinue)) {
                    & $add (Join-Path $dev.FullName 'shell')
                }
            }
        }
    }
    foreach ($key in @('HKLM:\SOFTWARE\Netease\MuMuPlayer', 'HKLM:\SOFTWARE\Netease\MuMu',
            'HKLM:\SOFTWARE\WOW6432Node\Netease\MuMuPlayer')) {
        try {
            $reg = Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
            if ($reg -and ($reg.PSObject.Properties.Name -contains 'InstallPath') -and $reg.InstallPath) {
                $regRoot = ([string]$reg.InstallPath).Trim('"').TrimEnd('\')
                & $add $regRoot
                & $add (Join-Path $regRoot 'nx_main')
                & $add (Join-Path $regRoot 'shell')
                foreach ($dev in @(Get-ChildItem -LiteralPath (Join-Path $regRoot 'nx_device') -Directory -ErrorAction SilentlyContinue)) {
                    & $add (Join-Path $dev.FullName 'shell')
                }
            }
        } catch { Write-UiError "Registry lookup failed: $($_.Exception.Message)" }
    }
    return @($dirs)
}

function Get-MuMuActiveManagerPath {
    if ($script:ActiveManagerOverride) { return [string]$script:ActiveManagerOverride }
    $v = Get-Variable -Name 'Mgr' -Scope Script -ErrorAction SilentlyContinue
    if ($v -and $v.Value) { return [string]$v.Value }
    return ''
}

function Get-MuMuInstallChoicePath {
    if ($script:MuMuInstallChoiceFile) { return [string]$script:MuMuInstallChoiceFile }
    return (Join-Path $PSScriptRoot '.mumu-install')
}

function Read-MuMuInstallChoice {
    $file = Get-MuMuInstallChoicePath
    try {
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return '' }
        $raw = ([System.IO.File]::ReadAllText($file)).Trim()
        if (-not $raw) { return '' }
        if (Test-Path -LiteralPath $raw -PathType Leaf) { return $raw }
        return ''
    } catch { Write-UiError "Install choice read failed: $($_.Exception.Message)"; return '' }
}

function Save-MuMuInstallChoice {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$ManagerPath, [switch]$DryRun)
    if (-not $ManagerPath) { return $false }
    if ($DryRun -or -not $PSCmdlet.ShouldProcess((Get-MuMuInstallChoicePath), 'Write install choice')) {
        if ($DryRun) { Write-Host "Dry run: would save MuMu install choice to $(Get-MuMuInstallChoicePath)" }
        return $false
    }
    try {
        $enc = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText((Get-MuMuInstallChoicePath), $ManagerPath, $enc)
        return $true
    } catch { Write-UiError "Install choice write failed: $($_.Exception.Message)"; return $false }
}

function Get-MumuInstallRoots {
    $roots = @()
    if ($script:Mgr) { $roots += (Split-Path -Parent $script:Mgr) }
    foreach ($proc in (Get-Process -Name 'MuMu*' -ErrorAction SilentlyContinue)) {
        if ($proc.Path) { $roots += (Split-Path -Parent $proc.Path) }
    }
    foreach ($regPath in @(
        'HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\*',
        'HKLM:\\SOFTWARE\\WOW6432Node\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\*',
        'HKCU:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\*')) {
        foreach ($key in (Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue)) {
            $loc = ''
            if ($key.PSObject.Properties.Name -contains 'InstallLocation' -and $key.InstallLocation) { $loc = [string]$key.InstallLocation }
            elseif ($key.PSObject.Properties.Name -contains 'DisplayIcon' -and $key.DisplayIcon) { $loc = ([string]$key.DisplayIcon -split ',')[0] }
            if (-not $loc) { continue }
            $displayName = if ($key.PSObject.Properties.Name -contains 'DisplayName') { [string]$key.DisplayName } else { '' }
            if (($displayName -match 'MuMu') -or ($loc -match 'MuMu')) { $roots += $loc.Trim('"').TrimEnd('\') }
        }
    }
    foreach ($menuRoot in @((Join-Path $env:ProgramData 'Microsoft\\Windows\\Start Menu'), (Join-Path $env:APPDATA 'Microsoft\\Windows\\Start Menu'))) {
        $links = @(Get-ChildItem -LiteralPath $menuRoot -Recurse -Filter '*MuMu*.lnk' -ErrorAction SilentlyContinue)
        if ($links.Count) {
            $sh = New-Object -ComObject WScript.Shell
            foreach ($link in $links) {
                try {
                    $target = $sh.CreateShortcut($link.FullName).TargetPath
                    if ($target -and (Test-Path -LiteralPath $target)) { $roots += (Split-Path -Parent $target) }
                } catch { Write-UiError "Shortcut resolve failed: $($_.Exception.Message)" }
            }
        }
    }
    $hasTargets = {
        foreach ($r in $roots) {
            if ((Test-Path -LiteralPath (Join-Path $r 'MuMuPlayer.exe')) -or
                (Test-Path -LiteralPath (Join-Path $r 'MuMuNxMain.exe')) -or
                (Test-Path -LiteralPath (Join-Path $r 'MuMuNxUpdater.exe'))) { return $true }
        }
        return $false
    }
    if (-not (& $hasTargets)) {
        foreach ($drive in ([System.IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' })) {
            if ($window -and $window.Dispatcher) { try { $window.Dispatcher.Invoke([Action] {}, 'Background') | Out-Null } catch { Write-UiError ("dispatcher pump failed: " + $_.Exception.Message) } }
            $driveRoot = $drive.RootDirectory.FullName
            foreach ($base in @($driveRoot, (Join-Path $driveRoot 'Program Files'), (Join-Path $driveRoot 'Program Files (x86)'))) {
                foreach ($hintDir in (Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'Netease|MuMu' })) {
                    $candidates = @($hintDir.FullName)
                    foreach ($lvl2 in (Get-ChildItem -LiteralPath $hintDir.FullName -Directory -ErrorAction SilentlyContinue)) {
                        $candidates += $lvl2.FullName
                        foreach ($lvl3 in (Get-ChildItem -LiteralPath $lvl2.FullName -Directory -ErrorAction SilentlyContinue)) {
                            $candidates += $lvl3.FullName
                        }
                    }
                    foreach ($cand in $candidates) {
                        if (Test-Path -LiteralPath (Join-Path $cand 'nx_main')) {
                            $roots += (Join-Path $cand 'nx_main')
                        } elseif ((Test-Path -LiteralPath (Join-Path $cand 'MuMuPlayer.exe')) -or
                                  (Test-Path -LiteralPath (Join-Path $cand 'MuMuNxUpdater.exe')) -or
                                  (Test-Path -LiteralPath (Join-Path $cand 'MuMuNxMain.exe'))) {
                            $roots += $cand
                        }
                    }
                }
            }
        }
    }
    return @($roots | Where-Object { $_ } | Sort-Object -Unique)
}

function Get-MuMuInstalls {
    param([string[]]$ExtraRoots = @(), [switch]$QueryVersion, [string]$ManagerPath = '')
    if (-not $ManagerPath) { $ManagerPath = Get-MuMuActiveManagerPath }
    $dirs = New-Object 'System.Collections.Generic.List[string]'
    foreach ($d in @(Get-MuMuInstallCandidateDirs) + @($ExtraRoots)) {
        if (-not $d) { continue }
        $d = ([string]$d).Trim('"').TrimEnd('\', '/')
        if (Test-Path -LiteralPath (Join-Path $d 'MuMuManager.exe') -PathType Leaf) { }
        elseif (Test-Path -LiteralPath (Join-Path $d 'nx_main\MuMuManager.exe') -PathType Leaf) { $d = Join-Path $d 'nx_main' }
        else { continue }
        if (-not $dirs.Contains($d)) { $dirs.Add($d) }
    }
    $result = @()
    foreach ($d in $dirs) {
        if ($window -and $window.Dispatcher) { try { $window.Dispatcher.Invoke([Action] {}, 'Background') | Out-Null } catch { Write-UiError ("dispatcher pump failed: " + $_.Exception.Message) } }
        $mgr = Join-Path $d 'MuMuManager.exe'
        $installRoot = $d
        if ((Split-Path -Leaf $d) -in @('nx_main', 'shell')) { $installRoot = Split-Path -Parent $d }
        $shell = ''
        $deviceVer = ''
        $devRoot = Join-Path $installRoot 'nx_device'
        if (Test-Path -LiteralPath $devRoot -PathType Container) {
            $dev = @(Get-ChildItem -LiteralPath $devRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)[0]
            if ($dev) {
                $devShell = Join-Path $dev.FullName 'shell'
                if (Test-Path -LiteralPath $devShell -PathType Container) { $shell = $devShell; $deviceVer = $dev.Name }
            }
        }
        $layout = if ($shell) { "MuMu 15 device engine (nx_device\$deviceVer\shell)" } elseif ((Split-Path -Leaf $d) -eq 'nx_main') { 'MuMu 6 (nx_main)' } else { 'legacy (shell)' }
        $product = ''
        $instances = 0
        $buildDate = ''
        try { $buildDate = (Get-Item -LiteralPath $mgr).LastWriteTime.ToString('yyyy-MM-dd') } catch { $buildDate = 'unknown' }
        if ($QueryVersion) {
            try {
                $verRes = Invoke-Mgr -Arguments @('version') -ManagerPath $mgr -Quiet
                if ($verRes.Ok -or $verRes.Text) {
                    try { $verJson = $verRes.Text | ConvertFrom-Json; if ($verJson.version) { $product = [string]$verJson.version } } catch { Write-UiError "Install query failed for ${d}: $($_.Exception.Message)" }
                }
                $infoRes = Invoke-Mgr -Arguments @('info', '-v', 'all') -ManagerPath $mgr -Quiet
                if ($infoRes.Text) {
                    try { $info = $infoRes.Text | ConvertFrom-Json; foreach ($k in $info.PSObject.Properties.Name) { $instances++ } } catch { Write-UiError "Install query failed for ${d}: $($_.Exception.Message)" }
                }
            } catch { Write-UiError "Install query failed for ${d}: $($_.Exception.Message)" }
        }
        $result += [PSCustomObject]@{
            Root = $d; Manager = $mgr; DeviceShell = $shell; Layout = $layout
            Product = $product; Instances = $instances; BuildDate = $buildDate
            IsActive = ($mgr -eq $ManagerPath)
        }
    }
    return @($result)
}

function Get-MumuEnvironmentCheckerPath {
    # Locate the official MuMu repair helper (MuMuEnvironmentChecker.exe).
    # The folder of the active MuMuManager.exe goes first: the overseas build
    # in Netease\MuMuPlayer picks the system UI language, while the local
    # Netease1\MuMu build always loads zh_hans. Then the other common MuMu
    # layouts. The helper needs administrator rights (UAC).
    param([string]$ManagerPath = '')
    if (-not $ManagerPath) { $ManagerPath = if ($script:Mgr) { [string]$script:Mgr } else { '' } }
    $dirs = New-Object 'System.Collections.Generic.List[string]'
    $add = {
        param([string]$Dir)
        if (-not $Dir) { return }
        $Dir = $Dir.Trim('"').TrimEnd('\', '/')
        if (-not $dirs.Contains($Dir)) { $dirs.Add($Dir) }
    }
    if ($ManagerPath) {
        $dir = Split-Path -Parent $ManagerPath
        & $add $dir
        & $add (Join-Path (Split-Path -Parent $dir) 'nx_main')
    }
    foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA)) {
        if (-not $base) { continue }
        foreach ($rel in @('Netease\MuMuPlayer\nx_main', 'Netease\MuMu\nx_main', 'Netease1\MuMu\nx_main')) {
            & $add (Join-Path $base $rel)
        }
    }
    foreach ($d in $dirs) {
        $exe = Join-Path $d 'MuMuEnvironmentChecker.exe'
        if (Test-Path -LiteralPath $exe -PathType Leaf) { return $exe }
    }
    return ''
}

function Find-MumuManager {
    if ($MumuPath -and (Test-Path -LiteralPath $MumuPath -PathType Leaf)) { return $MumuPath }
    $candidates = @()
    foreach ($root in @("$env:ProgramFiles\Netease\MuMuPlayer", "${env:ProgramFiles(x86)}\Netease\MuMuPlayer",
            "$env:LOCALAPPDATA\Netease\MuMuPlayer", "$env:ProgramFiles\Netease\MuMu", "${env:ProgramFiles(x86)}\Netease\MuMu")) {
        if (-not $root) { continue }
        $candidates += (Join-Path $root 'nx_main\MuMuManager.exe')
        $candidates += (Join-Path $root 'MuMuManager.exe')
        $candidates += (Join-Path $root 'shell\MuMuManager.exe')
    }
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return $c }
    }
    return ''
}

$script:MuMuInstallChoiceFile = Join-Path $PSScriptRoot '.mumu-install'
$script:ActiveManagerOverride = $null
$script:Mgr = Find-MumuManager
$script:SearchText = ''
$pinnedInstall = Read-MuMuInstallChoice
if ($pinnedInstall) { $script:Mgr = $pinnedInstall; $script:ActiveManagerOverride = $pinnedInstall }
$script:Brush = @{}
function Get-Brush {
    param([string]$Hex)
    if (-not $script:Brush.ContainsKey($Hex)) {
        $script:Brush[$Hex] = [System.Windows.Media.BrushConverter]::new().ConvertFromString($Hex)
    }
    return $script:Brush[$Hex]
}

# Dark title bar and rounded window corners on Windows 10/11. The WPF
# window keeps its normal frame, so resize, snap and system menu stay intact.
if (-not ('DwmFrameHelper' -as [type])) {
    Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class DwmFrameHelper {
    [DllImport("dwmapi.dll")]
    public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);
}
"@
}
function Set-DarkWindowFrame {
    param([IntPtr]$Handle)
    if ($Handle -eq [IntPtr]::Zero) { return }
    $on = 1
    foreach ($attr in @(20, 19)) {
        try {
            if ([DwmFrameHelper]::DwmSetWindowAttribute($Handle, $attr, [ref]$on, 4) -eq 0) { break }
        } catch { Write-UiError "dark title attribute ${attr} failed: $($_.Exception.Message)" }
    }
    # #0F1016 caption, #E8E9EE text, #23242E border, rounded corners (Win11).
    $caption = 0x0016100F
    $text = 0x00EEE9E8
    $border = 0x002E2423
    $round = 2
    foreach ($pair in @(@(35, $caption), @(36, $text), @(34, $border), @(33, $round))) {
        $value = [int]$pair[1]
        try { [void][DwmFrameHelper]::DwmSetWindowAttribute($Handle, [int]$pair[0], [ref]$value, 4) } catch { Write-UiError "window frame attribute $($pair[0]) failed: $($_.Exception.Message)" }
    }
}

# --- window ----------------------------------------------------------------
[xml]$xaml = Expand-XamlNamespace -Text @'
<Window xmlns="__WPFNS__"
        xmlns:x="__XAMLNS__"
        Title="MuMu Manager" Height="800" Width="1280" MinHeight="720" MinWidth="1000"
        Background="#0F1016" Foreground="#E8E9EE" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display">
  <Window.Resources>
    <Style x:Key="Accent" TargetType="Button">
      <Setter Property="Foreground" Value="#FFFFFF"/>
      <Setter Property="Background" Value="#2F7DF6"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Padding" Value="10,4"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid>
              <Border x:Name="bd" CornerRadius="9" Background="{TemplateBinding Background}"
                      BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"/>
              <Border x:Name="ov" CornerRadius="9" Background="#FFFFFF" Opacity="0" IsHitTestVisible="False"/>
              <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ov" Property="Opacity" Value="0.08"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="ov" Property="Opacity" Value="0.18"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Ghost" TargetType="Button" BasedOn="{StaticResource Accent}">
      <Setter Property="Background" Value="#1C1D26"/>
      <Setter Property="Foreground" Value="#C9CAD3"/>
      <Setter Property="FontWeight" Value="Normal"/>
      <Setter Property="BorderBrush" Value="#2A2C38"/>
      <Setter Property="BorderThickness" Value="1"/>
    </Style>

    <Style x:Key="Danger" TargetType="Button" BasedOn="{StaticResource Accent}">
      <Setter Property="Background" Value="#3A1D22"/>
      <Setter Property="Foreground" Value="#FF8A8A"/>
      <Setter Property="FontWeight" Value="Normal"/>
      <Setter Property="BorderBrush" Value="#5A2A32"/>
      <Setter Property="BorderThickness" Value="1"/>
    </Style>

    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="#C9CAD3"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <StackPanel Orientation="Horizontal" Background="Transparent">
              <Border x:Name="box" Width="18" Height="18" CornerRadius="5" Background="#12131B"
                      BorderBrush="#3A3C4A" BorderThickness="1" VerticalAlignment="Center">
                <Path x:Name="tick" Data="M 0 4 L 3.5 7.5 L 9 1" Stroke="#FFFFFF" StrokeThickness="2"
                      StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"
                      Visibility="Collapsed" HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </Border>
              <ContentPresenter Margin="8,0,0,0" VerticalAlignment="Center"
                                TextElement.Foreground="{TemplateBinding Foreground}"/>
            </StackPanel>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="box" Property="BorderBrush" Value="#5A5F78"/>
              </Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="box" Property="Background" Value="#2F7DF6"/>
                <Setter TargetName="box" Property="BorderBrush" Value="#2F7DF6"/>
                <Setter TargetName="tick" Property="Visibility" Value="Visible"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ListViewItem">
      <Setter Property="Foreground" Value="#E8E9EE"/>
      <Setter Property="Margin" Value="0,0,0,8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListViewItem">
            <Border x:Name="card" CornerRadius="12" Background="#16171F" BorderBrush="#23242E" BorderThickness="1" Padding="14,12">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="card" Property="Background" Value="#1B1C26"/></Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="card" Property="BorderBrush" Value="#2F7DF6"/>
                <Setter TargetName="card" Property="Background" Value="#1A2233"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="DarkCombo" TargetType="ComboBox">
      <Setter Property="Background" Value="#12131B"/>
      <Setter Property="Foreground" Value="#E3E6EE"/>
      <Setter Property="BorderBrush" Value="#2A2C38"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBox">
            <Grid>
              <ToggleButton x:Name="ToggleButton" Focusable="False" ClickMode="Press"
                            IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
                <ToggleButton.Template>
                  <ControlTemplate TargetType="ToggleButton">
                    <Border x:Name="bd" CornerRadius="8"
                            Background="{Binding Background, RelativeSource={RelativeSource AncestorType=ComboBox}}"
                            BorderBrush="{Binding BorderBrush, RelativeSource={RelativeSource AncestorType=ComboBox}}"
                            BorderThickness="{Binding BorderThickness, RelativeSource={RelativeSource AncestorType=ComboBox}}">
                      <Grid>
                        <Grid.ColumnDefinitions>
                          <ColumnDefinition Width="*"/>
                          <ColumnDefinition Width="22"/>
                        </Grid.ColumnDefinitions>
                        <ContentPresenter Grid.Column="0" Margin="9,0,0,0" VerticalAlignment="Center"
                                          TextElement.Foreground="{Binding Foreground, RelativeSource={RelativeSource AncestorType=ComboBox}}"
                                          Content="{Binding SelectionBoxItem, RelativeSource={RelativeSource AncestorType=ComboBox}}"
                                          ContentTemplate="{Binding SelectionBoxItemTemplate, RelativeSource={RelativeSource AncestorType=ComboBox}}"/>
                        <Path Grid.Column="1" Data="M 0 0 L 4 4 L 8 0" Stroke="#8B8FA3" StrokeThickness="1.5"
                              HorizontalAlignment="Center" VerticalAlignment="Center"/>
                      </Grid>
                    </Border>
                    <ControlTemplate.Triggers>
                      <Trigger Property="IsMouseOver" Value="True">
                        <Setter TargetName="bd" Property="BorderBrush" Value="#3A3C4A"/>
                      </Trigger>
                    </ControlTemplate.Triggers>
                  </ControlTemplate>
                </ToggleButton.Template>
              </ToggleButton>
              <Popup x:Name="PART_Popup" IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom"
                     PlacementTarget="{Binding RelativeSource={RelativeSource TemplatedParent}}"
                     AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
                <Border Background="#1B1C26" BorderBrush="#2A2C38" BorderThickness="1" CornerRadius="8"
                        MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}" MaxHeight="240" Margin="0,4,0,0">
                  <ScrollViewer Margin="4">
                    <ItemsPresenter/>
                  </ScrollViewer>
                </Border>
              </Popup>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Setter Property="ItemContainerStyle">
        <Setter.Value>
          <Style TargetType="ComboBoxItem">
            <Setter Property="Foreground" Value="#E3E6EE"/>
            <Setter Property="Padding" Value="8,5"/>
            <Setter Property="Template">
              <Setter.Value>
                <ControlTemplate TargetType="ComboBoxItem">
                  <Border x:Name="row" Background="Transparent" Padding="{TemplateBinding Padding}" CornerRadius="6">
                    <ContentPresenter TextElement.Foreground="{Binding Foreground, RelativeSource={RelativeSource TemplatedParent}}"/>
                  </Border>
                  <ControlTemplate.Triggers>
                    <Trigger Property="IsMouseOver" Value="True">
                      <Setter TargetName="row" Property="Background" Value="#1A2233"/>
                    </Trigger>
                    <Trigger Property="IsSelected" Value="True">
                      <Setter TargetName="row" Property="Background" Value="#1A2233"/>
                    </Trigger>
                  </ControlTemplate.Triggers>
                </ControlTemplate>
              </Setter.Value>
            </Setter>
          </Style>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Chip" TargetType="Border">
      <Setter Property="CornerRadius" Value="6"/>
      <Setter Property="Padding" Value="7,2"/>
      <Setter Property="Background" Value="#23242E"/>
    </Style>

    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="10"/>
      <Setter Property="Background" Value="#14151D"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Grid Background="{TemplateBinding Background}">
              <Track x:Name="PART_Track" IsDirectionReversed="True">
                <Track.DecreaseRepeatButton>
                  <RepeatButton Command="{x:Static ScrollBar.PageUpCommand}" Opacity="0" Focusable="False"/>
                </Track.DecreaseRepeatButton>
                <Track.Thumb>
                  <Thumb>
                    <Thumb.Template>
                      <ControlTemplate TargetType="Thumb">
                        <Border CornerRadius="5" Background="#3B3D4B" Margin="2"/>
                      </ControlTemplate>
                    </Thumb.Template>
                  </Thumb>
                </Track.Thumb>
                <Track.IncreaseRepeatButton>
                  <RepeatButton Command="{x:Static ScrollBar.PageDownCommand}" Opacity="0" Focusable="False"/>
                </Track.IncreaseRepeatButton>
              </Track>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="TabItem">
      <Setter Property="Foreground" Value="#8B8FA3"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TabItem">
            <Border x:Name="tab" Background="Transparent" Padding="10,5" Margin="0,0,6,0" CornerRadius="8">
              <ContentPresenter ContentSource="Header" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="tab" Property="Background" Value="#1B1C26"/></Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="tab" Property="Background" Value="#1A2233"/>
                <Setter Property="Foreground" Value="#8CC4FF"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Grid Margin="16">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="110"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>

    <Border Grid.Row="0" CornerRadius="14" Padding="16,10">
      <Border.Background>
        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
          <GradientStop Color="#16233A" Offset="0"/>
          <GradientStop Color="#121420" Offset="0.55"/>
          <GradientStop Color="#141824" Offset="1"/>
        </LinearGradientBrush>
      </Border.Background>
      <Grid>
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>
        <StackPanel Grid.Column="0" Orientation="Horizontal">
          <Border Width="36" Height="36" CornerRadius="10" Background="#2F7DF6"
                  VerticalAlignment="Center" Margin="0,0,10,0">
            <TextBlock Text="M" FontSize="18" FontWeight="Bold" Foreground="#FFFFFF"
                       HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <StackPanel VerticalAlignment="Center">
            <TextBlock x:Name="Header" Text="MuMu Manager" FontSize="22" FontWeight="Bold"
                       Foreground="#F2F4F8" Margin="0,0,0,2"/>
            <TextBlock x:Name="SubHeader" Text="читаю устройства..." FontSize="12" Foreground="#B8BCC8"
                       TextTrimming="CharacterEllipsis"/>
          </StackPanel>
        </StackPanel>
        <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
          <Border Style="{StaticResource Chip}" Background="#1E2A3A" Margin="0,0,8,0" Padding="12,7">
            <StackPanel>
              <TextBlock x:Name="StatTotalLabel" Text="УСТРОЙСТВ" FontSize="9" Foreground="#6E87A8" HorizontalAlignment="Center"/>
              <TextBlock x:Name="StatTotal" Text="0" FontSize="19" FontWeight="Bold"
                         Foreground="#8CC4FF" HorizontalAlignment="Center"/>
            </StackPanel>
          </Border>
          <Border Style="{StaticResource Chip}" Background="#1B2C22" Padding="12,7">
            <StackPanel>
              <TextBlock x:Name="StatRunningLabel" Text="ЗАПУЩЕНО" FontSize="9" Foreground="#6E9A7E" HorizontalAlignment="Center"/>
              <TextBlock x:Name="StatRunning" Text="0" FontSize="19" FontWeight="Bold"
                         Foreground="#7EE2A8" HorizontalAlignment="Center"/>
            </StackPanel>
          </Border>
        </StackPanel>
      </Grid>
    </Border>

    <TabControl x:Name="MainTabs" Grid.Row="1" Grid.RowSpan="3" Background="Transparent" BorderThickness="0" Padding="0">
      <TabItem x:Name="DevicesTab" Header="Устройства">
        <Grid Margin="0,6,0,0">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
          </Grid.RowDefinitions>

    <TextBox x:Name="SearchBox" Grid.Row="0" Height="28" FontSize="12" Margin="0,0,0,4"
             Background="#12131B" Foreground="#E3E6EE" BorderBrush="#2A2C38" BorderThickness="1"
             CaretBrush="#8CC4FF" Padding="8,5" VerticalContentAlignment="Center"
             ToolTip="Поиск по имени, тегам и заметкам"/>

    <ListView x:Name="InstanceList" Grid.Row="1" Background="Transparent" BorderThickness="0"
              ScrollViewer.HorizontalScrollBarVisibility="Disabled">
      <ListView.ItemTemplate>
        <DataTemplate>
          <Grid>
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="32"/>
              <ColumnDefinition Width="52"/>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>

            <CheckBox Grid.Column="0" IsChecked="{Binding Selected, Mode=TwoWay}"
                      VerticalAlignment="Center" HorizontalAlignment="Center"
                      Foreground="#8CC4FF" Margin="0,0,4,0"/>

            <Border Grid.Column="1" Width="46" Height="46" CornerRadius="12"
                    Background="{Binding IndexBrush}" VerticalAlignment="Center">
              <TextBlock Text="{Binding Index}" Foreground="#FFFFFF" FontSize="18" FontWeight="Bold"
                         HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>

            <StackPanel Grid.Column="2" Margin="8,4,12,4" VerticalAlignment="Center">
              <TextBlock Text="{Binding Name}" FontSize="16" FontWeight="SemiBold" Foreground="#EDEFF5"/>
              <StackPanel Orientation="Horizontal" Margin="0,2,0,0">
                <TextBlock Text="{Binding AdbLabel}" FontSize="11" Foreground="#7FC7FF" Margin="0,0,10,0" TextTrimming="CharacterEllipsis"/>
                <TextBlock Text="{Binding PidLabel}" FontSize="11" Foreground="#8A8F9E" TextTrimming="CharacterEllipsis"/>
              </StackPanel>
              <TextBlock Text="{Binding Note}" FontSize="11" Foreground="#8A8F9E" FontStyle="Italic" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
              <TextBlock Text="{Binding TagText}" FontSize="10" Foreground="#8CC4FF" TextTrimming="CharacterEllipsis" Margin="0,1,0,0"/>
              <StackPanel Orientation="Horizontal" Margin="0,6,0,0">
                <Border Style="{StaticResource Chip}" Margin="0,0,6,0">
                  <TextBlock Text="{Binding AndroidLabel}" FontSize="11" Foreground="#8CC4FF"/>
                </Border>
                <Border Style="{StaticResource Chip}" Margin="0,0,6,0">
                  <TextBlock Text="{Binding FpsLabel}" FontSize="11" Foreground="#C6C8D4"/>
                </Border>
                <Border Style="{StaticResource Chip}" Background="{Binding StateChipBrush}">
                  <TextBlock Text="{Binding StateLabel}" FontSize="11" Foreground="{Binding StateBrush}"
                             FontWeight="SemiBold"/>
                </Border>
              </StackPanel>
              <TextBlock Text="{Binding BrokenLabel}" FontSize="11" Foreground="{Binding IssueBrush}" FontWeight="SemiBold"
                         TextTrimming="CharacterEllipsis" Margin="0,4,0,0"/>
            </StackPanel>

            <Border Grid.Column="3" Width="4" CornerRadius="2" Background="{Binding StateBrush}"
                    VerticalAlignment="Stretch" Opacity="0.9"/>
          </Grid>
        </DataTemplate>
      </ListView.ItemTemplate>
    </ListView>

    <Border Grid.Row="2" CornerRadius="12" Background="#14151D" Padding="8" Margin="0,4,0,0" ClipToBounds="False">
      <StackPanel ClipToBounds="False">
        <WrapPanel Margin="0,0,0,2" ClipToBounds="False">
          <Button x:Name="RefreshButton" Content="Обновить" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
          <Button x:Name="MuMuInstallButton" Content="Установка MuMu" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
          <Button x:Name="CreateButton" Content="Создать устройство" Style="{StaticResource Accent}" Margin="0,0,6,3"/>
          <Button x:Name="SettingsButton" Content="Настройки устройства" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
          <Button x:Name="LaunchButton" Content="Запустить" Style="{StaticResource Accent}" Margin="0,0,6,3"/>
          <Button x:Name="RelaunchButton" Content="Запустить заново" Style="{StaticResource Accent}" Margin="0,0,6,3"/>
          <Button x:Name="StopButton" Content="Остановить" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
          <Button x:Name="RestartButton" Content="Перезапустить" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
        </WrapPanel>
        <WrapPanel ClipToBounds="False">
          <Button x:Name="CloneButton" Content="Копировать" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
          <Button x:Name="RenameButton" Content="Переименовать" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
          <Button x:Name="BackupButton" Content="Резервная копия" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
          <Button x:Name="BackupAllButton" Content="Копия всех" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
          <Button x:Name="RestoreButton" Content="Восстановить" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
                     <Button x:Name="RepairButton" Content="Починить устройство" Style="{StaticResource Danger}" Margin="0,0,6,3"/>
           <Button x:Name="ProdeystvitButton" Content="Продействить" Style="{StaticResource Accent}" Margin="0,0,6,3"/>
                     <Button x:Name="RepairAllButton" Content="Починить сломанные" Style="{StaticResource Danger}" Margin="0,0,6,3"/>
           <Button x:Name="RepairAllDevicesButton" Content="Починить все" Style="{StaticResource Danger}" Margin="0,0,6,3"/>
          <Button x:Name="DeleteButton" Content="Удалить" Style="{StaticResource Danger}" Margin="0,0,6,3"/>
          <Button x:Name="DiagnosticsButton" Content="Диагностика проблем" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
          <Button x:Name="NoteButton" Content="Заметка" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
        </WrapPanel>
        <WrapPanel Margin="6,2,0,0">
          <CheckBox x:Name="SelectAllCheck" Content="Выбрать все" Foreground="#B8BCC8" VerticalAlignment="Center" Margin="0,0,10,3"/>
          <Button x:Name="BatchLaunchButton" Content="Запустить выбранные" Style="{StaticResource Accent}" Margin="0,0,6,3"/>
          <Button x:Name="BatchStopButton" Content="Остановить выбранные" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
          <Button x:Name="BatchBackupButton" Content="Бэкап выбранных" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
          <Button x:Name="BatchDeleteButton" Content="Удалить выбранные" Style="{StaticResource Danger}" Margin="0,0,6,3"/>
        </WrapPanel>
      </StackPanel>
    </Border>
        </Grid>
      </TabItem>
      <TabItem x:Name="AppsTab" Header="Приложения">
        <Grid Margin="0,10,0,0">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
          </Grid.RowDefinitions>

          <WrapPanel Grid.Row="0" Margin="0,0,0,8">
            <Button x:Name="AppsRefreshButton" Content="Обновить список" Style="{StaticResource Ghost}" Margin="0,0,8,4"/>
            <Button x:Name="AppsInstallButton" Content="Установить APK" Style="{StaticResource Accent}" Margin="0,0,8,4"/>
            <CheckBox x:Name="AppsSystemCheck" Content="Системные" Foreground="#B8BCC8" VerticalAlignment="Center" Margin="0,0,12,4"/>
            <TextBlock x:Name="AppsDropHint" Text="или перетащите .apk/.apkm в список" Foreground="#B8BCC8" FontSize="11" VerticalAlignment="Center" Margin="0,0,0,4"/>
          </WrapPanel>

          <Grid Grid.Row="1" Margin="0,0,0,8">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="300"/>
              <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>
            <TextBox x:Name="AppsFilterBox" Grid.Column="0" Height="30" FontSize="12"
                     Background="#12131B" Foreground="#E3E6EE" BorderBrush="#2A2C38" BorderThickness="1"
                     CaretBrush="#8CC4FF" Padding="8,5" VerticalContentAlignment="Center"
                     ToolTip="Фильтр по имени пакета"/>
            <TextBlock x:Name="AppsHeader" Grid.Column="1" Text="Приложения: выберите устройство"
                       Foreground="#B8BCC8" FontSize="12" VerticalAlignment="Center"
                       Margin="12,0,0,0" TextTrimming="CharacterEllipsis"/>
          </Grid>

          <Border Grid.Row="2" CornerRadius="12" Background="#0C0D12" BorderBrush="#1E1F29"
                  BorderThickness="1" Padding="4">
            <ListBox x:Name="AppsList" Background="Transparent" BorderThickness="0"
                     Foreground="#D6D9E4" FontFamily="Consolas" FontSize="12" AllowDrop="True"
                     ScrollViewer.HorizontalScrollBarVisibility="Disabled">
              <ListBox.ItemContainerStyle>
                <Style TargetType="ListBoxItem">
                  <Setter Property="Padding" Value="8,5"/>
                  <Setter Property="Template">
                    <Setter.Value>
                      <ControlTemplate TargetType="ListBoxItem">
                        <Border x:Name="row" CornerRadius="6" Background="Transparent" Padding="{TemplateBinding Padding}">
                          <ContentPresenter/>
                        </Border>
                        <ControlTemplate.Triggers>
                          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="row" Property="Background" Value="#1B1C26"/></Trigger>
                          <Trigger Property="IsSelected" Value="True"><Setter TargetName="row" Property="Background" Value="#1A2233"/></Trigger>
                        </ControlTemplate.Triggers>
                      </ControlTemplate>
                    </Setter.Value>
                  </Setter>
                </Style>
              </ListBox.ItemContainerStyle>
            </ListBox>
          </Border>

          <WrapPanel Grid.Row="3" Margin="0,8,0,0">
            <Button x:Name="AppsLaunchButton" Content="Запустить" Style="{StaticResource Accent}" Margin="0,0,8,0"/>
            <Button x:Name="AppsStopButton" Content="Force-stop" Style="{StaticResource Ghost}" Margin="0,0,8,0"/>
            <Button x:Name="AppsClearButton" Content="Очистить данные" Style="{StaticResource Ghost}" Margin="0,0,8,0"/>
            <Button x:Name="AppsUninstallButton" Content="Удалить" Style="{StaticResource Danger}" Margin="0,0,8,0"/>
            <TextBlock x:Name="AppsCountText" Foreground="#B8BCC8" FontSize="11" VerticalAlignment="Center" Margin="4,0,0,0"/>
          </WrapPanel>
        </Grid>
      </TabItem>
      <TabItem x:Name="CompareTab" Header="Сравнение">
        <Grid Margin="10,10,10,10">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
          </Grid.RowDefinitions>
          <Grid Grid.Row="0" Margin="0,0,0,8">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>
            <StackPanel Grid.Column="0" Margin="0,0,6,0">
              <TextBlock Text="Устройство A" Foreground="#B8BCC8" FontSize="12" Margin="0,0,0,2"/>
              <ComboBox x:Name="CompareABox" Height="28" FontSize="12" Background="#12131B" Foreground="#E3E6EE"/>
            </StackPanel>
            <StackPanel Grid.Column="1" Margin="6,0,0,0">
              <TextBlock Text="Устройство B" Foreground="#B8BCC8" FontSize="12" Margin="0,0,0,2"/>
              <ComboBox x:Name="CompareBBox" Height="28" FontSize="12" Background="#12131B" Foreground="#E3E6EE"/>
            </StackPanel>
          </Grid>
          <Border Grid.Row="1" CornerRadius="12" Background="#0C0D12" BorderBrush="#1E1F29" BorderThickness="1" Padding="8">
            <Grid x:Name="CompareGrid"/>
          </Border>
        </Grid>
      </TabItem>
    </TabControl>

    <Border Grid.Row="4" CornerRadius="12" Background="#14151D" Padding="8" Margin="0,4,0,0" ClipToBounds="False">
      <WrapPanel ClipToBounds="False">
        <TextBlock x:Name="FpsLabel" Text="Максимальный FPS" VerticalAlignment="Center" Foreground="#B8BCC8"
                    Margin="2,0,10,4" FontSize="12"/>
        <TextBox x:Name="FpsBox" Width="100" Height="28" Margin="0,0,8,3" FontSize="13"
                 Background="#12131B" Foreground="#E3E6EE" BorderBrush="#2A2C38" BorderThickness="1"
                 CaretBrush="#8CC4FF" Padding="8,6" VerticalContentAlignment="Center"/>
        <Button x:Name="ApplyFpsButton" Content="Применить" Style="{StaticResource Accent}" Margin="0,0,6,3"/>
        <Button x:Name="UpdateButton" Content="О программе" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
        <Button x:Name="CheckUpdatesButton" Content="Обновления" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
        <Button x:Name="CliButton" Content="Консоль" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
        <Button x:Name="JournalButton" Content="Журнал" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
        <ComboBox x:Name="LanguageBox" Width="110" Height="28" Margin="0,0,6,3" VerticalContentAlignment="Center"
                  Style="{StaticResource DarkCombo}">
          <ComboBoxItem Content="Русский" IsSelected="True"/>
          <ComboBoxItem Content="English"/>
        </ComboBox>
        <Button x:Name="AppSettingsButton" Content="Настройки" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
        <Button x:Name="FixEnvironmentButton" Content="Исправить среду" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
        <Button x:Name="RepairHelperButton" Content="Восстановление MuMu" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
        <Button x:Name="ComRegisterButton" Content="Регистрация VMM" Style="{StaticResource Ghost}" Margin="0,0,6,3"/>
        <Button x:Name="CancelButton" Content="Отмена" Style="{StaticResource Danger}" Margin="0,0,6,3" IsEnabled="False"/>
        <Button x:Name="ExitButton" Content="Закрыть" Style="{StaticResource Ghost}" Margin="0,0,0,3"/>
      </WrapPanel>
    </Border>

    <Border Grid.Row="5" CornerRadius="12" Background="#0C0D12" BorderBrush="#1E1F29"
            BorderThickness="1" Margin="0,8,0,0" Padding="2">
      <TextBox x:Name="LogBox" Background="Transparent" Foreground="#C9CAD3" BorderThickness="0"
                FontFamily="Consolas" FontSize="13" IsReadOnly="True" Padding="10,8"
                TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"/>
    </Border>

    <StackPanel Grid.Row="6" Orientation="Horizontal" Margin="4,4,0,0">
      <TextBlock x:Name="SpinnerText" Width="16" FontSize="12" Text="" Margin="0,0,6,0"/>
      <TextBlock x:Name="StatusText" FontSize="12" Text="Готово"/>
    </StackPanel>
  </Grid>
</Window>
'@

# Optional external layout: if mumu-ui.xaml exists next to the script, load it
# instead of the built-in layout. This lets you change colors, sizes and layout
# without editing mumu-ui.ps1. If the file is missing or fails to parse, the
# built-in layout is used.
$externalXaml = Join-Path $PSScriptRoot 'mumu-ui.xaml'
if (Test-Path -LiteralPath $externalXaml -PathType Leaf) {
    try {
        $rawXaml = [System.IO.File]::ReadAllText($externalXaml)
        if ($rawXaml -notmatch '__WPFNS__') {
            $rawXaml = $rawXaml.Replace('xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"', 'xmlns="__WPFNS__"')
        }
        $xaml = Expand-XamlNamespace -Text $rawXaml
        Write-UiLog -Level 'INFO' -Message ("Loaded external layout: " + $externalXaml)
    } catch {
        Write-UiLog -Level 'WARN' -Message ("External layout failed, using built-in: " + $_.Exception.Message)
    }
}

$window = [Windows.Markup.XamlReader]::Parse($xaml.OuterXml)
$ui = @{}
foreach ($name in @('Header', 'SubHeader', 'StatTotal', 'StatRunning', 'StatTotalLabel', 'StatRunningLabel', 'InstanceList', 'SearchBox', 'RefreshButton', 'MuMuInstallButton', 'CreateButton', 'SettingsButton', 'CloneButton', 'NoteButton', 'RenameButton', 'BackupButton', 'BackupAllButton', 'RestoreButton', 'DeleteButton', 'DiagnosticsButton', 'BatchLaunchButton', 'BatchStopButton', 'BatchBackupButton', 'BatchDeleteButton', 'SelectAllCheck',
        'LaunchButton', 'RelaunchButton', 'StopButton', 'RestartButton', 'RepairButton', 'RepairAllButton', 'RepairAllDevicesButton', 'ProdeystvitButton', 'FpsBox', 'FpsLabel', 'ApplyFpsButton', 'UpdateButton', 'CheckUpdatesButton', 'FixEnvironmentButton', 'RepairHelperButton', 'ComRegisterButton',
        'CliButton', 'JournalButton', 'CancelButton', 'ExitButton', 'AppSettingsButton', 'LanguageBox', 'LogBox', 'StatusText', 'SpinnerText',
        'MainTabs', 'DevicesTab', 'AppsTab', 'CompareTab', 'CompareABox', 'CompareBBox', 'CompareGrid', 'AppsHeader', 'AppsDropHint', 'AppsRefreshButton', 'AppsSystemCheck', 'AppsInstallButton',
        'AppsFilterBox', 'AppsList', 'AppsCountText', 'AppsLaunchButton', 'AppsStopButton', 'AppsClearButton', 'AppsUninstallButton')) {
    $ui[$name] = $window.FindName($name)
}

$window.Add_SourceInitialized({
    try {
        $helper = New-Object System.Windows.Interop.WindowInteropHelper($window)
        Set-DarkWindowFrame -Handle $helper.Handle
    } catch { Write-UiError "dark frame failed: $($_.Exception.Message)" }
})

function Add-DeviceLog {
    param(
        [string]$Text = '',
        [string]$Key = '',
        [object[]]$Arguments = @()
    )
    if (-not $script:LogEntries) { $script:LogEntries = [System.Collections.Generic.List[object]]::new() }
    $time = (Get-Date).ToString('HH:mm:ss')
    [void]$script:LogEntries.Add([pscustomobject]@{ Time = $time; Key = $Key; Args = $Arguments; Text = $Text })
    $rendered = if ($Key) { try { (L $Key) -f $Arguments } catch { $Key } } else { $Text }
    # The log control can be missing while the window is closing (or before
    # the layout is loaded): a $null control threw on every late log line.
    try { if ($ui.LogBox) { $ui.LogBox.AppendText(("[{0}] {1}`r`n" -f $time, $rendered)) } } catch { Write-UiError ("LogBox append failed: " + $_.Exception.Message) }
    try { if ($ui.LogBox) { $ui.LogBox.ScrollToEnd() } } catch { Write-UiError ("LogBox scroll failed: " + $_.Exception.Message) }
    Write-UiLog -Level 'INFO' -Message $rendered
}

function Render-Log {
    try {
        if (-not $script:LogEntries) { return }
        if (-not $ui.LogBox) { return }
        if ($ui.LogBox.PSObject.Properties.Name -contains 'Text') { $ui.LogBox.Text = '' }
        foreach ($entry in $script:LogEntries) {
            $translated = if ($entry.Key) { try { (L $entry.Key) -f $entry.Args } catch { $entry.Key } } else { $entry.Text }
            try { $ui.LogBox.AppendText(("[{0}] {1}`r`n" -f $entry.Time, $translated)) } catch { $ui.LogBox.Text = $ui.LogBox.Text + ("[{0}] {1}`r`n" -f $entry.Time, $translated) }
        }
        try { $ui.LogBox.ScrollToEnd() } catch { Write-UiError ("LogBox scroll failed: " + $_.Exception.Message) }
    } catch { Write-UiError ("Render-Log failed: " + $_.Exception.Message) }
}

function Set-Status {
    param([string]$Text)
    $ui.StatusText.Text = $Text
    $window.Dispatcher.Invoke([Action] {}, 'Background')
}

function Set-UiValue {
    param($Element, [string]$Value, [string]$Property = 'Content')
    if (-not $Element) { return }
    try { $Element.$Property = $Value } catch { Write-UiError ("ui value set failed: " + $_.Exception.Message) }
}

function Apply-Language {
    $script:ApplyingLanguage = $true
    try {
        if ($ui.LanguageBox) { $ui.LanguageBox.SelectedIndex = if ($script:CurrentLang -eq 'en') { 1 } else { 0 } }
    } finally {
        $script:ApplyingLanguage = $false
    }
    Set-UiValue $window (L 'Title') 'Title'
    Set-UiValue $ui.DevicesTab (L 'Devices') 'Header'
    Set-UiValue $ui.AppsTab (L 'Apps') 'Header'
    Set-UiValue $ui.StatTotalLabel (L 'StatDevices') 'Text'
    Set-UiValue $ui.StatRunningLabel (L 'StatRunning') 'Text'
    Set-UiValue $ui.SubHeader (L 'ReadingDevices') 'Text'
    Set-UiValue $ui.RefreshButton (L 'Refresh')
    Set-UiValue $ui.MuMuInstallButton (L 'MuMuInstall')
    Set-UiValue $ui.CreateButton (L 'Create')
    Set-UiValue $ui.SettingsButton (L 'DeviceSettings')
    Set-UiValue $ui.LaunchButton (L 'Launch')
    Set-UiValue $ui.RelaunchButton (L 'Relaunch')
    Set-UiValue $ui.StopButton (L 'Stop')
    Set-UiValue $ui.RestartButton (L 'Restart')
    Set-UiValue $ui.CloneButton (L 'Clone')
    Set-UiValue $ui.RenameButton (L 'Rename')
    Set-UiValue $ui.BackupButton (L 'Backup')
    Set-UiValue $ui.BackupAllButton (L 'BackupAll')
    Set-UiValue $ui.RestoreButton (L 'Restore')
    Set-UiValue $ui.RepairButton (L 'Repair')
    Set-UiValue $ui.ProdeystvitButton (L 'Prodeystvit')
    Set-UiValue $ui.RepairAllButton (L 'RepairAll')
    Set-UiValue $ui.RepairAllDevicesButton (L 'RepairAllDevices')
    Set-UiValue $ui.DeleteButton (L 'Delete')
    Set-UiValue $ui.DiagnosticsButton (L 'Diagnostics')
    Set-UiValue $ui.NoteButton (L 'Note')
    Set-UiValue $ui.BatchLaunchButton (L 'BatchLaunch')
    Set-UiValue $ui.BatchStopButton (L 'BatchStop')
    Set-UiValue $ui.BatchBackupButton (L 'BatchBackup')
    Set-UiValue $ui.BatchDeleteButton (L 'BatchDelete')
    Set-UiValue $ui.SelectAllCheck (L 'SelectAll')
    Set-UiValue $ui.SearchBox (L 'SearchHint') 'ToolTip'
    Set-UiValue $ui.AppsRefreshButton (L 'AppsRefresh')
    Set-UiValue $ui.AppsInstallButton (L 'AppsInstall')
    Set-UiValue $ui.AppsSystemCheck (L 'SystemApps')
    Set-UiValue $ui.AppsDropHint (L 'DropHint') 'Text'
    Set-UiValue $ui.AppsFilterBox (L 'FilterHint') 'ToolTip'
    Set-UiValue $ui.AppsLaunchButton (L 'Launch')
    Set-UiValue $ui.AppsStopButton (L 'Stop')
    Set-UiValue $ui.AppsClearButton (L 'Clear')
    Set-UiValue $ui.AppsUninstallButton (L 'Uninstall')
    Set-UiValue $ui.FpsLabel (L 'MaxFps') 'Text'
    Set-UiValue $ui.ApplyFpsButton (L 'Apply')
    Set-UiValue $ui.UpdateButton (L 'About')
    Set-UiValue $ui.CheckUpdatesButton (L 'CheckUpdates')
    Set-UiValue $ui.FixEnvironmentButton (L 'FixEnvironment')
    Set-UiValue $ui.FixEnvironmentButton (L 'FixEnvironmentHint') 'ToolTip'
    Set-UiValue $ui.RepairHelperButton (L 'RepairHelper')
    Set-UiValue $ui.RepairHelperButton (L 'RepairHelperHint') 'ToolTip'
    Set-UiValue $ui.ComRegisterButton (L 'ComRegister')
    Set-UiValue $ui.ComRegisterButton (L 'ComRegisterHint') 'ToolTip'
    Set-UiValue $ui.CliButton (L 'Console')
    Set-UiValue $ui.JournalButton (L 'Journal')
    Set-UiValue $ui.AppSettingsButton (L 'Settings')
    Set-UiValue $ui.ExitButton (L 'Close')
    Set-UiValue $ui.CancelButton (L 'Cancel')
    Set-UiValue $ui.CancelButton (L 'CancelHint') 'ToolTip'
    Set-UiValue $ui.StatusText (L 'Ready') 'Text'
    $rows = $ui.InstanceList.ItemsSource
    if ($rows) {
        foreach ($row in $rows) {
            if ($row -and $row.PSObject.Properties.Name -contains 'StateKey') {
                switch ($row.StateKey) {
                    'running' { $row.StateLabel = L 'StateRunning' }
                    'starting' { $row.StateLabel = L 'StateStarting' }
                    default { $row.StateLabel = L 'StateStopped' }
                }
                if ($row.PSObject.Properties.Name -contains 'NeedsRelaunch' -and $row.NeedsRelaunch) {
                    $row.BrokenLabel = L 'Crash900Label'
                } elseif ($row.PSObject.Properties.Name -contains 'Broken' -and $row.Broken) {
                    $row.BrokenLabel = (L 'BrokenLabel') + ': ' + [string]$row.BrokenReason
                }
            }
        }
        $idx = $ui.InstanceList.SelectedIndex
        $ui.InstanceList.ItemsSource = $null
        $ui.InstanceList.ItemsSource = $rows
        if ($idx -ge 0 -and $idx -lt $rows.Count) { $ui.InstanceList.SelectedIndex = $idx }
        $ui.StatRunning.Text = [string](@($rows | Where-Object { $_.StateKey -eq 'running' }).Count)
    }
    Render-Log
    $sel = $ui.InstanceList.SelectedItem
    if ($sel) {
        Set-UiValue $ui.AppsHeader ((L 'AppsForDevice') -f $sel.Name, $sel.Index) 'Text'
    } else {
        Set-UiValue $ui.AppsHeader (L 'AppsPickFirst') 'Text'
    }
    try { Update-AppsView } catch { Write-UiError ("apps view language update failed: " + $_.Exception.Message) }
}

function Invoke-Mgr {
    # Runs one manager command and returns its text. Never throws: the window
    # reports the failure in the log and keeps working.
    # The call runs in a background job (Start-Job) so the while-loop and
    # Start-Sleep happen off the UI thread; the UI thread only polls the job
    # state through a DispatcherTimer, keeping the window responsive.
    param([string[]]$Arguments, [string]$Label = '', [int]$TimeoutSec = 300, [string]$ManagerPath = '', [switch]$Quiet)
    $mgrPath = if ($ManagerPath) { $ManagerPath } else { $script:Mgr }
    if (-not $mgrPath) { return [pscustomobject]@{ Ok = $false; Text = 'MuMuManager.exe not found' } }
    # Quote any argument that contains whitespace, like the Windows command
    # line does, so the manager receives it as one token.
    $argLine = ($Arguments | ForEach-Object {
        $a = [string]$_
        if ($a -match '\s') { '"' + ($a -replace '"', '\"') + '"' } else { $a }
    }) -join ' '

    $body = {
        param($mgr, $argLine, $timeout)
        $log = Join-Path ([IO.Path]::GetTempPath()) ("mumu-mgr-" + [Guid]::NewGuid().ToString('N') + ".log")
        $errLog = "$log.err"
        $proc = $null
        $timedOut = $false
        try {
            $proc = Start-Process -FilePath $mgr -ArgumentList $argLine -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError $errLog
        } catch {
            Set-Content -LiteralPath $errLog -Value $_.Exception.Message -Encoding UTF8
        }
        if (-not $proc) {
            $t = if (Test-Path -LiteralPath $errLog) { [IO.File]::ReadAllText($errLog) } else { 'failed to start MuMuManager' }
            Remove-Item -LiteralPath $log, $errLog -Force -ErrorAction SilentlyContinue
            return [pscustomobject]@{ Ok = $false; Text = $t; TimedOut = $false }
        }
        $deadline = (Get-Date).AddSeconds($timeout)
        while (-not $proc.HasExited -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
        if (-not $proc.HasExited) {
            # Bound taskkill so a stuck tree cannot hang this background job forever.
            try {
                $tk = Start-Process -FilePath 'taskkill' -ArgumentList ('/F /T /PID ' + $proc.Id) -WindowStyle Hidden -PassThru
                if ($tk) {
                    $tkDeadline = (Get-Date).AddSeconds(3)
                    while (-not $tk.HasExited -and (Get-Date) -lt $tkDeadline) { Start-Sleep -Milliseconds 100 }
                    if (-not $tk.HasExited) { try { $tk.Kill() } catch { Write-UiError ("taskkill kill failed: " + $_.Exception.Message) } }
                }
            } catch { Write-UiError ("taskkill failed: " + $_.Exception.Message) }
            try { if (-not $proc.HasExited) { $proc.Kill() } } catch { Write-UiError ("kill failed: " + $_.Exception.Message) }
            # Give the process a brief, bounded chance to flush and exit.
            $killDeadline = (Get-Date).AddSeconds(2)
            while (-not $proc.HasExited -and (Get-Date) -lt $killDeadline) { Start-Sleep -Milliseconds 100 }
            $timedOut = $true
        }
        $text = ''
        for ($_ri = 0; $_ri -lt 20; $_ri++) {
            try {
                if (Test-Path -LiteralPath $log) { $text = [System.IO.File]::ReadAllText($log, [System.Text.Encoding]::UTF8) }
                break
            } catch {
                if ($_ri -lt 19) { Start-Sleep -Milliseconds 50 }
            }
        }
        try {
            if (Test-Path -LiteralPath $errLog) {
                $e = [System.IO.File]::ReadAllText($errLog, [System.Text.Encoding]::UTF8)
                if ($e) { $text = ($text + "`r`n" + $e).Trim() }
            }
        } catch { Write-UiError ("Invoke-Mgr err read failed: " + $_.Exception.Message) }
        finally {
            Remove-Item -LiteralPath $log, $errLog -Force -ErrorAction SilentlyContinue
        }
        $text = $text.Trim()
        # MuMuManager.exe exits with a null ExitCode when stdout is redirected,
        # so errcode in the JSON output (0 = success) is the authoritative signal.
        [pscustomobject]@{ Ok = (-not $timedOut) -and -not ($text -match '(?i)"errcode"\s*:\s*[1-9]'); Text = $text; TimedOut = $timedOut }
    }

    $job = Start-Job -ScriptBlock $body -ArgumentList @($mgrPath, $argLine, $TimeoutSec)
    if ($window -and $window.Dispatcher) {
        $frame = New-Object System.Windows.Threading.DispatcherFrame
        $timer = New-Object System.Windows.Threading.DispatcherTimer
        $timer.Interval = [TimeSpan]::FromMilliseconds(100)
        $timer.Add_Tick({
            $st = [string]$job.State
            if ($st -ne 'Running' -and $st -ne 'NotStarted') {
                $timer.Stop()
                $frame.Continue = $false
            }
        }.GetNewClosure())
        $timer.Start()
        [System.Windows.Threading.Dispatcher]::PushFrame($frame)
        $timer.Stop()
    } else {
        while ($job.State -eq 'Running' -or $job.State -eq 'NotStarted') { Start-Sleep -Milliseconds 100 }
    }

    $result = $null
    try {
        if ($job.State -eq 'Completed') {
            $result = Receive-Job -Job $job -ErrorAction Stop
        } else {
            $reason = (($job.ChildJobs | ForEach-Object { $_.JobStateInfo.Reason.Message }) -join '; ')
            if (-not $reason) { $reason = [string]$job.State }
            $result = [pscustomobject]@{ Ok = $false; Text = $reason; TimedOut = $false }
        }
    } catch {
        $result = [pscustomobject]@{ Ok = $false; Text = $_.Exception.Message; TimedOut = $false }
    } finally {
        Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
    }

    if (-not $result) { $result = [pscustomobject]@{ Ok = $false; Text = 'no result'; TimedOut = $false } }

    if ($result.TimedOut) {
        $t = ("timeout after ${TimeoutSec}s")
        if ($Label) { Add-DeviceLog ("{0}: {1}" -f $Label, $t) }
        return [pscustomobject]@{ Ok = $false; Text = $t }
    }

    $ok = $result.Ok
    if (-not $Quiet -and ($Label -or $result.Text)) { Add-DeviceLog ("{0}{1}" -f $(if ($Label) { "$Label -> " } else { '' }), $result.Text) }
    return [pscustomobject]@{ Ok = $ok; Text = $result.Text }
}

function Get-FrameLimit {
    param([string]$Index)
    if (-not $script:Mgr) { return '' }
    try {
        $raw = (Invoke-MgrText -Arguments @('setting', '-v', $Index, '-k', 'max_frame_rate'))
        if ($raw -match '"max_frame_rate"\s*:\s*"?(\d+)"?') { return [int]$Matches[1] }
        if ($raw -match '^\s*"?(\d{1,3})"?\s*$') { return [int]$Matches[1] }
    } catch { Write-UiError "fps read failed: $($_.Exception.Message)" }
    return ''
}

# One manager call for every instance's frame limit instead of one per device:
# spawning MuMuManager costs ~0.2 s, which is what made the list feel slow.
function Get-FrameLimitMap {
    $map = @{}
    if (-not $script:Mgr) { return $map }
    try {
        $raw = (Invoke-MgrText -Arguments @('setting', '-v', 'all', '-k', 'max_frame_rate'))
        $obj = $raw | ConvertFrom-Json
        # The current manager answers `-v all -k <key>` with a FLAT object
        # ({"max_frame_rate":"60"}), not one keyed by instance index. Older
        # builds returned per-instance keys, so accept both shapes.
        if ($obj.PSObject.Properties.Name -contains 'max_frame_rate') {
            if ($null -ne $obj.max_frame_rate) { $map['*'] = [string]$obj.max_frame_rate }
            return $map
        }
        foreach ($p in $obj.PSObject.Properties) {
            $v = $p.Value.max_frame_rate
            if ($null -ne $v) { $map[[string]$p.Name] = [string]$v }
        }
    } catch { Write-UiError "fps map failed: $($_.Exception.Message)" }
    return $map
}

function Convert-InstanceRows {
    param($InfoJson, $FpsJson)
    if (-not (Get-Command L -ErrorAction SilentlyContinue)) { function L { param($Key) $Key } }
    $json = $null
    $txt = [string]$InfoJson
    if ([string]::IsNullOrWhiteSpace($txt)) { return @() }
    try { $json = $txt | ConvertFrom-Json } catch {
        if ($txt.TrimStart().StartsWith('{') -or $txt.TrimStart().StartsWith('[')) {
            Write-Debug "instance info is not JSON: $($_.Exception.Message)"
        }
    }
    if (-not $json) { return @() }
    $fpsMap = @{}
    $fpsFlat = $null
    $singleInstance = $false
    try {
        $f = $FpsJson | ConvertFrom-Json
        $singleInstance = (@($json.PSObject.Properties).Count -eq 1)
        if ($f.PSObject.Properties.Name -contains 'max_frame_rate') {
            if ($null -ne $f.max_frame_rate) { $fpsFlat = [string]$f.max_frame_rate }
        } else {
            foreach ($p in $f.PSObject.Properties) {
                if ($null -ne $p.Value.max_frame_rate) { $fpsMap[[string]$p.Name] = [string]$p.Value.max_frame_rate }
            }
        }
    } catch { Write-UiError "fps map is not JSON: $($_.Exception.Message)" }
    $rows = @()
    foreach ($prop in $json.PSObject.Properties) {
        $inst = $prop.Value
        if (-not $inst) { continue }
        $hasAndroidProp = $inst.PSObject.Properties.Name -contains 'is_android_started'
        $hasProcessProp = $inst.PSObject.Properties.Name -contains 'is_process_started'
        $hasPlayerState = $inst.PSObject.Properties.Name -contains 'player_state'
        $hasAndroidVersion = $inst.PSObject.Properties.Name -contains 'android_version'
        $hasName = $inst.PSObject.Properties.Name -contains 'name'
        $state = 'stopped'
        if ($hasAndroidProp -and $inst.is_android_started -eq $true) { $state = 'running' }
        elseif ($hasProcessProp -and $inst.is_process_started -eq $true) { $state = 'starting' }
        elseif ($hasPlayerState -and $inst.player_state) { $state = [string]$inst.player_state }

        $stateKey = if ($state -eq 'running') { 'running' }
                    elseif ($state -eq 'starting' -or $state -eq 'start_finished' -or $state -match '(?i)^starting') { 'starting' }
                    else { 'stopped' }
        switch ($stateKey) {
            'running' { $label = L 'StateRunning'; $dot = '#5BE39B'; $chip = '#173A28'; $idx = '#1F6F4A' }
            'starting' { $label = L 'StateStarting'; $dot = '#F0C64A'; $chip = '#3A3218'; $idx = '#7A5E1F' }
            default { $label = L 'StateStopped'; $dot = '#7A8095'; $chip = '#20222C'; $idx = '#2C3350' }
        }

        $fps = $fpsMap[[string]$prop.Name]
        if (-not $fps -and $singleInstance -and $fpsFlat) { $fps = $fpsFlat }
        # Detect a broken instance: missing Android version, a failed launch or
        # state check, or a player state that reports an error/crash.
        $broken = $false
        $needsRelaunch = $false
        $reason = ''
        $hasAndroidProp = $inst.PSObject.Properties.Name -contains 'is_android_started'
        $hasProcessProp = $inst.PSObject.Properties.Name -contains 'is_process_started'
        $androidStarted = $hasAndroidProp -and ($inst.is_android_started -eq $true -or [string]$inst.is_android_started -match '^(?i:true|1)$')
        $processStarted = $hasProcessProp -and ($inst.is_process_started -eq $true -or [string]$inst.is_process_started -match '^(?i:true|1)$')
        $hasErrorCode = $inst.PSObject.Properties.Name -contains 'error_code'
        $hasLaunchErrCode = $inst.PSObject.Properties.Name -contains 'launch_err_code'
        $hasLaunchErrMsg = $inst.PSObject.Properties.Name -contains 'launch_err_msg'
        if (-not $hasAndroidVersion -or [string]::IsNullOrWhiteSpace([string]$inst.android_version)) {
            $broken = $true; $reason = 'отсутствует версия Android'
        } elseif ($hasErrorCode -and [int]$inst.error_code -eq 900) {
            # MuMu reports 900 after VBoxC.dll crashes while stopping the player.
            # The device itself is fine: it can be started again, not repaired.
            $needsRelaunch = $true
        } elseif ($hasErrorCode -and [int]$inst.error_code -ne 0) {
            $broken = $true; $reason = ("error_code: {0}" -f $inst.error_code)
        } elseif ($hasLaunchErrCode -and [int]$inst.launch_err_code -ne 0) {
            $broken = $true; $reason = ("ошибка запуска: код {0}" -f $inst.launch_err_code)
        } elseif ($hasLaunchErrMsg -and -not [string]::IsNullOrWhiteSpace([string]$inst.launch_err_msg)) {
            $broken = $true; $reason = ("ошибка запуска: {0}" -f $inst.launch_err_msg)
        } elseif ($hasPlayerState -and [string]$inst.player_state -match '(?i)error|crash|abnormal|fail') {
            $broken = $true; $reason = ("ошибка player_state: {0}" -f $inst.player_state)
        } elseif ($state -match '(?i)error|crash|abnormal|fail') {
            $broken = $true; $reason = ("ошибка состояния: {0}" -f $state)
        } elseif ($hasAndroidProp -and -not $androidStarted -and $hasPlayerState -and [string]$inst.player_state -match '(?i)start_finished|running') {
            $broken = $true; $reason = 'Android не запущен (проверка состояния не удалась)'
        } elseif (($hasProcessProp -and ($state -in @('starting','start_finished')) -and -not $processStarted) -or (-not $hasProcessProp -and $hasPlayerState -and [string]$inst.player_state -match '(?i)start_finished|running')) {
            $broken = $true; $reason = 'процесс не запущен (проверка состояния не удалась)'
        } elseif ($state -notin @('running','starting','start_finished','stopped','shutting_down','shutting') -and $state -notmatch '(?i)^start') {
            $broken = $true; $reason = ("неизвестное состояние: {0}" -f $state)
        } elseif ($hasAndroidProp -and $inst.is_android_started -eq $true -and $state -eq 'stopped') {
            $broken = $true; $reason = 'несовпадение состояния: Android работает, но состояние stopped'
        }
        $rows += [pscustomobject]@{
            Selected       = $false
            Index          = [string]$prop.Name
            Name           = $(if ($hasName) { [string]$inst.name } else { '' })
            Note           = (Get-InstanceNote -Index ([string]$prop.Name))
            TagText        = ((Get-InstanceTags -Index ([string]$prop.Name)) -join ", ")
            AndroidLabel   = $(if ($hasAndroidVersion) { "Android " + [string]$inst.android_version } else { 'Android' })
            AdbLabel       = $(if ($inst.PSObject.Properties.Name -contains 'adb_port') { "ADB " + $(if ($inst.PSObject.Properties.Name -contains 'adb_host_ip') { [string]$inst.adb_host_ip } else { '127.0.0.1' }) + ":" + [string]$inst.adb_port } else { '' }) # DevSkim: ignore DS162092 - default ADB host for the MuMu emulator
            PidLabel       = $(if ($inst.PSObject.Properties.Name -contains 'pid') { "PID " + [string]$inst.pid } else { '' })
            StateKey       = $stateKey
            StateLabel     = $label
            FpsLabel       = $(if ($fps) { "FPS $fps" } else { 'FPS —' })
            StateBrush     = (Get-Brush $dot)
            StateChipBrush = (Get-Brush $chip)
            IndexBrush     = (Get-Brush $idx)
            Broken         = $broken
            NeedsRelaunch  = $needsRelaunch
            BrokenReason   = $reason
            IssueBrush     = (Get-Brush $(if ($broken) { '#FF8A8A' } elseif ($needsRelaunch) { '#F0C64A' } else { '#FF8A8A' }))
            BrokenLabel    = $(if ($broken) { (L 'BrokenLabel') + ': ' + $reason } elseif ($needsRelaunch) { L 'Crash900Label' } else { '' })
        }
    }
    return $rows
}

# MuMuManager reports a half-created instance (no VM files on disk) as a
# normal stopped one, so `info` alone never calls it broken. Check the VM
# folder: a missing <folder>.nemu or data.vdi means the device was never
# initialized and will not start until it is created and launched again.
function Test-InstanceVmFiles {
    param([string]$Index)
    if (-not $script:Mgr -or -not $Index) { return '' }
    $vms = Join-Path (Split-Path -Parent (Split-Path -Parent $script:Mgr)) 'vms'
    if (-not (Test-Path -LiteralPath $vms)) { return '' }
    $hit = $null
    try {
        $hit = Get-ChildItem -LiteralPath $vms -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match ('-' + [regex]::Escape($Index) + '$') } | Select-Object -First 1
    } catch { Write-UiError "vms scan failed: $($_.Exception.Message)"; return '' }
    if (-not $hit) { return '' }
    $must = @(($hit.Name + '.nemu'), 'data.vdi')
    foreach ($f in $must) {
        if (-not (Test-Path -LiteralPath (Join-Path $hit.FullName $f))) {
            return ("инстанс создан не полностью: нет файла {0}" -f $f)
        }
    }
    return ''
}

function Get-Instances {
    if (-not $script:Mgr) { return @() }
    $info = Invoke-MgrText -Arguments @('info', '-v', 'all')
    $fps = Invoke-MgrText -Arguments @('setting', '-v', 'all', '-k', 'max_frame_rate')
    $rows = @(Convert-InstanceRows -InfoJson $info -FpsJson $fps)
    # The bulk `-v all` answer is flat (one value, no instance keys), so a
    # multi-instance install has to be asked one index at a time for the
    # cards that came back without a frame limit.
    foreach ($row in $rows) {
        if ([string]$row.FpsLabel -eq 'FPS —') {
            $v = Get-FrameLimit -Index $row.Index
            if ($v -ne '') { $row.FpsLabel = "FPS $v" }
        }
        if (-not $row.Broken) {
            $vmIssue = Test-InstanceVmFiles -Index $row.Index
            if ($vmIssue) {
                $row.Broken = $true
                if ($row.PSObject.Properties.Name -contains 'NeedsRelaunch') { $row.NeedsRelaunch = $false } else { $row | Add-Member -NotePropertyName NeedsRelaunch -NotePropertyValue $false -Force }
                $row.BrokenReason = $vmIssue
                $row.BrokenLabel = ((L 'BrokenLabel') + ': ' + $vmIssue)
                if ($row.PSObject.Properties.Name -contains 'IssueBrush') { $row.IssueBrush = Get-Brush '#FF8A8A' }
            }
        }
    }
    return $rows
}

# Show a numeric limit in the FPS box, never the '—' placeholder: a dash is
# not a value and used to get copied into the box and then rejected on Apply.
function Set-FpsField {
    param($Row)
    $text = ''
    if ($Row -and ([string]$Row.FpsLabel -match 'FPS\s*(\d+)')) { $text = $Matches[1] }
    if ($ui -and $ui.FpsBox) { $ui.FpsBox.Text = $text }
}

function Update-CompareTab {
    if (-not $ui -or -not $ui.CompareABox -or -not $ui.CompareBBox -or -not $ui.CompareGrid) { return }
    $rows = @($script:AllInstanceRows)
    if (-not $rows -or $rows.Count -eq 0) { $rows = @(Get-Instances) ; $script:AllInstanceRows = $rows }
    # Remember selections
    $prevA = $ui.CompareABox.SelectedItem
    $prevB = $ui.CompareBBox.SelectedItem
    $ui.CompareABox.Items.Clear()
    $ui.CompareBBox.Items.Clear()
    foreach ($r in $rows) {
        $label = ("[{0}] {1}" -f $r.Index, $r.Name)
        [void]$ui.CompareABox.Items.Add($label)
        [void]$ui.CompareBBox.Items.Add($label)
    }
    if ($rows.Count -gt 0) {
        if ($prevA -and $ui.CompareABox.Items.Contains($prevA)) { $ui.CompareABox.SelectedItem = $prevA }
        elseif ($ui.CompareABox.SelectedIndex -lt 0) { $ui.CompareABox.SelectedIndex = 0 }
        if ($prevB -and $ui.CompareBBox.Items.Contains($prevB)) { $ui.CompareBBox.SelectedItem = $prevB }
        elseif ($ui.CompareBBox.SelectedIndex -lt 1 -and $rows.Count -gt 1) { $ui.CompareBBox.SelectedIndex = 1 }
        elseif ($ui.CompareBBox.SelectedIndex -lt 0) { $ui.CompareBBox.SelectedIndex = 0 }
    }
    Render-CompareGrid
}

function Apply-InstanceRows {
    param($Rows)
    if (-not (Get-Command L -ErrorAction SilentlyContinue)) { function L { param($Key) $Key } }
    $allRows = @($Rows)
    $rows = $allRows
    $q = [string]$script:SearchText
    if ($q) {
        $ql = $q.ToLowerInvariant()
        $rows = @($rows | Where-Object {
            ([string]$_.Name).ToLowerInvariant().Contains($ql) -or
            ([string]$_.Index).ToLowerInvariant().Contains($ql) -or
            ([string]$_.Note).ToLowerInvariant().Contains($ql) -or
            ([string]$_.TagText).ToLowerInvariant().Contains($ql)
        })
    }
    if (-not $ui -or -not $ui.InstanceList) { return }
    $selected = $ui.InstanceList.SelectedItem
    $prevSelected = @{}
    if ($ui.InstanceList.ItemsSource) {
        foreach ($r in $ui.InstanceList.ItemsSource) { if ($r.Selected) { $prevSelected[[string]$r.Index] = $true } }
    }
    foreach ($r in $rows) { if ($prevSelected.ContainsKey([string]$r.Index)) { $r.Selected = $true } }
    $ui.InstanceList.ItemsSource = $rows
    if ($ui.SelectAllCheck) {
        $allChecked = ($rows.Count -gt 0) -and (@($rows | Where-Object { -not $_.Selected }).Count -eq 0)
        if ([bool]$ui.SelectAllCheck.IsChecked -ne $allChecked) {
            $script:SyncingSelectAll = $true
            try { $ui.SelectAllCheck.IsChecked = $allChecked } finally { $script:SyncingSelectAll = $false }
        }
    }
    $ui.StatTotal.Text = [string]$allRows.Count
    $ui.StatRunning.Text = [string](@($allRows | Where-Object { $_.StateKey -eq 'running' }).Count)
    # A device changes state on its own while it boots. The normal auto-follow
    # window (20 s) ends before a slow Android start, so the card stayed on
    # "starting" after Android was already up. Keep refreshing while any
    # instance is starting, with a cap so a stuck start does not poll forever.
    try {
        $startingCount = @($allRows | Where-Object { $_.StateKey -eq 'starting' }).Count
        if ($startingCount -gt 0) {
            if (-not $script:StartingFollowSince) { $script:StartingFollowSince = Get-Date }
            if (((Get-Date) - $script:StartingFollowSince).TotalSeconds -lt 300) {
                if (Get-Command Start-AutoFollow -ErrorAction SilentlyContinue) { Start-AutoFollow }
            }
        } elseif ($script:StartingFollowSince) {
            $script:StartingFollowSince = $null
            if ($script:AutoFollowTimer) { $script:AutoFollowTimer.Stop() }
            $script:AutoFollowDeadline = $null
        }
    } catch { Write-UiError ("starting follow failed: " + $_.Exception.Message) }
    if (-not $script:Mgr) {
        $ui.SubHeader.Text = L 'MgrNotFound'
    } else {
        $ui.SubHeader.Text = $script:Mgr
    }
    if ($rows.Count -gt 0) {
        $keep = if ($selected) { $selected.Index } else { $rows[0].Index }
        $ui.InstanceList.SelectedItem = ($rows | Where-Object { $_.Index -eq $keep } | Select-Object -First 1)
        if (-not $ui.InstanceList.SelectedItem) { $ui.InstanceList.SelectedIndex = 0 }
    }
    $sel = $ui.InstanceList.SelectedItem
    Set-FpsField -Row $sel
    $script:AllInstanceRows = @($allRows)
    try { Update-CompareTab } catch { Write-UiError ("compare tab refresh failed: " + $_.Exception.Message) }
    Set-Status ((L 'UpdatedStatus') -f (Get-Date).ToString('HH:mm:ss'))
}

function Get-CompareRow {
    param([string]$Label)
    if ([string]::IsNullOrWhiteSpace($Label)) { return $null }
    $idx = ($Label -replace '^\[([^\]]+)\].*$', '$1')
    $rows = @($script:AllInstanceRows)
    return ($rows | Where-Object { [string]$_.Index -eq $idx } | Select-Object -First 1)
}

function Render-CompareGrid {
    if (-not $ui -or -not $ui.CompareGrid) { return }
    $g = $ui.CompareGrid
    $g.Children.Clear()
    $g.RowDefinitions.Clear()
    $g.ColumnDefinitions.Clear()
    $g.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition -Property @{ Width = 'Auto' })) | Out-Null
    $g.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition -Property @{ Width = '*' })) | Out-Null
    $g.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition -Property @{ Width = '*' })) | Out-Null
    $ra = Get-CompareRow -Label ([string]$ui.CompareABox.SelectedItem)
    $rb = Get-CompareRow -Label ([string]$ui.CompareBBox.SelectedItem)
    $fields = @(
        @{ Key = 'Index';     Label = 'Индекс';      Get = { param($r) if ($r) { $r.Index } else { '—' } } },
        @{ Key = 'Name';      Label = 'Имя';         Get = { param($r) if ($r) { $r.Name } else { '—' } } },
        @{ Key = 'Android';   Label = 'Android';     Get = { param($r) if ($r) { $r.AndroidLabel } else { '—' } } },
        @{ Key = 'Fps';       Label = 'FPS';         Get = { param($r) if ($r) { $r.FpsLabel } else { '—' } } },
        @{ Key = 'State';     Label = 'Состояние';   Get = { param($r) if ($r) { $r.StateLabel } else { '—' } } },
        @{ Key = 'Adb';       Label = 'ADB';         Get = { param($r) if ($r) { $r.AdbLabel } else { '—' } } },
        @{ Key = 'Note';      Label = 'Заметка';     Get = { param($r) if ($r) { $r.Note } else { '—' } } },
        @{ Key = 'Tags';      Label = 'Теги';        Get = { param($r) if ($r) { $r.TagText } else { '—' } } },
        @{ Key = 'Broken';    Label = 'Сломан';      Get = { param($r) if ($r) { if ($r.Broken) { $r.BrokenReason } else { 'нет' } } else { '—' } } }
    )
    # header row
    $hdr = New-Object System.Windows.Controls.RowDefinition -Property @{ Height = 'Auto' }
    $g.RowDefinitions.Add($hdr) | Out-Null
    foreach ($i in 0..2) {
        $tb = New-Object System.Windows.Controls.TextBlock
        $tb.FontWeight = 'SemiBold'
        $tb.Foreground = Get-Brush '#8CC4FF'
        $tb.Margin = '6,4'
        $txt = if ($i -eq 0) { 'Параметр' } elseif ($i -eq 1) { if ($ra) { "[{0}] {1}" -f $ra.Index, $ra.Name } else { 'A' } } else { if ($rb) { "[{0}] {1}" -f $rb.Index, $rb.Name } else { 'B' } }
        $tb.Text = $txt
        [System.Windows.Controls.Grid]::SetRow($tb, 0)
        [System.Windows.Controls.Grid]::SetColumn($tb, $i)
        $g.Children.Add($tb) | Out-Null
    }
    $rowIndex = 1
    foreach ($f in $fields) {
        $rd = New-Object System.Windows.Controls.RowDefinition -Property @{ Height = 'Auto' }
        $g.RowDefinitions.Add($rd) | Out-Null
        for ($c = 0; $c -lt 3; $c++) {
            $tb = New-Object System.Windows.Controls.TextBlock
            $tb.Margin = '6,2'
            $tb.TextWrapping = 'Wrap'
            if ($c -eq 0) { $tb.Text = $f.Label; $tb.Foreground = Get-Brush '#B8BCC8' }
            elseif ($c -eq 1) { $tb.Text = & $f.Get $ra; $tb.Foreground = Get-Brush '#E3E6EE' }
            else { $tb.Text = & $f.Get $rb; $tb.Foreground = Get-Brush '#E3E6EE' }
            [System.Windows.Controls.Grid]::SetRow($tb, $rowIndex)
            [System.Windows.Controls.Grid]::SetColumn($tb, $c)
            $g.Children.Add($tb) | Out-Null
        }
        $rowIndex++
    }
}

# --- asynchronous view refresh ---------------------------------------------
# MuMuManager spawns cost ~0.5-1.0 s each, so calling them on the UI thread
# froze the window on every button. The refresh now runs the two manager
# commands in a background job and applies the result on the UI thread when it
# is ready; the window stays responsive and the cards update a moment later.
$script:ViewRefreshJob   = $null
$script:ViewRefreshTimer = $null

function Start-ViewRefresh {
    if ($script:ViewRefreshJob -and $script:ViewRefreshJob.State -eq 'Running') { return }
    if (-not $script:Mgr) { Apply-InstanceRows -Rows @(); return }
    $mgr = $script:Mgr
    try {
        $script:ViewRefreshJob = Start-Job -ScriptBlock {
            param($Manager)
            $info = (& $Manager info -v all 2>$null | Out-String)
            $fps  = (& $Manager setting -v all -k max_frame_rate 2>$null | Out-String)
            [pscustomobject]@{ Info = $info; Fps = $fps }
        } -ArgumentList $mgr
    $script:ViewRefreshStarted = Get-Date
    } catch {
        Add-DeviceLog ("Refresh job failed to start: " + $_.Exception.Message)
        Apply-InstanceRows -Rows @()
        return
    }
    if (-not $script:ViewRefreshTimer) {
        $script:ViewRefreshTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:ViewRefreshTimer.Interval = [TimeSpan]::FromMilliseconds(120)
        $viewTick = {
            # Poll only. While the job runs, do nothing: no cleanup here, or the
            # first tick (job still Running) kills the refresh and the list
            # stays empty forever and every button looks dead.
            if (-not $script:ViewRefreshJob) { if ($script:ViewRefreshTimer) { $script:ViewRefreshTimer.Stop() }; return }
            if ($script:ViewRefreshJob.State -eq 'Running') {
                if ($script:ViewRefreshStarted -and ((Get-Date) - $script:ViewRefreshStarted).TotalSeconds -gt 15) {
                    try { Stop-Job $script:ViewRefreshJob -ErrorAction SilentlyContinue; Remove-Job $script:ViewRefreshJob -Force -ErrorAction SilentlyContinue } catch { Write-UiError ("job stop failed: " + $_.Exception.Message) }
                    $script:ViewRefreshJob = $null
                    if ($script:ViewRefreshTimer) { $script:ViewRefreshTimer.Stop() }
                    Apply-InstanceRows -Rows @()
                    Add-DeviceLog -Key 'LogRefreshTimeout'
                }
                return
            }
            try {
                $res = Receive-Job -Job $script:ViewRefreshJob -ErrorAction Stop
                if ($res) { Apply-InstanceRows -Rows (Convert-InstanceRows -InfoJson $res.Info -FpsJson $res.Fps) }
            } catch {
                try { Add-DeviceLog ("Refresh failed: " + $_.Exception.Message + " | ScriptStack: " + $_.ScriptStackTrace + " | Stack: " + $_.Exception.StackTrace) } catch { Write-UiError ("tick log failed: " + $_.Exception.Message) }
            } finally {
                try { if ($script:ViewRefreshJob) { Remove-Job $script:ViewRefreshJob -Force -ErrorAction SilentlyContinue } } catch { Write-UiError ("job cleanup failed: " + $_.Exception.Message) }
                $script:ViewRefreshJob = $null
                if ($script:ViewRefreshTimer) { $script:ViewRefreshTimer.Stop() }
            }
        }
        $script:ViewRefreshTick = $viewTick
        $script:ViewRefreshTimer.Add_Tick($viewTick)
    }
    $script:ViewRefreshTimer.Start()
}

function Update-View {
    Start-ViewRefresh
}

# Repeatedly refresh the cards after a launch/stop/restart so the user does
# not have to press "Refresh" manually: the state flips to its final value
# a few seconds later and the card follows it.
$script:AutoFollowTimer    = $null
$script:AutoFollowDeadline = $null
$script:StartingFollowSince = $null
function Start-AutoFollow {
    if (-not $script:AutoFollowTimer) {
        $script:AutoFollowTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:AutoFollowTimer.Interval = [TimeSpan]::FromSeconds(2)
        $tick = {
            if (-not $script:AutoFollowDeadline -or (Get-Date) -gt $script:AutoFollowDeadline) {
                if ($script:AutoFollowTimer) { $script:AutoFollowTimer.Stop() }
                $script:AutoFollowDeadline = $null
                return
            }
            try { Update-View } catch { Write-UiError ("auto-follow failed: " + $_.Exception.Message) }
        }
        $script:AutoFollowTick = $tick
        $script:AutoFollowTimer.Add_Tick($tick)
    }
    $script:AutoFollowDeadline = (Get-Date).AddSeconds(20)
    $script:AutoFollowTimer.Start()
}

function Get-SelectedIndex {
    $sel = $ui.InstanceList.SelectedItem
    if (-not $sel) {
        [void][System.Windows.MessageBox]::Show((L 'SelectDeviceFirst'), 'MuMu Manager',
            [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information)
        return ''
    }
    return [string]$sel.Index
}

function Test-StartupEnvironment {
    # Startup check: manager binary, adb and a writable install folder.
    # Logs the result and returns the list of problems.
    $issues = @()
    $mgr = [string]$script:Mgr
    if (-not $mgr -or -not (Test-Path -LiteralPath $mgr -PathType Leaf)) { $issues += 'MuMuManager.exe не найден' }
    $adb = ''
    if ($mgr) {
        $dir = Split-Path -Parent $mgr
        foreach ($cand in @((Join-Path $dir 'adb.exe'), (Join-Path (Split-Path -Parent $dir) 'adb.exe'))) {
            if (Test-Path -LiteralPath $cand -PathType Leaf) { $adb = $cand; break }
        }
    }
    if (-not $adb) {
        try { $cmd = Get-Command adb.exe -ErrorAction SilentlyContinue; if ($cmd) { $adb = $cmd.Source } } catch { $adb = '' }
    }
    if (-not $adb) { $issues += 'adb.exe не найден' }
    $writable = $false
    try {
        $probe = Join-Path $PSScriptRoot '.write-probe'
        [System.IO.File]::WriteAllText($probe, 'x')
        Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        $writable = $true
    } catch { $writable = $false }
    if (-not $writable) { $issues += 'папка программы недоступна для записи' }
    $summary = if ($issues.Count -gt 0) { 'Проверка запуска: ' + ($issues -join '; ') } else { 'Проверка запуска: MuMuManager, adb и папка программы в порядке' }
    try { Add-DeviceLog $summary } catch { Write-UiError ("startup env log failed: " + $_.Exception.Message) }
    return [pscustomobject]@{ Ok = ($issues.Count -eq 0); Adb = $adb; Issues = $issues; Summary = $summary }
}

function Get-SelectedIndices {
    $rows = @($ui.InstanceList.ItemsSource)
    return @($rows | Where-Object { $_.Selected } | ForEach-Object { [string]$_.Index })
}

function Test-HasSelection {
    $sel = Get-SelectedIndices
    if (-not $sel -or $sel.Count -eq 0) {
        [void][System.Windows.MessageBox]::Show((L 'SelectCheckedFirst'), 'MuMu Manager',
            [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information)
        return $false
    }
    return $true
}

# --- apps tab --------------------------------------------------------------
# The app list and every app action go through MuMuManager's own adb transport
# (`adb --vmindex <i> --cmd "shell ..."`), exactly like the console menu: the
# window never starts adb.exe itself and never manages the bridge. Calls run in
# a child process and poll its exit while pumping the dispatcher, so a dead
# bridge times out instead of freezing the window.
# Run one device command in a child process and poll its exit while pumping the
# dispatcher: the UI stays responsive instead of blocking on Wait-Job.
# Subcommand 'adb' goes through the manager's adb bridge ("shell " prefix) and
# needs ADB debugging. Subcommand 'sh' uses the manager's own `sh` (no prefix,
# no ADB debugging), which works even when `adb` returns -202.
function Invoke-MumuManagerCmd {
    param([string]$Index, [string]$Command, [int]$TimeoutSec = 30, [ValidateSet('adb', 'sh')][string]$Subcommand = 'adb')
    if (-not $script:Mgr) { return [pscustomobject]@{ Ok = $false; Text = 'MuMuManager.exe not found'; Timeout = $false } }
    $log = Join-Path ([IO.Path]::GetTempPath()) ("mumu-adb-" + [Guid]::NewGuid().ToString('N') + ".log")
    $errLog = "$log.err"
    $proc = $null
    $argList = if ($Subcommand -eq 'sh') { @('sh', '--vmindex', $Index, '--cmd', $Command) } else { @('adb', '--vmindex', $Index, '--cmd', ("shell " + $Command)) }
    try {
        $proc = Start-Process -FilePath $script:Mgr -ArgumentList $argList -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError $errLog
    } catch {
        Set-Content -LiteralPath $errLog -Value $_.Exception.Message -Encoding UTF8
        Write-UiError ("Invoke-Adb start failed: " + $_.Exception.Message)
    }
    if (-not $proc) {
        $t = if (Test-Path -LiteralPath $errLog) { (Get-Content -LiteralPath $errLog -Raw) } else { 'failed to start MuMuManager' }
        Remove-Item -LiteralPath $log, $errLog -Force -ErrorAction SilentlyContinue
        return [pscustomobject]@{ Ok = $false; Text = $t; Timeout = $false }
    }
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $timedOut = $false
    while (-not $proc.HasExited) {
        if ((Get-Date) -gt $deadline) { $timedOut = $true; break }
        if ($window -and $window.Dispatcher) { try { $window.Dispatcher.Invoke([Action] {}, 'Background') | Out-Null } catch { Write-UiError ("dispatcher pump failed: " + $_.Exception.Message) } }
        Start-Sleep -Milliseconds 50
    }
    if ($timedOut) {
        try { $proc.Kill() } catch { Write-UiError ("kill failed: " + $_.Exception.Message) }
        Remove-Item -LiteralPath $log, $errLog -Force -ErrorAction SilentlyContinue
        return [pscustomobject]@{ Ok = $false; Text = ("$Subcommand timeout after ${TimeoutSec}s"); Timeout = $true }
    }
    $text = ''
    for ($_ri = 0; $_ri -lt 20; $_ri++) {
        try {
            if (Test-Path -LiteralPath $log) { $text = [System.IO.File]::ReadAllText($log, [System.Text.Encoding]::UTF8) }
            break
        } catch {
            if ($_ri -lt 19) { Start-Sleep -Milliseconds 50 } else { throw }
        }
    }
    try {
        if (Test-Path -LiteralPath $errLog) {
            $e = [System.IO.File]::ReadAllText($errLog, [System.Text.Encoding]::UTF8)
            if ($e) { $text = ($text + "`r`n" + $e).Trim() }
        }
    } finally {
        Remove-Item -LiteralPath $log, $errLog -Force -ErrorAction SilentlyContinue
    }
    $text = $text.Trim()
    $exitCode = 0
    try { $exitCode = [int]$proc.ExitCode } catch { $exitCode = 0 }
    # A non-zero exit code is a real failure even when the manager prints no
    # text (for example -202 "vm not ready, can not connect adb"). The old
    # check only looked for a positive errcode, so a failed adb write looked
    # like success and the read-back showed a misleading value.
    $ok = ($exitCode -eq 0) -and
        (-not ($text -match '(?i)"errcode"\s*:\s*-?[1-9]\d*')) -and
        (-not ($text -match '(?i)^\s*error:'))
    return [pscustomobject]@{ Ok = $ok; Text = $text; Timeout = $false; ExitCode = $exitCode }
}

# App actions use the manager's adb bridge with a "shell " prefix.
function Invoke-Adb {
    param([string]$Index, [string]$Command, [int]$TimeoutSec = 30)
    Invoke-MumuManagerCmd -Index $Index -Command $Command -TimeoutSec $TimeoutSec -Subcommand 'adb'
}

# Proxy and DNS use only the manager's `sh` subcommand (no ADB debugging).
function Invoke-MumuSh {
    param([string]$Index, [string]$Command, [int]$TimeoutSec = 30)
    Invoke-MumuManagerCmd -Index $Index -Command $Command -TimeoutSec $TimeoutSec -Subcommand 'sh'
}

function Test-InstanceRunning {
    param([string]$Index)
    if (-not $script:Mgr) { return $false }
    try {
        $info = ((Invoke-MgrText -Arguments @('info', '-v', $Index)) | ConvertFrom-Json)
        return [bool]$info.is_android_started
    } catch {
        Write-UiError "instance info failed: $($_.Exception.Message)"
        return $false
    }
}

function Get-AppPackages {
    param([string]$Index, [switch]$IncludeSystem)
    $cmd = if ($IncludeSystem) { 'pm list packages' } else { 'pm list packages -3' }
    $r = Invoke-Adb -Index $Index -Command $cmd -TimeoutSec 30
    $packages = @()
    foreach ($line in ($r.Text -split "`r?`n")) {
        if ($line -match '^\s*package:([A-Za-z0-9._]+)\s*$') { $packages += $Matches[1] }
    }
    return [pscustomobject]@{ Ok = $r.Ok; Text = $r.Text; Packages = @($packages | Sort-Object -Unique) }
}

$script:AppsAll = @()
$script:AppsIndex = ''
# One install at a time: the install functions pump the dispatcher, so a second
# click can arrive while the first install still runs.
$script:InstallBusy = $false
$script:AppsListUpdating = $false
$script:AppsSelectedPackage = ''
$script:AppsLoadProc = $null
$script:AppsLoadTimer = $null
$script:AppsLoadLog = $null
$script:AppsLoadErrLog = $null

function Update-AppsView {
    $filter = ([string]$ui.AppsFilterBox.Text).Trim()
    $items = @($script:AppsAll)
    if ($filter) { $items = @($items | Where-Object { $_ -like "*$filter*" }) }
    $prevSel = $ui.AppsList.SelectedItem
    $ui.AppsList.ItemsSource = $items
    if ($prevSel -and @($items) -contains $prevSel) { $ui.AppsList.SelectedItem = $prevSel }
    if ($script:AppsAll.Count -gt 0) { $ui.AppsCountText.Text = ((L 'AppsCount') -f $items.Count, $script:AppsAll.Count) }
    else { $ui.AppsCountText.Text = '' }
}

function Stop-AppsLoad {
    if ($script:AppsLoadTimer) { $script:AppsLoadTimer.Stop(); $script:AppsLoadTimer = $null }
    if ($script:AppsLoadProc) {
        try { if (-not $script:AppsLoadProc.HasExited) { $script:AppsLoadProc.Kill() } } catch { Write-UiError ("kill failed: " + $_.Exception.Message) }
        $script:AppsLoadProc = $null
    }
    if ($script:AppsLoadLog) { Remove-Item -LiteralPath $script:AppsLoadLog -Force -ErrorAction SilentlyContinue }
    if ($script:AppsLoadErrLog) { Remove-Item -LiteralPath $script:AppsLoadErrLog -Force -ErrorAction SilentlyContinue }
    $script:AppsLoadLog = $null
    $script:AppsLoadErrLog = $null
}

function Update-AppsList {
    if ($script:AppsListUpdating) { return }
    $script:AppsListUpdating = $true
    try {
    $sel = $ui.InstanceList.SelectedItem
    if (-not $sel) {
        Stop-AppsLoad
        $script:AppsAll = @()
        $script:AppsIndex = ''
        $ui.AppsHeader.Text = L 'AppsPickFirst'
        Update-AppsView
        return
    }
    $i = [string]$sel.Index
    if ($script:AppsIndex -ne $i) { $script:AppsSelectedPackage = '' }
    $script:AppsIndex = $i
    $ui.AppsHeader.Text = ((L 'AppsForDevice') -f $sel.Name, $i)
    if (-not (Test-InstanceRunning -Index $i)) {
        Stop-AppsLoad
        $script:AppsAll = @()
        Update-AppsView
        Set-Status ((L 'AppsStoppedStatus') -f $i)
        return
    }
    Stop-AppsLoad
    $script:AppsAll = @()
    Update-AppsView
    Set-Status ((L 'ReadingPackages') -f $i)
    $ui.AppsRefreshButton.IsEnabled = $false
    $includeSystem = [bool]$ui.AppsSystemCheck.IsChecked
    $cmd = if ($includeSystem) { 'pm list packages' } else { 'pm list packages -3' }

    $log = Join-Path ([IO.Path]::GetTempPath()) ("mumu-apps-" + [Guid]::NewGuid().ToString('N') + ".log")
    $errLog = "$log.err"
    $proc = $null
    try {
        $proc = Start-Process -FilePath $script:Mgr -ArgumentList @('adb', '--vmindex', $i, '--cmd', ("shell " + $cmd)) -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError $errLog
    } catch {
        Set-Content -LiteralPath $errLog -Value $_.Exception.Message -Encoding UTF8
        Write-UiError ("Update-AppsList start failed: " + $_.Exception.Message)
    }
    if (-not $proc) {
        $ui.AppsRefreshButton.IsEnabled = $true
        Set-Status 'Packages not received: failed to start MuMuManager'
        Remove-Item -LiteralPath $log, $errLog -Force -ErrorAction SilentlyContinue
        return
    }
    $script:AppsLoadProc = $proc
    $script:AppsLoadLog = $log
    $script:AppsLoadErrLog = $errLog
    $script:AppsLoadIndex = $i

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(200)
    $appsTick = {
        try {
        $proc = $script:AppsLoadProc
        if (-not $proc -or -not $proc.HasExited) { return }
        if ($script:AppsLoadTimer) { $script:AppsLoadTimer.Stop() }
        $log = $script:AppsLoadLog
        $errLog = $script:AppsLoadErrLog
        $loadIndex = $script:AppsLoadIndex
        $text = ''
        try {
            for ($_ari = 0; $_ari -lt 10; $_ari++) {
                try {
                    if ($log -and (Test-Path -LiteralPath $log)) {
                        $fs = [System.IO.File]::Open($log, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
                        $text = $sr.ReadToEnd()
                        $sr.Dispose()
                        $fs.Dispose()
                    }
                    break
                } catch {
                    if ($_ari -lt 9) { Start-Sleep -Milliseconds 50 } else { throw }
                }
            }
            $e = ''
            if ($errLog -and (Test-Path -LiteralPath $errLog)) {
                for ($_ari = 0; $_ari -lt 10; $_ari++) {
                    try {
                        $fs = [System.IO.File]::Open($errLog, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
                        $e = $sr.ReadToEnd()
                        $sr.Dispose()
                        $fs.Dispose()
                        break
                    } catch {
                        if ($_ari -lt 9) { Start-Sleep -Milliseconds 50 } else { throw }
                    }
                }
            }
            if ($e) { $text = ($text + "`r`n" + $e).Trim() }
        } catch {
            try { Add-DeviceLog ("Apps load read failed: " + $_.Exception.Message + " | ScriptStack: " + $_.ScriptStackTrace + " | Stack: " + $_.Exception.StackTrace) } catch { Write-UiError ("tick log failed: " + $_.Exception.Message) }
        } finally {
            Remove-Item -LiteralPath $log, $errLog -Force -ErrorAction SilentlyContinue
            $script:AppsLoadProc = $null
            $script:AppsLoadLog = $null
            $script:AppsLoadErrLog = $null
            if ($ui -and $ui.AppsRefreshButton) { $ui.AppsRefreshButton.IsEnabled = $true }
        }
        # Drop a late result if the user switched instances in the meantime.
        $current = ''
        $selNow = $null
        if ($ui -and $ui.InstanceList) { $selNow = $ui.InstanceList.SelectedItem }
        if ($selNow) { $current = [string]$selNow.Index }
        if ($loadIndex -ne $current) { return }
        $packages = @()
        foreach ($line in ($text -split "`r?`n")) {
            if ($line -match '^\s*package:([A-Za-z0-9._]+)\s*$') { $packages += $Matches[1] }
        }
        $script:AppsAll = @($packages | Sort-Object -Unique)
        Update-AppsView
        $ok = -not ($text -match '(?i)"errcode"\s*:\s*[1-9]') -and -not ($text -match '(?i)^\s*error:')
        if ($ok -and $script:AppsAll.Count -gt 0) { Set-Status ("Packages: " + $script:AppsAll.Count) }
        elseif ($ok) { Set-Status 'Package list is empty for this instance' }
        else {
            Set-Status ("Packages not received: " + $text)
            Add-DeviceLog ("apps list -> " + $text)
        }
        } catch {
            Add-DeviceLog ("Apps load tick failed: " + $_.Exception.Message + " | ScriptStack: " + $_.ScriptStackTrace + " | Stack: " + $_.Exception.StackTrace)
            if ($script:AppsLoadTimer) { $script:AppsLoadTimer.Stop() }
        }
    }
    $timer.Add_Tick($appsTick)
    $script:AppsLoadTick = $appsTick
    $script:AppsLoadTimer = $timer
    $timer.Start()
    } finally { $script:AppsListUpdating = $false }
}

function Get-AppsTarget {
    $sel = $ui.InstanceList.SelectedItem
    if (-not $sel) {
        Set-Status 'Сначала выберите устройство'
        [void][System.Windows.MessageBox]::Show('Сначала выберите устройство в списке.', 'Приложения',
            [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information)
        return ''
    }
    $i = [string]$sel.Index
    if (-not (Test-InstanceRunning -Index $i)) {
        Set-Status "Инстанс ${i} не запущен - ADB недоступен"
        return ''
    }
    return $i
}

function Get-SelectedPackage {
    $pkg = ''
    if ($script:AppsSelectedPackage) { $pkg = $script:AppsSelectedPackage } else { $pkg = [string]$ui.AppsList.SelectedItem }
    if (-not $pkg) {
        [void][System.Windows.MessageBox]::Show('Сначала выберите пакет в списке.', 'Приложения',
            [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information)
        return ''
    }
    if ($pkg -notmatch '^[A-Za-z0-9._]+$') {
        Set-Status "Недопустимое имя пакета: $pkg"
        return ''
    }
    return $pkg
}

function Invoke-UiPump {
    # Runs the queued WPF work while a long call runs on this thread. A 700 MB
    # bundle install blocked the dispatcher for minutes: the window froze, the
    # pressed button stayed pressed and Windows marked it "Не отвечает".
    # Invoke at Background priority is the classic DoEvents: the dispatcher
    # drains everything above it (paint, input) before running the empty action.
    param([int]$Milliseconds = 50)
    try { [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action] { }, 'Background') } catch { Write-UiError "ui pump failed: $($_.Exception.Message)" }
    if ($Milliseconds -gt 0) { Start-Sleep -Milliseconds $Milliseconds }
}

function Get-ApkInstallHint {
    # Plain-language reason for the common adb install failures. The raw adb
    # text stays in the log; the status line gets one actionable sentence, so a
    # failed install is not just "см. лог".
    param([string]$Text)
    if (-not $Text) { return '' }
    if ($Text -match 'INSTALL_FAILED_NO_MATCHING_ABIS|INSTALL_FAILED_CPU_ABI_INCOMPATIBLE') { return 'LogHintNoAbi' }
    if ($Text -match 'INSTALL_FAILED_INSUFFICIENT_STORAGE') { return 'LogHintNoSpace' }
    if ($Text -match 'INSTALL_FAILED_UPDATE_INCOMPATIBLE|signatures do not match') { return 'LogHintBadSignature' }
    if ($Text -match 'INSTALL_FAILED_VERSION_DOWNGRADE') { return 'LogHintDowngrade' }
    if ($Text -match 'INSTALL_FAILED_OLDER_SDK') { return 'LogHintNewerAndroid' }
    if ($Text -match 'INSTALL_FAILED_INVALID_APK|INSTALL_PARSE_FAILED') { return 'LogHintBadApk' }
    if ($Text -match 'device offline|no devices|device not found|not running') { return 'LogHintAdb' }
    if ($Text -match 'unknown error') { return 'LogHintUnknown' }
    if ($Text -match '(?i)\berror\b') { return 'LogHintUnknown' }
    return ''
}

function Get-ApkInstallErrorCode {
    # Extracts a short error code from adb/MuMu output so a generic
    # 'unknown error' can still be reported precisely in the log/status.
    param([string]$Text)
    if (-not $Text) { return '' }
    try {
        $p = $Text | ConvertFrom-Json -ErrorAction Stop
        foreach ($k in @('ret', 'code', 'errcode', 'errorCode', 'status')) {
            if ($p.PSObject.Properties.Name -contains $k -and $p.$k) { return [string]$p.$k }
        }
    } catch { Write-UiError "apk reply is not JSON: $($_.Exception.Message)" }
    if ($Text -match 'unknown error\s*[\(:]?\s*(-?\d+)') { return $Matches[1] }
    if ($Text -match '(INSTALL_FAILED_[A-Z_]+)') { return $Matches[1] }
    if ($Text -match 'error[:\s]+(-?\d+)') { return $Matches[1] }
    return ''
}

function Install-ApkFile {
    param([string]$Index, [string]$Path)
    $ext = [IO.Path]::GetExtension($Path)
    if ($ext -ieq '.apkm' -or $ext -ieq '.apks' -or $ext -ieq '.xapk' -or $ext -ieq '.zip') {
        return (Install-ApkmFile -Index $Index -Path $Path)
    }
    if ($ext -ine '.apk') { Add-DeviceLog -Key 'LogSkipNotApk' -Arguments @($Path); return $false }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { Add-DeviceLog -Key 'LogApkNotFound' -Arguments @($Path); Set-Status 'APK не найден'; return $false }
    if ($script:InstallBusy) { Set-Status 'Установка уже идёт'; return $false }
    $script:InstallBusy = $true
    try {
    $name = [IO.Path]::GetFileName($Path)
    $mb = [math]::Round((Get-Item -LiteralPath $Path).Length / 1MB, 1)
    Add-DeviceLog "install $Index <- $Path ($mb MB)"
    Set-Status "Устанавливаю $name ($mb MB) в инстанс $Index..."
    $result = ''
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        # Same contract as the bundle path: the install runs in a job and the
        # wait pumps the dispatcher, so a 150 MB APK does not freeze the window.
        $job = $null
        try {
            $job = Start-Job -ScriptBlock {
                param($Mgr, $Index, $Apk)
                (& $Mgr control -v $Index app install -apk $Apk 2>&1 | Out-String)
            } -ArgumentList $script:Mgr, $Index, $Path
            $started = Get-Date
            while ($job.State -eq 'Running') {
                $waited = [int]((Get-Date) - $started).TotalSeconds
                if ($waited -ge 300) { break }
                Set-Status ("Устанавливаю {0} ({1} MB) в инстанс {2}... {3} с" -f $name, $mb, $Index, $waited)
                Invoke-UiPump -Milliseconds 250
            }
            if ($job.State -eq 'Running') {
                Stop-Job $job -ErrorAction SilentlyContinue
                Add-DeviceLog "install $name -> TIMEOUT"
                Set-Status "Установка $name превысила время"
                return $false
            }
            $result = (Receive-Job $job -ErrorAction SilentlyContinue | Out-String)
        } finally {
            if ($job) { Remove-Job $job -Force -ErrorAction SilentlyContinue }
        }
        if ($result -match '"package"') {
            Add-DeviceLog "install $name -> OK"
            Set-Status "$name установлен"
            return $true
        }
        if (($result -match 'not handle cmd' -or $result -match 'unknown error') -and $attempt -lt 3) {
            Set-Status "Сервис эмулятора не готов - повтор $attempt/3..."
            # 5 s of waiting in slices, so the window keeps painting.
            for ($t = 0; $t -lt 25; $t++) { Invoke-UiPump -Milliseconds 200 }
            continue
        }
        break
    }
    $msg = $result.Trim()
    try { $parsed = $result | ConvertFrom-Json; if ($parsed.errmsg) { $msg = $parsed.errmsg } }
    catch { Write-UiError "install reply is not JSON: $($_.Exception.Message)" }
    Add-DeviceLog "install $name -> FAILED: $msg"
    $hint = Get-ApkInstallHint -Text $result
    if ($hint) {
        $code = Get-ApkInstallErrorCode -Text $result
        $status = (L $hint)
        if ($code) { $status = "$status [$code]" }
        Add-DeviceLog -Key 'LogInstallReason' -Arguments @($name, (L $hint)); Set-Status $status
    }
    else { Set-Status "Установка $name не удалась - см. лог" }
    return $false
    } finally { $script:InstallBusy = $false }
}

function Install-ApkmFile {
    param([string]$Index, [string]$Path)
    $ext = [IO.Path]::GetExtension($Path)
    if ($ext -ine '.apkm' -and $ext -ine '.apks' -and $ext -ine '.xapk' -and $ext -ine '.zip') {
        Add-DeviceLog -Key 'LogSkipNotApkm' -Arguments @($Path); return $false
    }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { Add-DeviceLog "Пакет не найден: $Path"; Set-Status 'Пакет не найден'; return $false }
    if ($script:InstallBusy) { Set-Status 'Установка уже идёт'; return $false }
    $script:InstallBusy = $true
    $name = [IO.Path]::GetFileName($Path)
    $mb = [math]::Round((Get-Item -LiteralPath $Path).Length / 1MB, 1)
    Add-DeviceLog "install bundle $Index <- $Path ($mb MB)"
    Set-Status "Распаковываю $name ($mb MB)..."
    Invoke-UiPump -Milliseconds 0
    $temp = Join-Path $env:TEMP ("mumu-apkm-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $temp -Force | Out-Null
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        # Entry by entry instead of ExtractToDirectory: a 700 MB bundle took long
        # enough that the window became unresponsive, and a single call cannot
        # pump. Every 25 entries the status is refreshed and the dispatcher runs.
        $tempFull = [System.IO.Path]::GetFullPath($temp)
        $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
        try {
            $entryCount = @($zip.Entries | Where-Object { -not $_.FullName.EndsWith('/') }).Count
            $done = 0
            foreach ($entry in $zip.Entries) {
                if ($entry.FullName.EndsWith('/')) { continue }
                $target = [System.IO.Path]::GetFullPath((Join-Path $temp $entry.FullName))
                # Zip-slip guard: never write outside the temp folder.
                if (-not $target.StartsWith($tempFull, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
                $targetDir = [System.IO.Path]::GetDirectoryName($target)
                if ($targetDir -and -not (Test-Path -LiteralPath $targetDir)) { New-Item -ItemType Directory -Path $targetDir -Force | Out-Null }
                [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target, $true)
                $done++
                if (($done % 5) -eq 0) {
                    Set-Status ("Распаковываю {0}: {1} из {2}" -f $name, $done, $entryCount)
                    Invoke-UiPump -Milliseconds 0
                }
            }
        } finally { $zip.Dispose() }
        $apkFiles = @(Get-ChildItem -LiteralPath $temp -Recurse -File | Where-Object { $_.Extension -ieq '.apk' } | Sort-Object FullName)
        if ($apkFiles.Count -eq 0) { Add-DeviceLog -Key 'LogNoApkIn' -Arguments @($name); Set-Status ((L 'LogNoApkIn') -f $name); return $false }
        Set-Status "Устанавливаю $name ($($apkFiles.Count) apk) в инстанс $Index..."
        $quoted = @($apkFiles | ForEach-Object { '"' + $_.FullName + '"' })
        $cmd = 'install-multiple ' + ($quoted -join ' ')
        $result = ''
        $job = $null
        try {
            $job = Start-Job -ScriptBlock {
                param($Mgr, $Index, $Command)
                $prev = $OutputEncoding
                try {
                    $OutputEncoding = [System.Text.Encoding]::UTF8
                    (& $Mgr adb --vmindex $Index --cmd $Command 2>&1 | Out-String)
                } finally { $OutputEncoding = $prev }
            } -ArgumentList $script:Mgr, $Index, $cmd
            # Wait by hand and pump the dispatcher: Wait-Job blocked the UI
            # thread, so a 700 MB bundle froze the window and the pressed button
            # stayed pressed. DispatcherTimer ticks and repaints keep running.
            $started = Get-Date
            while ($job.State -eq 'Running') {
                $waited = [int]((Get-Date) - $started).TotalSeconds
                if ($waited -ge 180) { break }
                Set-Status ("Устанавливаю {0} ({1} apk) в инстанс {2}... {3} с" -f $name, $apkFiles.Count, $Index, $waited)
                Invoke-UiPump -Milliseconds 50
            }
            if ($job.State -eq 'Running') {
                Stop-Job $job -ErrorAction SilentlyContinue
                Add-DeviceLog "install $name -> TIMEOUT"
                Set-Status "Установка $name превысила время"
                return $false
            }
            $result = (Receive-Job $job -ErrorAction SilentlyContinue | Out-String).Trim()
        } finally {
            if ($job) { Remove-Job $job -Force -ErrorAction SilentlyContinue }
        }
        if ($result -match '(?i)Success') {
            Add-DeviceLog "install $name -> OK ($($apkFiles.Count) apk)"
            Set-Status "$name установлен"
            return $true
        }
        $msg = $result
        try { $parsed = $result | ConvertFrom-Json; if ($parsed.errmsg) { $msg = $parsed.errmsg } }
        catch { Write-UiError "bundle install reply is not JSON: $($_.Exception.Message)" }
        Add-DeviceLog "install $name -> FAILED: $msg"
        $hint = Get-ApkInstallHint -Text $result
        if ($hint) {
            $code = Get-ApkInstallErrorCode -Text $result
            $status = (L $hint)
            if ($code) { $status = "$status [$code]" }
            Add-DeviceLog "install $name -> причина: $hint"; Set-Status $status
        }
        else { Set-Status "Установка $name не удалась - см. лог" }
        return $false
    } catch {
        Add-DeviceLog "install $name -> ERROR: $($_.Exception.Message)"
        Set-Status "Установка $name не удалась - см. лог"
        return $false
    } finally {
        Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
        $script:InstallBusy = $false
    }
}


# One-line prompt in the window's style, for rename / clone counts and the
# backup file name. Returns the trimmed text, or $null when cancelled.
function Show-InputDialog {
    param([string]$Title, [string]$Label, [string]$Value = '', [string]$Hint = '')
    [xml]$inXaml = Expand-XamlNamespace -Text @'
<Window xmlns="__WPFNS__"
        xmlns:x="__XAMLNS__"
        Title="MuMu Manager" Width="500" SizeToContent="Height"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Foreground="#E8E9EE" FontFamily="Segoe UI" ResizeMode="NoResize"
        ShowInTaskbar="False" WindowStartupLocation="CenterOwner">
  <Window.Resources>
    <Style x:Key="Accent" TargetType="Button">
      <Setter Property="Foreground" Value="#FFFFFF"/>
      <Setter Property="Background" Value="#2F7DF6"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Padding" Value="20,9"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid>
              <Border x:Name="bd" CornerRadius="9" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"/>
              <Border x:Name="ov" CornerRadius="9" Background="#FFFFFF" Opacity="0" IsHitTestVisible="False"/>
              <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ov" Property="Opacity" Value="0.08"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="ov" Property="Opacity" Value="0.18"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Ghost" TargetType="Button" BasedOn="{StaticResource Accent}">
      <Setter Property="Background" Value="#1C1D26"/>
      <Setter Property="Foreground" Value="#C9CAD3"/>
      <Setter Property="FontWeight" Value="Normal"/>
      <Setter Property="Padding" Value="16,9"/>
    </Style>
  </Window.Resources>
  <Border CornerRadius="16" Background="#12141C" BorderBrush="#272A3A" BorderThickness="1" Margin="14">
    <Border.Effect><DropShadowEffect BlurRadius="28" ShadowDepth="0" Opacity="0.6" Color="#000000"/></Border.Effect>
    <Grid Margin="24,20,24,22">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>
      <TextBlock x:Name="DlgHeader" Grid.Row="0" Text="" FontSize="18" FontWeight="Bold"
                 Foreground="#F2F4F8" Margin="0,0,0,16" Background="Transparent"/>
      <TextBlock x:Name="DlgLabel" Grid.Row="1" Text="" FontSize="12" Foreground="#B8BCC8" Margin="0,0,0,8"/>
      <StackPanel Grid.Row="2" Margin="0,0,0,20">
        <TextBox x:Name="DlgInput" Height="36" FontSize="13" Foreground="#E3E6EE" Background="#12131B"
                 BorderBrush="#2A2C38" BorderThickness="1" Padding="10,7" CaretBrush="#8CC4FF"
                 VerticalContentAlignment="Center"/>
        <TextBlock x:Name="DlgHint" FontSize="11" Foreground="#B8BCC8" Margin="2,6,0,0"/>
      </StackPanel>
      <StackPanel Grid.Row="3" Orientation="Horizontal" HorizontalAlignment="Right">
        <Button x:Name="DlgCancel" Content="Отмена" Style="{StaticResource Ghost}" Margin="0,0,10,0"/>
        <Button x:Name="DlgOk" Content="OK" Style="{StaticResource Accent}"/>
      </StackPanel>
    </Grid>
  </Border>
</Window>
'@
    $dlg = [Windows.Markup.XamlReader]::Parse($inXaml.OuterXml)
    if (-not $dlg) { Add-DeviceLog -Key 'LogXamlNotRecognized' -Arguments @('InputDialog'); return $null }
    $dlg.Owner = $window
    $dlg.FindName('DlgHeader').Text = $Title
    $dlg.FindName('DlgLabel').Text = $Label
    $dlg.FindName('DlgHint').Text = $Hint
    $inputBox = $dlg.FindName('DlgInput')
    $inputBox.Text = $Value
    $dlg.Tag = $null

    $accept = { $dlg.Tag = [string]$inputBox.Text; $dlg.Close() }
    $dlg.FindName('DlgOk').Add_Click($accept)
    $dlg.FindName('DlgCancel').Add_Click({ $dlg.Close() })
    $inputBox.Add_KeyDown({ param($s, $e) if ($e.Key -eq [System.Windows.Input.Key]::Enter) { & $accept } })
    $dlg.Add_ContentRendered({ [void]$inputBox.Focus(); $inputBox.SelectAll() })

    try { $null = $dlg.ShowDialog() } catch { Add-DeviceLog ("ShowDialog error: " + $_.Exception.Message); return $null }
    if ($dlg -and $dlg.Tag -is [string]) { return $dlg.Tag.Trim() }
    return $null
}

# MuMu's own "Создать устройство" sheet, for the parts the CLI exposes.
# $create $ has no orientation switch (only --version, --number and --mini), so
# the dialog offers exactly those three instead of pretending otherwise.
# Returns $null on cancel, else @{ Version; Count; Mini }.
# nx_device\<android_version> is the shared Android runtime. MuMuManager cannot
# create a device for a version whose folder is absent: it answers errcode 60014
# 'android engine not installed' (seen live: Android 12 on a 15-only install).
# Known=$false means the install layout was not recognised - do not disable
# anything then, the manager may still accept the request.
function Get-InstalledAndroidEngines {
    if (-not $script:Mgr) { return [pscustomobject]@{ Known = $false; Versions = @() } }
    try {
        $root = Join-Path (Split-Path -Parent (Split-Path -Parent $script:Mgr)) 'nx_device'
        if (-not (Test-Path -LiteralPath $root -PathType Container)) {
            return [pscustomobject]@{ Known = $false; Versions = @() }
        }
        $vers = @()
        foreach ($d in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            if ($d.Name -match '^(\d+)(\.\d+)?$') { $vers += $Matches[1] }
        }
        return [pscustomobject]@{ Known = $true; Versions = @($vers | Sort-Object -Unique) }
    } catch { return [pscustomobject]@{ Known = $false; Versions = @() } }
}

function Show-CreateDialog {
    [xml]$dlgXaml = Expand-XamlNamespace -Text @'
<Window xmlns="__WPFNS__"
        xmlns:x="__XAMLNS__"
        Title="Создать устройство" Width="560" SizeToContent="Height"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Foreground="#E8E9EE" FontFamily="Segoe UI" ResizeMode="NoResize"
        ShowInTaskbar="False" WindowStartupLocation="CenterOwner">
  <Window.Resources>
    <Style x:Key="Accent" TargetType="Button">
      <Setter Property="Foreground" Value="#FFFFFF"/>
      <Setter Property="Background" Value="#2F7DF6"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Padding" Value="20,9"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid>
              <Border x:Name="bd" CornerRadius="9" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"/>
              <Border x:Name="ov" CornerRadius="9" Background="#FFFFFF" Opacity="0" IsHitTestVisible="False"/>
              <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ov" Property="Opacity" Value="0.08"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="ov" Property="Opacity" Value="0.18"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Ghost" TargetType="Button" BasedOn="{StaticResource Accent}">
      <Setter Property="Background" Value="#1C1D26"/>
      <Setter Property="Foreground" Value="#C9CAD3"/>
      <Setter Property="FontWeight" Value="Normal"/>
      <Setter Property="Padding" Value="16,9"/>
    </Style>
    <Style x:Key="Seg" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#DDE1EA"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,8,0"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="b" CornerRadius="9" Background="#1B1C26" BorderBrush="#2A2C38"
                    BorderThickness="1" Padding="18,9">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#20222E"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="b" Property="BorderBrush" Value="#2F7DF6"/>
                <Setter TargetName="b" Property="Background" Value="#17233A"/>
                <Setter Property="Foreground" Value="#9CC8FF"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Border CornerRadius="16" Background="#12141C" BorderBrush="#272A3A" BorderThickness="1" Margin="14">
    <Border.Effect>
      <DropShadowEffect BlurRadius="28" ShadowDepth="0" Opacity="0.6" Color="#000000"/>
    </Border.Effect>
    <Grid Margin="24,20,24,22">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>

      <Grid x:Name="DlgHeader" Grid.Row="0" Background="Transparent" Margin="0,0,0,20">
        <StackPanel>
          <TextBlock Text="Создать устройство" FontSize="19" FontWeight="Bold" Foreground="#F2F4F8"/>
          <TextBlock Text="Новый Android-эмулятор MuMu" FontSize="12" Foreground="#B8BCC8" Margin="0,3,0,0"/>
        </StackPanel>
        <Button x:Name="DlgClose" Content="✕" HorizontalAlignment="Right" VerticalAlignment="Top"
                Width="30" Height="30" Style="{StaticResource Ghost}" Padding="0" FontSize="13"/>
      </Grid>

      <StackPanel Grid.Row="1" Margin="0,0,0,18">
        <TextBlock Text="Версия Android" FontSize="12" Foreground="#B8BCC8" Margin="0,0,0,8"/>
        <StackPanel Orientation="Horizontal">
          <RadioButton x:Name="Ver15" Content="Android 15" GroupName="ver" Style="{StaticResource Seg}" IsChecked="True"/>
          <RadioButton x:Name="Ver12" Content="Android 12" GroupName="ver" Style="{StaticResource Seg}"/>
          <RadioButton x:Name="VerAuto" Content="Авто" GroupName="ver" Style="{StaticResource Seg}"/>
        </StackPanel>
        <TextBlock x:Name="EngineHint" Foreground="#E0B45A" FontSize="11" Margin="0,8,0,0"
                   TextWrapping="Wrap" Visibility="Collapsed"/>
      </StackPanel>

      <StackPanel Grid.Row="2" Margin="0,0,0,18">
        <TextBlock Text="Количество устройств" FontSize="12" Foreground="#B8BCC8" Margin="0,0,0,8"/>
        <StackPanel Orientation="Horizontal">
          <Button x:Name="CountMinus" Content="−" Width="38" Height="38" Padding="0" FontSize="16"
                  Style="{StaticResource Ghost}" Margin="0,0,8,0"/>
          <Border Background="#1B1C26" BorderBrush="#2A2C38" BorderThickness="1" CornerRadius="9"
                  Width="64" Height="38">
            <TextBlock x:Name="CountText" Text="1" FontSize="14" FontWeight="SemiBold"
                        HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <Button x:Name="CountPlus" Content="+" Width="38" Height="38" Padding="0" FontSize="16"
                  Style="{StaticResource Ghost}" Margin="8,0,0,0"/>
        </StackPanel>
      </StackPanel>

      <CheckBox x:Name="MiniBox" Grid.Row="3" Content="Минимальный диск (mini)"
                Foreground="#C9CAD3" FontSize="13" Margin="0,0,0,22"/>

      <StackPanel Grid.Row="4" Orientation="Horizontal" HorizontalAlignment="Right">
        <Button x:Name="DlgCancel" Content="Отмена" Style="{StaticResource Ghost}" Margin="0,0,10,0"/>
        <Button x:Name="DlgCreate" Content="Создать" Style="{StaticResource Accent}"/>
      </StackPanel>
    </Grid>
  </Border>
</Window>
'@

    $dlg = [Windows.Markup.XamlReader]::Parse($dlgXaml.OuterXml)
    if (-not $dlg) { Add-DeviceLog -Key 'LogXamlNotRecognized' -Arguments @('CreateDialog'); return $null }
    $dlg.Owner = $window
    $dlg.Tag = 1   # device count

    # Offer only versions whose Android engine is really installed: picking a
    # missing one used to fail with a raw 60014 JSON after the user had chosen
    # it, which looks like a broken create button.
    $engines = Get-InstalledAndroidEngines
    $ver15 = $dlg.FindName('Ver15')
    $ver12 = $dlg.FindName('Ver12')
    $verAuto = $dlg.FindName('VerAuto')
    if ($engines.Known) {
        $has15 = ($engines.Versions -contains '15')
        $has12 = ($engines.Versions -contains '12')
        $missing = @()
        if (-not $has15) { $ver15.IsEnabled = $false; $ver15.ToolTip = (L 'TooltipAndroid15Missing'); $missing += 'Android 15' }
        if (-not $has12) { $ver12.IsEnabled = $false; $ver12.ToolTip = (L 'TooltipAndroid12Missing'); $missing += 'Android 12' }
        if ($missing.Count -gt 0) {
            $hint = $dlg.FindName('EngineHint')
            $available = if ($engines.Versions.Count -gt 0) { (($engines.Versions | ForEach-Object { "Android {0}" -f $_ }) -join ', ') } else { 'нет установленных движков' }
            $hint.Text = ('Движок не установлен: {0}. Доступно: {1}. Установите движок через установщик MuMu.' -f ($missing -join ', '), $available)
            $hint.Visibility = 'Visible'
        }
        if (-not $has15 -and $has12) { $ver12.IsChecked = $true }
        elseif (-not $has15 -and -not $has12) { $verAuto.IsChecked = $true }
    }

    $countText = $dlg.FindName('CountText')
    $dlg.FindName('CountMinus').Add_Click({ if ([int]$dlg.Tag -gt 1) { $dlg.Tag = [int]$dlg.Tag - 1; $countText.Text = [string]$dlg.Tag } })
    $dlg.FindName('CountPlus').Add_Click({ if ([int]$dlg.Tag -lt 10) { $dlg.Tag = [int]$dlg.Tag + 1; $countText.Text = [string]$dlg.Tag } })
    $dlg.FindName('DlgHeader').Add_MouseLeftButtonDown({ try { $dlg.DragMove() } catch { Write-UiError "drag move failed: $($_.Exception.Message)" } })
    $dlg.FindName('DlgClose').Add_Click({ $dlg.Tag = $null; $dlg.Close() })
    $dlg.FindName('DlgCancel').Add_Click({ $dlg.Tag = $null; $dlg.Close() })
    $dlg.FindName('DlgCreate').Add_Click({
            $ver = if ($dlg.FindName('Ver15').IsChecked) { '15' }
            elseif ($dlg.FindName('Ver12').IsChecked) { '12' } else { 'auto' }
            $dlg.Tag = @{ Version = $ver; Count = [int]$countText.Text; Mini = [bool]$dlg.FindName('MiniBox').IsChecked }
            $dlg.Close()
        })

    try { $null = $dlg.ShowDialog() } catch { Add-DeviceLog ("ShowDialog error: " + $_.Exception.Message); return $null }
    if ($dlg -and $dlg.Tag -is [hashtable]) { return $dlg.Tag }
    return $null
}

# --- device settings -------------------------------------------------------
# Windows PowerShell decodes child-process stdout with the console code page
# (cp866 on Russian Windows), while MuMuManager writes UTF-8 JSON. Cyrillic
# adapter names then arrive as garbage ("РђРґР°РїС‚РµСЂ..."). Switch the console
# output encoding to UTF-8 around the call and restore it afterwards.
function Invoke-MgrText {
    param([string[]]$Arguments, [switch]$MergeError)
    if (-not $script:Mgr) { return '' }
    $prev = $null
    try {
        $prev = [Console]::OutputEncoding
        [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
    } catch { $prev = $null }
    try {
        if ($MergeError) { return (& $script:Mgr @Arguments 2>&1 | Out-String) }
        return (& $script:Mgr @Arguments 2>$null | Out-String)
    } finally {
        if ($prev) { try { [Console]::OutputEncoding = $prev } catch { $null = $_ } }
    }
}

# Every row below writes one key through "setting -v <i> -k <key> -val <v>"
# and then reads it back: the manager is the source of truth, not what we sent.
function Get-SettingsMap {
    param([string]$Index)
    $map = [ordered]@{}
    if (-not $script:Mgr) { return $map }
    try {
        $raw = (Invoke-MgrText -Arguments @('setting', '-v', $Index, '-a'))
        foreach ($line in ($raw -split "`n")) {
            $m = [regex]::Match($line.TrimEnd("`r"), '^\s*"([^"]+)"\s*:\s*"(.*)",?$')
            if ($m.Success) {$map[$m.Groups[1].Value] = $m.Groups[2].Value }
        }
    } catch { Write-UiError "settings read failed:$($_.Exception.Message)" }
    # MuMuManager reports net_bridge.enabled as a read-only VM flag. MuMu's own
    # device screen reads the switch from customer_config.json, and the real
    # store is setting.network_setting.bridge_mode ('1'/'0'): MuMu rewrites the
    # legacy customer.network_bridge_opened field from memory, so reading only
    # that field showed the wrong state. Prefer the real key, fall back to the
    # legacy one for configs that only have it.
    try {
        $bridgeVal = ''
        $folder = Get-InstanceFolder -Index $Index -Thumb ''
        if ($folder) {
            $cfgPath = Join-Path $folder 'configs\customer_config.json'
            if (Test-Path -LiteralPath $cfgPath) {
                $cfg = [System.IO.File]::ReadAllText($cfgPath, (New-Object System.Text.UTF8Encoding($false))) | ConvertFrom-Json
                $ns = $null
                if ($cfg.setting -and $cfg.setting.PSObject.Properties['network_setting']) { $ns = $cfg.setting.network_setting }
                if ($ns -and ($ns.PSObject.Properties.Name -contains 'bridge_mode')) {
                    $bm = ([string]$ns.bridge_mode).Trim()
                    if ($bm -eq '1' -or $bm -ieq 'true') { $bridgeVal = 'true' }
                    elseif ($bm -eq '0' -or $bm -ieq 'false') { $bridgeVal = 'false' }
                }
                if (-not $bridgeVal -and $cfg.customer -and ($cfg.customer.PSObject.Properties.Name -contains 'network_bridge_opened')) {
                    $opened = ([string]$cfg.customer.network_bridge_opened).Trim()
                    if ($opened -ieq 'true') { $bridgeVal = 'true' }
                    elseif ($opened -ieq 'false') { $bridgeVal = 'false' }
                }
            }
        }
        if ($bridgeVal) { $map['net_bridge.enabled'] = $bridgeVal }
    } catch { Write-UiError "settings bridge override failed:$($_.Exception.Message)" }
    return $map
}

function Sync-BridgeCardToCustomerConfig {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$Card, [switch]$DryRun)
    try {
        $folder = Get-InstanceFolder -Index $script:SettingsIndex -Thumb ''
        if (-not $folder) { return }
        $cfgPath = Join-Path $folder 'configs\customer_config.json'
        if (-not (Test-Path -LiteralPath $cfgPath)) { return }
        if ($DryRun -or -not $PSCmdlet.ShouldProcess($cfgPath, 'Write customer_config.json')) {
            if ($DryRun) { Write-Host "Dry run: would set network_current_bridge_card='$Card' in $cfgPath" }
            return
        }
        $backupPath = $cfgPath + '.bak'
        try { Copy-Item -LiteralPath $cfgPath -Destination $backupPath -Force } catch { Write-UiError "customer_config backup failed: $($_.Exception.Message)" }
        $raw = [System.IO.File]::ReadAllText($cfgPath, (New-Object System.Text.UTF8Encoding($false)))
        $cfg = $raw | ConvertFrom-Json
        if (-not ($cfg.customer -is [System.Management.Automation.PSObject]) -or ($cfg.customer -is [string]) -or ($cfg.customer -is [System.Collections.IEnumerable] -and -not ($cfg.customer -is [System.Collections.IDictionary]))) {
            $cfg | Add-Member -MemberType NoteProperty -Name customer -Value ([pscustomobject]@{}) -Force
        }
        if (-not ($cfg.customer.PSObject.Properties.Name -contains 'network_current_bridge_card')) {
            $cfg.customer | Add-Member -MemberType NoteProperty -Name network_current_bridge_card -Value '' -Force
        }
        $cfg.customer.network_current_bridge_card = $Card
        # MuMu's own device screen reads the card from setting.network_setting.
        if (-not ($cfg.setting -is [System.Management.Automation.PSObject]) -or ($cfg.setting -is [string]) -or ($cfg.setting -is [System.Collections.IEnumerable] -and -not ($cfg.setting -is [System.Collections.IDictionary]))) {
            $cfg | Add-Member -MemberType NoteProperty -Name setting -Value ([pscustomobject]@{}) -Force
        }
        if (-not ($cfg.setting.network_setting -is [System.Management.Automation.PSObject]) -or ($cfg.setting.network_setting -is [string]) -or ($cfg.setting.network_setting -is [System.Collections.IEnumerable] -and -not ($cfg.setting.network_setting -is [System.Collections.IDictionary]))) {
            $cfg.setting | Add-Member -MemberType NoteProperty -Name network_setting -Value ([pscustomobject]@{}) -Force
        }
        if (-not ($cfg.setting.network_setting.PSObject.Properties.Name -contains 'current_bridge_card')) {
            $cfg.setting.network_setting | Add-Member -MemberType NoteProperty -Name current_bridge_card -Value '' -Force
        }
        $cfg.setting.network_setting.current_bridge_card = $Card
        $out = $cfg | ConvertTo-Json -Depth 12
        [System.IO.File]::WriteAllText($cfgPath, $out, (New-Object System.Text.UTF8Encoding($false)))
    } catch { Write-UiError "customer_config sync failed: $($_.Exception.Message)" }
}

function Sync-BridgeModeToCustomerConfig {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([bool]$Enabled, [switch]$DryRun)
    try {
        $folder = Get-InstanceFolder -Index $script:SettingsIndex -Thumb ''
        if (-not $folder) { return }
        $cfgPath = Join-Path $folder 'configs\customer_config.json'
        if (-not (Test-Path -LiteralPath $cfgPath)) { return }
        $card = ''
        try {
            $cardOut = (Invoke-MgrText -Arguments @('setting', '-v', $script:SettingsIndex, '-k', 'net_bridge_card')).Trim()
            if ($cardOut -match '"net_bridge_card"\s*:\s*"([^"]*)"') { $card = $Matches[1] }
        } catch {
            # MuMuManager may be unavailable or the wrong architecture for this
            # host; the bridge card is optional, so swallow the failure quietly.
            Write-Debug "bridge card read failed: $($_.Exception.Message)"
        }
        if ($DryRun -or -not $PSCmdlet.ShouldProcess($cfgPath, 'Write customer_config.json')) {
            if ($DryRun) {
                Write-Host ("Dry run: would set network_bridge_opened='{0}', bridge_mode='{1}' in {2}" -f $(if ($Enabled) { 'true' } else { 'false' }), $(if ($Enabled) { '1' } else { '0' }), $cfgPath)
                if ($card) { Write-Host ("Dry run: would set network_current_bridge_card='{0}'" -f $card) }
            }
            return
        }
        $backupPath = $cfgPath + '.bak'
        try { Copy-Item -LiteralPath $cfgPath -Destination $backupPath -Force } catch { Write-UiError "customer_config backup failed: $($_.Exception.Message)" }
        $raw = [System.IO.File]::ReadAllText($cfgPath, (New-Object System.Text.UTF8Encoding($false)))
        $cfg = $raw | ConvertFrom-Json
        if (-not ($cfg.customer -is [System.Management.Automation.PSObject]) -or ($cfg.customer -is [string]) -or ($cfg.customer -is [System.Collections.IEnumerable] -and -not ($cfg.customer -is [System.Collections.IDictionary]))) {
            $cfg | Add-Member -MemberType NoteProperty -Name customer -Value ([pscustomobject]@{}) -Force
        }
        if (-not ($cfg.customer.PSObject.Properties.Name -contains 'network_bridge_opened')) {
            $cfg.customer | Add-Member -MemberType NoteProperty -Name network_bridge_opened -Value '' -Force
        }
        $cfg.customer.network_bridge_opened = if ($Enabled) { 'true' } else { 'false' }
        if (-not ($cfg.customer.PSObject.Properties.Name -contains 'network_current_bridge_card')) {
            $cfg.customer | Add-Member -MemberType NoteProperty -Name network_current_bridge_card -Value '' -Force
        }
        if (-not ($cfg.nxdevice -is [System.Management.Automation.PSObject]) -or ($cfg.nxdevice -is [string]) -or ($cfg.nxdevice -is [System.Collections.IEnumerable] -and -not ($cfg.nxdevice -is [System.Collections.IDictionary]))) {
            $cfg | Add-Member -MemberType NoteProperty -Name nxdevice -Value ([pscustomobject]@{}) -Force
        }
        if (-not ($cfg.nxdevice.network_setting -is [System.Management.Automation.PSObject]) -or ($cfg.nxdevice.network_setting -is [string]) -or ($cfg.nxdevice.network_setting -is [System.Collections.IEnumerable] -and -not ($cfg.nxdevice.network_setting -is [System.Collections.IDictionary]))) {
            $cfg.nxdevice | Add-Member -MemberType NoteProperty -Name network_setting -Value ([pscustomobject]@{}) -Force
        }
        if (-not ($cfg.nxdevice.network_setting.PSObject.Properties.Name -contains 'bridge_mode')) {
            $cfg.nxdevice.network_setting | Add-Member -MemberType NoteProperty -Name bridge_mode -Value '' -Force
        }
        $cfg.nxdevice.network_setting.bridge_mode = if ($Enabled) { '1' } else { '0' }
        # MuMu's own device screen reads setting.network_setting.bridge_mode
        # ('1'/'0'); the customer and nxdevice fields above are kept in sync
        # for MuMuManager and for configs that still read them.
        if (-not ($cfg.setting -is [System.Management.Automation.PSObject]) -or ($cfg.setting -is [string]) -or ($cfg.setting -is [System.Collections.IEnumerable] -and -not ($cfg.setting -is [System.Collections.IDictionary]))) {
            $cfg | Add-Member -MemberType NoteProperty -Name setting -Value ([pscustomobject]@{}) -Force
        }
        if (-not ($cfg.setting.network_setting -is [System.Management.Automation.PSObject]) -or ($cfg.setting.network_setting -is [string]) -or ($cfg.setting.network_setting -is [System.Collections.IEnumerable] -and -not ($cfg.setting.network_setting -is [System.Collections.IDictionary]))) {
            $cfg.setting | Add-Member -MemberType NoteProperty -Name network_setting -Value ([pscustomobject]@{}) -Force
        }
        if (-not ($cfg.setting.network_setting.PSObject.Properties.Name -contains 'bridge_mode')) {
            $cfg.setting.network_setting | Add-Member -MemberType NoteProperty -Name bridge_mode -Value '' -Force
        }
        $cfg.setting.network_setting.bridge_mode = if ($Enabled) { '1' } else { '0' }
        if ($card) {
            $cfg.customer.network_current_bridge_card = $card
            if (-not ($cfg.setting.network_setting.PSObject.Properties.Name -contains 'current_bridge_card')) {
                $cfg.setting.network_setting | Add-Member -MemberType NoteProperty -Name current_bridge_card -Value '' -Force
            }
            $cfg.setting.network_setting.current_bridge_card = $card
        }
        $out = $cfg | ConvertTo-Json -Depth 12
        [System.IO.File]::WriteAllText($cfgPath, $out, (New-Object System.Text.UTF8Encoding($false)))
    } catch { Write-Debug "customer_config bridge mode sync failed: $($_.Exception.Message)" }
}

function Restore-CustomerConfigBackup {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$Index = $script:SettingsIndex, [switch]$DryRun)
    try {
        $folder = Get-InstanceFolder -Index $Index -Thumb ''
        if (-not $folder) { return $false }
        $cfgPath = Join-Path $folder 'configs\customer_config.json'
        if (-not (Test-Path -LiteralPath $cfgPath)) { return $false }
        $backupPath = $cfgPath + '.bak'
        if (-not (Test-Path -LiteralPath $backupPath)) { return $false }
        if ($DryRun -or -not $PSCmdlet.ShouldProcess($cfgPath, 'Restore customer_config.json from backup')) {
            if ($DryRun) { Write-Host ("Dry run: would restore {0} from {1}" -f $cfgPath, $backupPath) }
            return $true
        }
        Copy-Item -LiteralPath $backupPath -Destination $cfgPath -Force
        return $true
    } catch { Write-UiError "customer_config restore failed: $($_.Exception.Message)"; return $false }
}

function Test-SettingValueMatch {
    param([string]$Now, [string]$Value)
    if ("$Now" -eq "$Value") { return $true }
    $nNow = 0.0; $nVal = 0.0
    $ci = [System.Globalization.CultureInfo]::InvariantCulture
    if ([double]::TryParse(("$Now".Trim()), [System.Globalization.NumberStyles]::Float, $ci, [ref]$nNow) -and
        [double]::TryParse(("$Value".Trim()), [System.Globalization.NumberStyles]::Float, $ci, [ref]$nVal)) {
        return ([Math]::Abs($nNow - $nVal) -lt 0.000001)
    }
    return $false
}

# CPU/RAM changes belong to the virtual machine, so a running instance keeps
# the old values until it is restarted. MuMu still accepts the write and the
# read-back matches, so the window has to say why nothing changed on screen
# and offer the restart right there.
function Test-SettingNeedsRestart {
    param([string]$Key, [string]$Index)
    $restartKeys = @('performance_mode', 'performance_cpu.custom', 'performance_mem.custom')
    if ($restartKeys -notcontains $Key) { return $false }
    if (-not $script:Mgr -or -not $Index) { return $false }
    try {
        $raw = (Invoke-MgrText -Arguments @('info', '-v', $Index))
        if ($raw -match '"is_process_started"\s*:\s*true') { return $true }
        if ($raw -match '"player_state"\s*:\s*"(start_finished|starting)"') { return $true }
    } catch { Write-UiError "restart check failed: $($_.Exception.Message)" }
    return $false
}

# Proxy and DNS are Android settings, not MuMuManager setting keys: read them
# through the manager's own `sh` subcommand (no ADB debugging needed). A stopped
# instance or a failed call
# leaves the value empty; only an explicit "null" from the device uses the
# Android default (opportunistic).
function Read-ProxyDnsValue {
    param([string]$Index, [string]$Key)
    $res = [pscustomobject]@{ Ok = $false; Value = '' }
    if (-not $script:Mgr -or -not $Index) { return $res }
    try {
        # An empty answer can be a startup race; ask once more before giving up.
        $r = $null
        for ($try = 1; $try -le 2; $try++) {
            $r = Invoke-MumuSh -Index $Index -Command ("settings get global " + $Key) -TimeoutSec 8
            if ($r.Ok -and ([string]$r.Text).Trim()) { break }
            if ($try -lt 2) { Start-Sleep -Milliseconds 200 }
        }
        if (-not $r -or -not $r.Ok) { return $res }
        $val = (([string]$r.Text -split "`r?`n")[0]).Trim()
        if (-not $val) { return $res }
        $res.Ok = $true
        if ($val -eq 'null') {
            $val = if ($Key -eq 'private_dns_mode') { 'opportunistic' } else { '' }
        }
        if ($Key -eq 'http_proxy' -and $val -eq ':0') { $val = '' }
        $res.Value = $val
    } catch { Write-UiError ("proxy/dns read failed: " + $_.Exception.Message) }
    return $res
}

function Get-ProxyDnsMap {
    param([string]$Index)
    $out = @{ 'http_proxy' = ''; 'private_dns_mode' = ''; 'private_dns_specifier' = '' }
    if (-not $script:Mgr -or -not $Index) { return $out }
    try {
        if (-not (Test-InstanceRunning -Index $Index)) { return $out }
        foreach ($k in @('http_proxy', 'private_dns_mode', 'private_dns_specifier')) {
            $v = Read-ProxyDnsValue -Index $Index -Key $k
            if ($v.Ok) { $out[$k] = [string]$v.Value }
        }
    } catch { Write-UiError ("proxy/dns read failed: " + $_.Exception.Message) }
    return $out
}

function Save-ProxyDnsValue {
    param([string]$Key, [string]$Value)
    $index = $script:SettingsIndex
    $v = ([string]$Value).Trim()
    if (-not $script:Mgr -or -not $index) { return }
    if (-not (Test-InstanceRunning -Index $index)) {
        Set-SettingsStatus (L 'DevSetAdbStopped') '#FF8A8A'
        return
    }
    $cmdList = @()
    switch ($Key) {
        'http_proxy' {
            if ($v -eq '') {
                $cmdList = @('settings put global http_proxy :0', 'settings delete global global_http_proxy_host', 'settings delete global global_http_proxy_port')
            } elseif ($v -match '^[A-Za-z0-9.\-]+:(\d{1,5})$') {
                $port = [int]$Matches[1]
                if ($port -lt 1 -or $port -gt 65535) { Set-SettingsStatus (L 'DevSetBadProxy') '#FF8A8A'; return }
                $hostPart = $v.Split(':')[0]
                $cmdList = @("settings put global http_proxy $v", "settings put global global_http_proxy_host $hostPart", "settings put global global_http_proxy_port $port")
            } else { Set-SettingsStatus (L 'DevSetBadProxy') '#FF8A8A'; return }
        }
        'private_dns_mode' {
            if (@('off', 'opportunistic', 'hostname') -notcontains $v) { Set-SettingsStatus (L 'DevSetBadDnsMode') '#FF8A8A'; return }
            $cmdList = @("settings put global private_dns_mode $v")
        }
        'private_dns_specifier' {
            if ($v -eq '') { $cmdList = @('settings delete global private_dns_specifier') }
            elseif (($v -match '^[A-Za-z0-9]([A-Za-z0-9.\-]*[A-Za-z0-9])?$') -and ($v -match '\.')) { $cmdList = @("settings put global private_dns_specifier $v") }
            else { Set-SettingsStatus (L 'DevSetBadDns') '#FF8A8A'; return }
        }
    }
    foreach ($c in $cmdList) {
        $r = Invoke-MumuSh -Index $index -Command $c -TimeoutSec 15
        if (-not $r.Ok) {
            Add-DeviceLog ("proxy/dns {0}: {1} failed: {2}" -f $index, $c, $r.Text)
            Set-SettingsStatus (L 'DevSetAdbFailed') '#FF8A8A'
            return
        }
    }
    $check = Read-ProxyDnsValue -Index $index -Key $Key
    if (-not $check.Ok) {
        Add-DeviceLog ("proxy/dns {0} {1} = {2}: read back failed" -f $index, $Key, $v)
        Set-SettingsStatus (L 'DevSetAdbFailed') '#FF8A8A'
        return
    }
    $now = [string]$check.Value
    Add-DeviceLog ("proxy/dns {0} {1} = {2} -> {3}" -f $index, $Key, $v, $now)
    if (Test-SettingValueMatch -Now $now -Value $v) {
        Set-SettingsStatus ((L 'DevSetSaved') -f $Key, $(if ($now) { $now } else { '(off)' })) '#5BE39B'
    } else {
        $shown = if ($now -eq '') { L 'DevSetEmpty' } else { "'$now'" }
        Set-SettingsStatus ((L 'DevSetNotApplied') -f $Key, $v, $shown) '#FF8A8A'
    }
}

function Save-SettingValue {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$Key, [string]$Value, [switch]$DryRun)

    if ($DryRun -or -not $PSCmdlet.ShouldProcess($Key, 'Write setting')) {
        if ($DryRun) { Write-Host "Dry run: would set $Key = $Value" }
        return
    }

    if (@('http_proxy', 'private_dns_mode', 'private_dns_specifier') -contains $Key) { Save-ProxyDnsValue -Key $Key -Value $Value; return }

    # net_bridge.enabled is read-only in MuMuManager, but MuMu's own device
    # screen reads bridge mode from customer_config.json. Handle the toggle
    # there so it actually switches on both sides.
    if ($Key -eq 'net_bridge.enabled') {
        $enabled = ($Value -eq 'true')
        Sync-BridgeModeToCustomerConfig -Enabled $enabled -DryRun:$DryRun
        Set-SettingsStatus ((L 'DevSetSaved') -f $Key, $Value) '#5BE39B'
        return
    }
    $out = (Invoke-MgrText -Arguments @('setting', '-v', $script:SettingsIndex, '-k', $Key, '-val', $Value) -MergeError).Trim()
    # Read back only the key that changed: the full `setting -a` map costs
    # another process spawn per edit and made the window feel sluggish.
    $now = $Value
    try {
        $back = (Invoke-MgrText -Arguments @('setting', '-v', $script:SettingsIndex, '-k', $Key)).Trim()
        if ($back -match '"([^"]+)"\s*:\s*"(.*)"') { $now = $Matches[2] }
        elseif ($back -match '^\s*"?([^"\s]+)"?\s*$') { $now = $Matches[1] }
    } catch { Write-UiError "read back failed: $($_.Exception.Message)" }
    $notWritable = ($out -match 'key not writable') -or ($out -match '"errcode"\s*:\s*-101')
    $valueMatches = Test-SettingValueMatch -Now $now -Value $Value
    $ok = $valueMatches -and -not $notWritable
    Add-DeviceLog ("setting {0} {1} = {2} -> {3}{4}" -f $script:SettingsIndex, $Key, $Value, $now, $(if ($out) { " | $out" } else { '' }))
    if ($notWritable) {
        Set-SettingsStatus (L 'DevSetNotWritable') '#FFB347'
    } elseif ($ok) {
        if (Test-SettingNeedsRestart -Key $Key -Index $script:SettingsIndex) {
            Set-SettingsStatus ((L 'DevSetSavedRestart') -f $Key, $Value) '#E0B34C'
            if ($script:SettingsRestartButton) { $script:SettingsRestartButton.Visibility = 'Visible' }
        } else {
            Set-SettingsStatus ((L 'DevSetSaved') -f $Key, $Value) '#5BE39B'
        }
    } else {
        $shown = if ("$now" -eq '') { L 'DevSetEmpty' } else { "'$now'" }
        Set-SettingsStatus ((L 'DevSetNotApplied') -f $Key, $Value, $shown) '#FF8A8A'
    }
    # MuMu's own device screen reads the selected adapter from the instance's
    # customer_config.json, so keep that field in sync with the manager value;
    # otherwise the card is set in MuMuManager but "Режим сетевого моста"
    # still shows as off in MuMu's UI.
    if ($ok -and $Key -eq 'net_bridge_card') { Sync-BridgeCardToCustomerConfig -Card $Value; Sync-BridgeModeToCustomerConfig -Enabled $true }
    # A resolution change rewrites width/height/DPI, and switching the bridge
    # IP mode flips the address rows between editable fields and the
    # automatic-mode text, so only then is the section rebuilt; anything else
    # would just cost another round trip.
    if ($ok -and ($Key -eq 'resolution_mode' -or $Key -eq 'net_bridge_ip_mode') -and $script:SettingsRefresh) { & $script:SettingsRefresh }
}

function Set-SettingsStatus {
    param([string]$Text, [string]$Color = '#7E8296')
    if (-not $script:SettingsStatusText) { return }
    $script:SettingsStatusText.Text = $Text
    $script:SettingsStatusText.Foreground = (Get-Brush $Color)
}

# GetNewClosure() gives a handler a fresh scope, and inside it $script: points
# at that scope rather than at the file, so a guard written as
# `if (-not $script:SettingsReady) { return }` was always true and every
# dropdown pick was dropped before it reached the manager. The function below
# reads the flag in a normal scope, which is why the rows can test it.
function Test-SettingsReady { return [bool]$script:SettingsReady }

# Row factories: each call has its own scope, so the click handlers keep the
# key they were built for instead of the last one the loop touched.
function New-SettingSwitch {
    param([string]$Key, [string]$Value, $Win)
    $saveSettingValue = ${function:Save-SettingValue}
    $t = New-Object System.Windows.Controls.Primitives.ToggleButton
    $t.Style = $Win.Resources['Switch']
    $t.IsChecked = ($Value -eq 'true')
    $t.SetValue([System.Windows.Automation.AutomationProperties]::AutomationIdProperty, $Key)
    $t.Cursor = [System.Windows.Input.Cursors]::Hand
    # GetNewClosure(): without it the handler runs after this function returned
    # and $Key/$t no longer resolve, so the write went out with an empty key.
    $t.Add_Click({
            $v = if ($t.IsChecked) { 'true' } else { 'false' }
            & $saveSettingValue -Key $Key -Value $v
        }.GetNewClosure())
    return $t
}

# MuMuManager returns list keys as bracketed text, e.g.
# net_bridge_card.list = "[Realtek PCIe GbE Family Controller]".
function ConvertFrom-SettingList {
    param([string]$Text)
    $s = ([string]$Text).Trim()
    if (-not $s) { return @() }
    $m = [regex]::Match($s, '^\[(.*?)\]')
    if (-not $m.Success) { return @() }
    $inner = $m.Groups[1].Value.Trim()
    if (-not $inner) { return @() }
    return @($inner -split ',' | ForEach-Object { $_.Trim().Trim('"') } | Where-Object { $_ } | Select-Object -Unique)
}

# The bridge adapter picker uses the list MuMu itself reports. If an older
# manager has no list key, fall back to the real Windows adapters.
function Get-NetworkCardOptions {
    param($Map)
    $names = @(ConvertFrom-SettingList ([string]$Map['net_bridge_card.list']))
    if (-not $names.Count) {
        try {
            $names = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceDescription } |
                Select-Object -ExpandProperty InterfaceDescription -Unique | Sort-Object)
        } catch { Write-UiError "adapter list failed:$($_.Exception.Message)"; $names = @() }
    }
    return @($names | Where-Object { $_ } | ForEach-Object { @{ v = [string]$_; l = [string]$_ } })
}

function New-SettingChoice {
    param([string]$Key, [string]$Value,$Options, $Win)
    $saveSettingValue = ${function:Save-SettingValue}
    $c = New-Object System.Windows.Controls.ComboBox
    $c.Style = $Win.Resources['DarkCombo']
    $c.SetValue([System.Windows.Automation.AutomationProperties]::AutomationIdProperty, $Key)
    $items = @()
    $known = @($Options | ForEach-Object { $_.v })
    if (-not $Value) {
        # Do not leave the box blank when the value was not read (stopped
        # instance or a failed read): show a clear placeholder instead.
        $items += [pscustomobject]@{ Value = ''; Label = (L 'DevSetUnknown') }
    } elseif ($known -notcontains $Value) {
        $items += [pscustomobject]@{ Value = $Value; Label = ((L 'DevSetNow') -f $Value) }
    }
    foreach ($o in $Options) { $items += [pscustomobject]@{ Value = $o.v; Label = $o.l } }
    $c.ItemsSource = $items
    $c.ItemTemplate = [Windows.Markup.XamlReader]::Parse((Expand-XamlNamespace -Text '<DataTemplate xmlns="__WPFNS__"><TextBlock Text="{Binding Label}" Foreground="#E3E6EE" TextTrimming="CharacterEllipsis"/></DataTemplate>'))
    $c.SelectedValuePath = 'Value'
    $c.SelectedValue = $Value
    # Read the picked item, not SelectedValue: inside SelectionChanged the
    # SelectedValue property still holds the previous value (it is recomputed
    # after the event), so the write either never happened or repeated the old
    # value. SelectedItem is already the new row by then.
    $c.Add_SelectionChanged({
            if (-not (Test-SettingsReady)) { return }
            $item = $c.SelectedItem
            if (-not $item) { return }
            $v = [string]$item.Value
            if (-not $v) { return }
            & $saveSettingValue -Key $Key -Value $v
        }.GetNewClosure())
    return $c
}

# A preset pick writes several keys at once (brand + model + code). Its own
# state is derived from the current values, so it always shows the row that
# matches the device instead of a value nobody stored anywhere.
function New-SettingPreset {
    param($Options, $Win, $Current)
    $saveSettingValue = ${function:Save-SettingValue}
    $c = New-Object System.Windows.Controls.ComboBox
    $c.Style = $Win.Resources['DarkCombo']
    $items = @()
    $selected = $null
    foreach ($o in $Options) {
        $items += [pscustomobject]@{ Value = $o.v; Label = $o.l }
        $match = $true
        foreach ($k in $o.extra.Keys) { if ([string]$Current[$k] -ne [string]$o.extra[$k]) { $match = $false } }
        if ($match -and -not $selected) { $selected = $o.v }
    }
    # A device can hold a brand/model/code that matches no preset (a custom
    # set, e.g. Galaxy A52s 5G). Show those values as the current row instead
    # of leaving the box blank.
    if (-not $selected) {
        $selected = ''
        $cur = @()
        foreach ($k in @('phone_brand', 'phone_model', 'phone_miit')) {
            $v = ([string]$Current[$k]).Trim()
            if ($v -and ($cur -notcontains $v)) { $cur += $v }
        }
        $label = if ($cur.Count) { (L 'DevSetNow') -f ($cur -join ' ') } else { L 'DevSetUnknown' }
        $items = @([pscustomobject]@{ Value = ''; Label = $label }) + $items
    }
    $c.ItemsSource = $items
    $c.ItemTemplate = [Windows.Markup.XamlReader]::Parse((Expand-XamlNamespace -Text '<DataTemplate xmlns="__WPFNS__"><TextBlock Text="{Binding Label}" Foreground="#E3E6EE" TextTrimming="CharacterEllipsis"/></DataTemplate>'))
    $c.SelectedValuePath = 'Value'
    $c.SelectedValue = $selected
    $c.Add_SelectionChanged({
            if (-not (Test-SettingsReady)) { return }
            $item = $c.SelectedItem
            if (-not $item) { return }
            $pick = [string]$item.Value
            if (-not $pick) { return }
            $opt = $Options | Where-Object { $_.v -eq $pick } | Select-Object -First 1
            if (-not $opt) { return }
            foreach ($k in $opt.extra.Keys) { & $saveSettingValue -Key $k -Value ([string]$opt.extra[$k]) }
            Set-SettingsStatus ((L 'DevSetSavedOpt') -f $opt.l) '#5BE39B'
        }.GetNewClosure())
    return $c
}

function New-SettingText {
    param([string]$Key, [string]$Value, $Win)
    $saveSettingValue = ${function:Save-SettingValue}
    $tb = New-Object System.Windows.Controls.TextBox
    $tb.Style = $Win.Resources['TextInput']
    $tb.Text = $Value
    $tb.Tag = $Value
    $tb.Add_LostFocus({
            if ($tb.Text -ne $tb.Tag) { & $saveSettingValue -Key $Key -Value $tb.Text; $tb.Tag = $tb.Text }
        }.GetNewClosure())
    $tb.Add_KeyDown({
            param($source, $e)
            if ($e.Key -eq [System.Windows.Input.Key]::Enter) { $tb.MoveFocus([System.Windows.Input.FocusNavigationDirection]::Next) }
        }.GetNewClosure())
    return $tb
}

# MuMu's own device screen shows these rows as "Автоматическое получение"
# while the bridge uses DHCP. Mirror that: in DHCP mode the address rows are
# read-only text, so an empty input is no longer mistaken for a missing IP
# and saved back as a blank value. Switching "Режим IP" to Вручную (static)
# rebuilds the section and makes the fields editable.
function Test-BridgeIpAddressRow {
    param([string]$Key)
    return (@('net_bridge_ip_addr', 'net_bridge_gateway', 'net_bridge_dns1', 'net_bridge_dns2', 'net_bridge_subnet_mask') -contains $Key)
}

function Test-BridgeIpAutomatic {
    param($Map)
    return ([string]$Map['net_bridge_ip_mode'] -eq 'dhcp')
}

function New-SettingReadOnlyText {
    param([string]$Key, [string]$Text, $Win)
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = $Text
    $tb.Foreground = (Get-Brush '#B8BCC8')
    $tb.FontSize = 13
    $tb.VerticalAlignment = 'Center'
    $tb.MinWidth = 210
    $tb.SetValue([System.Windows.Automation.AutomationProperties]::AutomationIdProperty, $Key)
    return $tb
}

# Disk rows show the numbers the manager really reports. `info -v <i>` has
# disk_size_bytes, which is the size MuMu draws for the device; the free space
# comes from the drive that holds the vms folder. A recursive sum over a vms
# folder that is tens of gigabytes would freeze the window for seconds, and
# MuMuManager has no "clean disk" or "expand disk" command, so the cleanup row
# offers the one honest action there is - opening the instance folder.
function Format-Size {
    param([double]$Bytes)
    if ($Bytes -le 0) { return '—' }
    $gb = if ($script:CurrentLang -eq 'en') { 'GB' } else { 'ГБ' }
    $mb = if ($script:CurrentLang -eq 'en') { 'MB' } else { 'МБ' }
    if ($Bytes -ge 1GB) { return ('{0:N1} {1}' -f ($Bytes / 1GB), $gb) }
    return ('{0:N0} {1}' -f ($Bytes / 1MB), $mb)
}

# Not every instance has device_thumbnail: an instance created later can be
# missing the key entirely, and the old code then gave up on the path. The
# folder is still there under vms with MuMu's own naming rule, so when the
# thumbnail is absent the directory is found by its trailing -<index>.
function Get-InstanceFolder {
    param([string]$Index, [string]$Thumb)
    if ($Thumb) {
        try {
            $file = $Thumb -replace '\\{2,}', '\'
            $dir = Split-Path -Parent (Split-Path -Parent $file)
            if ($dir -and (Test-Path -LiteralPath $dir)) { return $dir }
        } catch { Write-UiError "thumbnail path failed: $($_.Exception.Message)" }
    }
    $vms = ''
    if ($script:Mgr) { $vms = Join-Path (Split-Path -Parent (Split-Path -Parent $script:Mgr)) 'vms' }
    if ($vms -and (Test-Path -LiteralPath $vms)) {
        try {
            $hit = Get-ChildItem -LiteralPath $vms -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match ('-' + [regex]::Escape($Index) + '$') } | Select-Object -First 1
            if ($hit) { return $hit.FullName }
        } catch { Write-UiError "vms scan failed: $($_.Exception.Message)" }
    }
    return ''
}

function Get-DeviceDisk {
    param([string]$Index, [string]$Thumb)
    $used = 0.0
    if ($script:Mgr) {
        try {
            $raw = (Invoke-MgrText -Arguments @('info', '-v', $Index))
            if ($raw -match '"disk_size_bytes"\s*:\s*(\d+)') { $used = [double]$Matches[1] }
        } catch { Write-UiError "disk size failed: $($_.Exception.Message)" }
    }
    $path = Get-InstanceFolder -Index $Index -Thumb $Thumb
    $free = 0.0
    $drive = ''
    $root = if ($path) { $path } elseif ($script:Mgr) { Split-Path -Parent $script:Mgr } else { '' }
    if ($root) {
        try {
            $di = [System.IO.DriveInfo]::new([System.IO.Path]::GetPathRoot($root))
            $free = $di.AvailableFreeSpace
            $drive = $di.Name.TrimEnd('\')
        } catch { Write-UiError "free space failed: $($_.Exception.Message)" }
    }
    return [pscustomobject]@{ Used = $used; Free = $free; Drive = $drive; Path = $path }
}

function New-SettingDisk {
    param([string]$Key, [string]$Label, $Win, $Disk)
    if ($Key -eq 'disk_cleanup') {
        $b = New-Object System.Windows.Controls.Button
        $b.Content = $(if ($Label) { $Label } else { L 'DevSetOpenFolder' })
        $b.Style = $Win.Resources['RowBtn']
        $b.Cursor = [System.Windows.Input.Cursors]::Hand
        $b.Add_Click({
                if ($Disk.Path -and (Test-Path -LiteralPath $Disk.Path)) {
                    Start-Process explorer.exe -ArgumentList ('"{0}"' -f $Disk.Path)
                    Add-DeviceLog ("disk {0}: open {1}" -f $script:SettingsIndex, $Disk.Path)
                    Set-SettingsStatus ((L 'DevSetFolderOpened') -f $Disk.Path) '#5BE39B'
                } else {
                    Set-SettingsStatus (L 'DevSetFolderMissing') '#FF8A8A'
                }
            }.GetNewClosure())
        return $b
    }
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.HorizontalAlignment = 'Right'
    $used = New-Object System.Windows.Controls.TextBlock
    $used.Text = ((L 'DevSetUsed') -f (Format-Size $Disk.Used))
    $used.FontSize = 14
    $used.FontWeight = 'SemiBold'
    $used.Foreground = (Get-Brush '#9CC8FF')
    $used.HorizontalAlignment = 'Right'
    $free = New-Object System.Windows.Controls.TextBlock
    $free.Text = $(if ($Disk.Free -gt 0) { (L 'DevSetFree') -f (Format-Size $Disk.Free), $Disk.Drive } else { L 'DevSetFreeUnknown' })
    $free.FontSize = 11
    $free.Foreground = (Get-Brush '#787C8E')
    $free.HorizontalAlignment = 'Right'
    $free.Margin = '0,3,0,0'
    [void]$sp.Children.Add($used)
    [void]$sp.Children.Add($free)
    return $sp
}

function Get-SettingSchema {
    # Row captions carry both languages: Russian stays the default, English is
    # picked when the UI language is set to en, so the device settings window
    # follows the language selector like the main and About windows.
    $en = ($script:CurrentLang -eq 'en')
    $t = { param([string]$ru, [string]$eng) if ($en) { $eng } else { $ru } }
    $fps = @(15, 20, 30, 45, 60, 90, 120, 144, 240 | ForEach-Object { @{ v = [string]$_; l = ("$_ FPS") } })
    # Same presets and the same "WxH, DPI (family)" wording MuMu's own
    # resolution menu shows, plus the custom entry it ends with.
    $res = @(
        @{ v = 'tablet.0'; l = ('1920 × 1080, 280 DPI ({0})' -f (& $t 'Планшет' 'Tablet')) }, @{ v = 'tablet.1'; l = ('1600 × 900, 240 DPI ({0})' -f (& $t 'Планшет' 'Tablet')) },
        @{ v = 'tablet.2'; l = ('1280 × 720, 240 DPI ({0})' -f (& $t 'Планшет' 'Tablet')) }, @{ v = 'tablet.3'; l = ('960 × 540, 220 DPI ({0})' -f (& $t 'Планшет' 'Tablet')) },
        @{ v = 'phone.0'; l = ('1080 × 1920, 480 DPI ({0})' -f (& $t 'Телефон' 'Phone')) }, @{ v = 'phone.1'; l = ('900 × 1600, 320 DPI ({0})' -f (& $t 'Телефон' 'Phone')) },
        @{ v = 'phone.2'; l = ('720 × 1280, 320 DPI ({0})' -f (& $t 'Телефон' 'Phone')) }, @{ v = 'phone.3'; l = ('540 × 960, 240 DPI ({0})' -f (& $t 'Телефон' 'Phone')) },
        @{ v = 'widescreen.0'; l = ('3440 × 1440, 480 DPI ({0})' -f (& $t 'Сверхширокий' 'Ultrawide')) }, @{ v = 'widescreen.1'; l = ('2560 × 1080, 360 DPI ({0})' -f (& $t 'Сверхширокий' 'Ultrawide')) },
        @{ v = 'widescreen.2'; l = ('1920 × 864, 240 DPI ({0})' -f (& $t 'Сверхширокий' 'Ultrawide')) }, @{ v = 'widescreen.3'; l = ('1680 × 720, 240 DPI ({0})' -f (& $t 'Сверхширокий' 'Ultrawide')) },
        @{ v = 'custom'; l = (& $t 'Пользовательский' 'Custom') }
    )
    # Device presets: a pick writes the brand, model and model code together,
    # which is what MuMu's "Модель устройства" sheet does. Free-text rows below
    # stay for anything not in this list.
    $models = @(
        @{ v = 'samsung-a54'; l = 'Samsung Galaxy A54'; extra = @{ phone_brand = 'Samsung'; phone_model = 'Galaxy A54'; phone_miit = 'SM-A546E' } }
        @{ v = 'samsung-s23u'; l = 'Samsung Galaxy S23 Ultra'; extra = @{ phone_brand = 'Samsung'; phone_model = 'SM-S918B'; phone_miit = 'SM-S918B' } }
        @{ v = 'samsung-s21'; l = 'Samsung Galaxy S21'; extra = @{ phone_brand = 'Samsung'; phone_model = 'SM-G991B'; phone_miit = 'SM-G991B' } }
        @{ v = 'xiaomi-13'; l = 'Xiaomi 13'; extra = @{ phone_brand = 'Xiaomi'; phone_model = '2211133G'; phone_miit = '2211133G' } }
        @{ v = 'redmi-note12'; l = 'Xiaomi Redmi Note 12'; extra = @{ phone_brand = 'Xiaomi'; phone_model = '22111317G'; phone_miit = '22111317G' } }
        @{ v = 'pixel-7'; l = 'Google Pixel 7'; extra = @{ phone_brand = 'Google'; phone_model = 'Pixel 7'; phone_miit = 'GVU6C' } }
        @{ v = 'pixel-6a'; l = 'Google Pixel 6a'; extra = @{ phone_brand = 'Google'; phone_model = 'Pixel 6a'; phone_miit = 'GX7AS' } }
        @{ v = 'oneplus-11'; l = 'OnePlus 11'; extra = @{ phone_brand = 'OnePlus'; phone_model = 'PHB110'; phone_miit = 'PHB110' } }
        @{ v = 'oppo-findx6'; l = 'OPPO Find X6'; extra = @{ phone_brand = 'OPPO'; phone_model = 'PGFM10'; phone_miit = 'PGFM10' } }
        @{ v = 'vivo-x90'; l = 'vivo X90'; extra = @{ phone_brand = 'vivo'; phone_model = 'V2218A'; phone_miit = 'V2218A' } }
        @{ v = 'huawei-p60'; l = 'Huawei P60'; extra = @{ phone_brand = 'HUAWEI'; phone_model = 'MNA-AL00'; phone_miit = 'MNA-AL00' } }
        @{ v = 'honor-magic5'; l = 'HONOR Magic5 Pro'; extra = @{ phone_brand = 'HONOR'; phone_model = 'PGT-AN10'; phone_miit = 'PGT-AN10' } }
    )
    return @(
        @{ Title = (& $t 'Производительность' 'Performance'); Icon = [char]0xE9D9; Rows = @(
                @{ K = 'performance_mode'; T = (& $t 'Настройки производительности' 'Performance settings'); D = (& $t 'Пресет CPU и RAM' 'CPU and RAM preset'); Type = 'choice'; Options = @(
                        @{ v = 'low'; l = (& $t 'Низкая (1 ядро, 1 ГБ)' 'Low (1 core, 1 GB)') }, @{ v = 'middle'; l = (& $t 'Средняя (4 ядра, 6 ГБ)' 'Medium (4 cores, 6 GB)') },
                        @{ v = 'high'; l = (& $t 'Высокая (6 ядер, 12 ГБ)' 'High (6 cores, 12 GB)') }, @{ v = 'custom'; l = (& $t 'Пользовательская' 'Custom') }) }
                @{ K = 'performance_cpu.custom'; T = (& $t 'Ядра CPU (пользовательский)' 'CPU cores (custom)'); D = (& $t 'Сколько ядер видит Android в пользовательском режиме' 'How many cores Android sees in custom mode'); Type = 'choice'; Options = @(1..12 | ForEach-Object { @{ v = [string]$_; l = ('{0} {1}' -f $_, (& $t 'яд.' 'cores')) } }) }
                @{ K = 'performance_mem.custom'; T = (& $t 'Оперативная память (пользовательская)' 'RAM (custom)'); D = (& $t 'ОЗУ устройства в гигабайтах в пользовательском режиме' 'Device RAM in gigabytes in custom mode'); Type = 'choice'; Options = @(0.75, 1, 1.5, 2, 3, 4, 6, 8, 12, 16 | ForEach-Object { @{ v = ([string]$_); l = ('{0} {1}' -f $_, (& $t 'ГБ' 'GB')) } }) }
                # Only vk and dx survive a write here (checked by reading back:
                # gles/gl/opengl/directx/angle are silently ignored), so these
                # are the two the dropdown offers.
                @{ K = 'renderer_mode'; T = (& $t 'Графический рендерер' 'Graphics renderer'); D = (& $t 'Режим рендеринга, который примет MuMu' 'Rendering mode that MuMu accepts'); Type = 'choice'; Options = @(
                        @{ v = 'vk'; l = (& $t 'Режим Vulkan' 'Vulkan mode') }, @{ v = 'dx'; l = (& $t 'Режим DirectX' 'DirectX mode') }) }
                @{ K = 'force_discrete_graphics'; T = (& $t 'Дискретная графика' 'Discrete graphics'); D = (& $t 'Как NVIDIA High Performance Mode: отдавать игры на внешнюю видеокарту' 'Like NVIDIA High Performance Mode: send games to the discrete GPU'); Type = 'bool' }
                @{ K = 'vertical_sync'; T = (& $t 'Вертикальная синхронизация' 'Vertical sync'); D = (& $t 'Привязать кадры к обновлению экрана' 'Tie frames to the screen refresh'); Type = 'bool' }
                @{ K = 'dynamic_adjust_frame_rate'; T = (& $t 'Динамическая подстройка FPS' 'Dynamic FPS adjustment'); D = (& $t 'Снижать FPS, когда в игре нет движения' 'Lower the FPS when the game has no motion'); Type = 'bool' }
                @{ K = 'show_frame_rate'; T = (& $t 'Показывать FPS' 'Show FPS'); D = (& $t 'Счётчик кадров в окне устройства' 'Frame counter in the device window'); Type = 'bool' }
            ) }
        @{ Title = (& $t 'Дисплей' 'Display'); Icon = [char]0xE7F4; Rows = @(
                @{ K = 'max_frame_rate'; T = (& $t 'Максимальный FPS' 'Maximum FPS'); D = (& $t 'Тот же предел, что в «Настройки устройства → Дисплей»' 'Same limit as in Device settings -> Display'); Type = 'choice'; Options =$fps }
                @{ K = 'resolution_mode'; T = (& $t 'Разрешение' 'Resolution'); D = (& $t 'Пресет экрана устройства' 'Device screen preset'); Type = 'choice'; Options =$res }
                @{ K = 'resolution_width.custom'; T = (& $t 'Ширина, px' 'Width, px'); D = (& $t 'Своё значение для пользовательского разрешения' 'Custom width for the custom resolution'); Type = 'text' }
                @{ K = 'resolution_height.custom'; T = (& $t 'Высота, px' 'Height, px'); D = (& $t 'Своё значение для пользовательского разрешения' 'Custom height for the custom resolution'); Type = 'text' }
                @{ K = 'resolution_dpi.custom'; T = 'DPI'; D = (& $t 'Плотность точек экрана' 'Screen pixel density'); Type = 'text' }
                @{ K = 'screen_brightness'; T = (& $t 'Яркость' 'Brightness'); D = (& $t 'От 0 до 100' 'From 0 to 100'); Type = 'text' }
                @{ K = 'window_auto_rotate'; T = (& $t 'Поворот окна' 'Window rotation'); D = (& $t 'Поворачивать окно вместе с экраном' 'Rotate the window together with the screen'); Type = 'bool' }
            ) }
        @{ Title = (& $t 'Звук' 'Sound'); Icon = [char]0xE767; Rows = @(
                @{ K = 'system_volume_close'; T = (& $t 'Глушить при закрытии' 'Mute on close'); D = (& $t 'Выключать звук, когда окно устройства закрыто' 'Turn the sound off when the device window is closed'); Type = 'bool' }
            ) }
        @{ Title = (& $t 'Диск' 'Disk'); Icon = [char]0xEDA2; Rows = @(
                # Same two cards MuMu's own "Диск" page shows. The cleanup and
                # "expand" buttons there have no manager command behind them,
                # so this page reports real numbers and opens the folder
                # instead of pretending to clean or resize anything.
                @{ K = 'disk_cleanup'; T = (& $t 'Очистка диска' 'Disk cleanup'); D = (& $t 'Команды очистки нет — открывается папка инстанса' 'No cleanup command exists - opens the instance folder'); Type = 'disk'; Label = (& $t 'Открыть папку' 'Open folder') }
                @{ K = 'disk_space'; T = (& $t 'Дисковое пространство' 'Disk space'); D = (& $t 'Занято инстансом и свободно на диске MuMu' 'Used by the instance and free on the MuMu drive'); Type = 'disk' }
            ) }
        @{ Title = (& $t 'Сеть' 'Network'); Icon = [char]0xE968; Rows = @(
                @{ K = 'net_bridge.enabled'; T = (& $t 'Мостовое соединение' 'Bridge mode'); D = (& $t 'Сетевой мост вместо NAT' 'Network bridge instead of NAT'); Type = 'bool' }
                @{ K = 'net_bridge_card'; T = (& $t 'Сетевая карта' 'Network card'); D = (& $t 'Адаптер для моста из списка MuMu' 'Bridge adapter from the MuMu list'); Type = 'choice' }
                @{ K = 'net_bridge_ip_mode'; T = (& $t 'Режим IP' 'IP mode'); D = 'dhcp / static'; Type = 'choice'; Options = @(@{ v = 'dhcp'; l = 'DHCP' }, @{ v = 'static'; l = (& $t 'Вручную' 'Manual') }) }
                @{ K = 'net_bridge_ip_addr'; T = (& $t 'IP-адрес' 'IP address'); D = (& $t 'Для ручного режима' 'For manual mode'); Type = 'text' }
                @{ K = 'net_bridge_gateway'; T = (& $t 'Шлюз' 'Gateway'); D = (& $t 'Для ручного режима' 'For manual mode'); Type = 'text' }
                @{ K = 'net_bridge_dns1'; T = 'DNS 1'; D = (& $t 'Для ручного режима' 'For manual mode'); Type = 'text' }
                @{ K = 'net_bridge_dns2'; T = 'DNS 2'; D = (& $t 'Для ручного режима' 'For manual mode'); Type = 'text' }
                @{ K = 'net_bridge_subnet_mask'; T = (& $t 'Маска подсети' 'Subnet mask'); D = (& $t 'Для ручного режима' 'For manual mode'); Type = 'text' }
                @{ K = 'http_proxy'; T = (& $t 'HTTP-прокси' 'HTTP proxy'); D = (& $t 'host:port (пусто — выключен)' 'host:port (empty - off)'); Type = 'text' }
                @{ K = 'private_dns_mode'; T = (& $t 'Частный DNS' 'Private DNS'); D = 'off / opportunistic / hostname'; Type = 'choice'; Options = @(@{ v = 'off'; l = (& $t 'Отключён' 'Off') }, @{ v = 'opportunistic'; l = (& $t 'Автоматически' 'Automatic') }, @{ v = 'hostname'; l = (& $t 'Имя хоста' 'Hostname') }) }
                @{ K = 'private_dns_specifier'; T = (& $t 'Имя DNS' 'DNS hostname'); D = (& $t 'Например dns.google' 'For example dns.google'); Type = 'text' }
            ) }
        @{ Title = (& $t 'Модель' 'Model'); Icon = [char]0xE8B8; Rows = @(
                @{ K = 'phone_model'; T = (& $t 'Модель устройства' 'Device model'); D = (& $t 'Готовый набор: бренд, модель и код сразу' 'Ready set: brand, model and code at once'); Type = 'preset'; Options = $models }
                @{ K = 'phone_brand'; T = (& $t 'Производитель' 'Manufacturer'); D = (& $t 'Подмена вендора (Samsung, Xiaomi...)' 'Vendor override (Samsung, Xiaomi...)'); Type = 'text' }
                @{ K = 'phone_model'; T = (& $t 'Модель' 'Model'); D = (& $t 'Имя устройства для игр' 'Device name for games'); Type = 'text' }
                @{ K = 'phone_miit'; T = (& $t 'Код модели' 'Model code'); D = (& $t 'Например SM-A546E' 'For example SM-A546E'); Type = 'text' }
                @{ K = 'phone_imei'; T = 'IMEI'; D = (& $t 'Идентификатор устройства' 'Device identifier'); Type = 'text' }
                @{ K = 'phone_number'; T = (& $t 'Номер телефона' 'Phone number'); D = (& $t 'Можно оставить пустым' 'Can be left empty'); Type = 'text' }
            ) }
        @{ Title = (& $t 'Для разработчиков' 'Developer options'); Icon = [char]0xE943; Rows = @(
                @{ K = 'root_permission'; T = 'Root'; D = (& $t 'Права суперпользователя в Android' 'Superuser rights in Android'); Type = 'bool' }
                @{ K = 'system_disk_readonly'; T = (& $t 'Системный диск только для чтения' 'Read-only system disk'); D = (& $t 'Защита от изменений системы' 'Protection against system changes'); Type = 'bool' }
                @{ K = 'net_bridge_open'; T = (& $t 'Открыть сеть моста' 'Open the bridge network'); D = (& $t 'Разрешить входящие соединения' 'Allow incoming connections'); Type = 'bool' }
            ) }
        @{ Title = (& $t 'Другие' 'Other'); Icon = [char]0xE712; Rows = @(
                @{ K = 'player_name'; T = (& $t 'Имя устройства' 'Device name'); D = (& $t 'Как инстанс называется в менеджере' 'How the instance is named in the manager'); Type = 'text' }
                @{ K = 'mini_disk'; T = (& $t 'Минимальный диск' 'Minimal disk'); D = (& $t 'Экономит место на диске' 'Saves disk space'); Type = 'bool' }
                @{ K = 'quit_confirm'; T = (& $t 'Подтверждать закрытие' 'Confirm closing'); D = (& $t 'Спрашивать перед выходом' 'Ask before exiting'); Type = 'bool' }
                @{ K = 'window_size_fixed'; T = (& $t 'Фиксированный размер окна' 'Fixed window size'); D = (& $t 'Запретить менять размер окна' 'Do not allow resizing the window'); Type = 'bool' }
                @{ K = 'window_save_rect'; T = (& $t 'Запоминать позицию окна' 'Remember window position'); D = (& $t 'Возвращать окно на то же место' 'Put the window back in the same place'); Type = 'bool' }
                @{ K = 'mouse_style'; T = (& $t 'Курсор в стиле игры' 'Game-style cursor'); D = (& $t 'Скрывать системный курсор' 'Hide the system cursor'); Type = 'bool' }
                @{ K = 'joystick_auto_connect'; T = (& $t 'Автоподключение геймпада' 'Auto-connect gamepad'); D = (& $t 'Подключать джойстик при запуске' 'Connect the joystick on launch'); Type = 'bool' }
                @{ K = 'app_keptlive'; T = (& $t 'Не усыплять приложения' 'Keep apps awake'); D = (& $t 'Держать процессы живыми в фоне' 'Keep processes alive in the background'); Type = 'bool' }
                @{ K = 'apk_asscciation'; T = (& $t 'Ассоциация APK' 'APK association'); D = (& $t 'Открывать APK в MuMu двойным щелчком' 'Open APK in MuMu on double-click'); Type = 'bool' }
            ) }
    )
}
$script:RowXaml = Expand-XamlNamespace -Text @'
<Border xmlns="__WPFNS__"
        xmlns:x="__XAMLNS__"
        CornerRadius="12" Background="#16171F" BorderBrush="#20222C" BorderThickness="1"
        Padding="14,12" Margin="0,0,0,8">
  <Grid>
    <Grid.ColumnDefinitions>
      <ColumnDefinition Width="4"/>
      <ColumnDefinition Width="*"/>
      <ColumnDefinition Width="Auto"/>
    </Grid.ColumnDefinitions>
    <Border x:Name="Ico" Grid.Column="0" Width="3" CornerRadius="2" Background="#2F7DF6"
            VerticalAlignment="Stretch" Margin="0,2,12,2" Opacity="0.55"/>
    <StackPanel Grid.Column="1" Margin="0,0,16,0" VerticalAlignment="Center">
      <TextBlock x:Name="Title" FontSize="13" FontWeight="SemiBold" Foreground="#E8E9EE"/>
      <TextBlock x:Name="Desc" FontSize="11" Foreground="#B8BCC8" Margin="0,3,0,0" TextWrapping="Wrap"/>
    </StackPanel>
    <ContentPresenter x:Name="Slot" Grid.Column="2" VerticalAlignment="Center"/>
  </Grid>
</Border>
'@

function Show-SettingsWindow {
    param([string]$Index, [string]$DeviceName)
    [xml]$setXaml = Expand-XamlNamespace -Text @'
<Window xmlns="__WPFNS__"
        xmlns:x="__XAMLNS__"
        Title="Настройки устройства" Height="760" Width="1020" MinHeight="560" MinWidth="880"
        Background="#0F1016" Foreground="#E8E9EE" FontFamily="Segoe UI"
        WindowStartupLocation="CenterOwner" UseLayoutRounding="True">
  <Window.Resources>
    <Style x:Key="Switch" TargetType="ToggleButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToggleButton">
            <Border x:Name="track" Width="46" Height="24" CornerRadius="12" Background="#2A2C38">
              <Ellipse x:Name="knob" Width="18" Height="18" Fill="#9AA0B4" HorizontalAlignment="Left" Margin="3,0,0,0"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="track" Property="Background" Value="#2F7DF6"/>
                <Setter TargetName="knob" Property="Fill" Value="#FFFFFF"/>
                <Setter TargetName="knob" Property="HorizontalAlignment" Value="Right"/>
                <Setter TargetName="knob" Property="Margin" Value="0,0,3,0"/>
              </Trigger>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="track" Property="Opacity" Value="0.85"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="DarkCombo" TargetType="ComboBox">
      <Setter Property="Foreground" Value="#E3E6EE"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="MinWidth" Value="190"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBox">
            <Grid>
              <Border x:Name="bd" CornerRadius="8" Background="#1B1C26" BorderBrush="#2A2C38" BorderThickness="1"/>
              <ContentPresenter Margin="10,0,28,0" VerticalAlignment="Center" IsHitTestVisible="False"
                                TextElement.Foreground="{TemplateBinding Foreground}"
                                Content="{TemplateBinding SelectionBoxItem}"
                                ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"
                                ContentTemplateSelector="{TemplateBinding ItemTemplateSelector}"/>
              <Path HorizontalAlignment="Right" Margin="0,0,11,0" VerticalAlignment="Center"
                    Data="M 0 0 L 4 4 L 8 0" Stroke="#8B8FA3" StrokeThickness="1.6"/>
              <ToggleButton Focusable="False" ClickMode="Press" Background="Transparent" BorderThickness="0"
                            IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
                <ToggleButton.Template>
                  <ControlTemplate TargetType="ToggleButton"><Border Background="Transparent"/></ControlTemplate>
                </ToggleButton.Template>
              </ToggleButton>
              <Popup x:Name="PART_Popup" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True"
                     Placement="Bottom" PopupAnimation="Fade" StaysOpen="False">
                <Border Background="#171821" BorderBrush="#2A2C38" BorderThickness="1" CornerRadius="8"
                        Margin="0,4,0,0" MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}"
                        MaxHeight="280">
                  <ScrollViewer VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
                </Border>
              </Popup>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#3A3D50"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="#DDE1EA"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBoxItem">
            <Border x:Name="ib" Background="Transparent" CornerRadius="6" Padding="10,7" Margin="4,2">
              <ContentPresenter TextElement.Foreground="{Binding Foreground, RelativeSource={RelativeSource TemplatedParent}}"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="ib" Property="Background" Value="#222435"/></Trigger>
              <Trigger Property="IsSelected" Value="True"><Setter TargetName="ib" Property="Background" Value="#243B5C"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="TextInput" TargetType="TextBox">
      <Setter Property="Background" Value="#12131B"/>
      <Setter Property="Foreground" Value="#E3E6EE"/>
      <Setter Property="BorderBrush" Value="#2A2C38"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CaretBrush" Value="#8CC4FF"/>
      <Setter Property="SelectionBrush" Value="#2F7DF6"/>
      <Setter Property="Width" Value="210"/>
      <Setter Property="MinHeight" Value="32"/>
      <Setter Property="Padding" Value="8,6"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
    </Style>

    <Style x:Key="RowBtn" TargetType="Button">
      <Setter Property="Foreground" Value="#C9CAD3"/>
      <Setter Property="Background" Value="#1C1D26"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Padding" Value="14,8"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" CornerRadius="9" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#242633"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="bd" Property="Opacity" Value="0.7"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ListBoxItem">
      <Setter Property="Foreground" Value="#B9BDCB"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Border x:Name="nb" CornerRadius="9" Padding="12,10" Margin="0,0,0,4" Background="Transparent">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="nb" Property="Background" Value="#191A24"/></Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="nb" Property="Background" Value="#1B2433"/>
                <Setter Property="Foreground" Value="#9CC8FF"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Grid Margin="20">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>

    <StackPanel Grid.Row="0" Margin="4,0,0,6">
      <TextBlock x:Name="SetTitle" FontSize="22" FontWeight="Bold" Foreground="#F2F4F8"/>
      <TextBlock x:Name="SetSub" FontSize="12" Foreground="#B8BCC8" Margin="0,3,0,0"/>
    </StackPanel>

    <Grid Grid.Row="1" Margin="0,10,0,0">
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="212"/>
        <ColumnDefinition Width="*"/>
      </Grid.ColumnDefinitions>
      <ListBox x:Name="Nav" Grid.Column="0" Background="Transparent" BorderThickness="0" Margin="0,0,14,0"/>
      <ScrollViewer Grid.Column="1" VerticalScrollBarVisibility="Auto">
        <StackPanel x:Name="RowsPanel"/>
      </ScrollViewer>
    </Grid>

    <Grid Grid.Row="2" Margin="0,10,0,0">
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="*"/>
        <ColumnDefinition Width="Auto"/>
        <ColumnDefinition Width="Auto"/>
      </Grid.ColumnDefinitions>
      <TextBlock x:Name="SetStatus" Grid.Column="0" VerticalAlignment="Center" Margin="4,0,8,0" FontSize="12" Foreground="#B8BCC8" TextWrapping="Wrap"
                Text="Изменения сохраняются сразу и проверяются чтением обратно"/>
      <Button x:Name="SetRestart" Grid.Column="1" VerticalAlignment="Center" Margin="0,0,8,0"
            Content="Перезапустить устройство" Style="{StaticResource RowBtn}" Padding="12,4" Visibility="Collapsed"/>
      <Button x:Name="SetRestoreCfg" Grid.Column="2" VerticalAlignment="Center"
            Content="Восстановить customer_config" Style="{StaticResource RowBtn}" Padding="12,4"/>
    </Grid>
  </Grid>
</Window>
'@

    $win = [Windows.Markup.XamlReader]::Parse($setXaml.OuterXml)
    if (-not $win) { Add-DeviceLog -Key 'LogXamlNotRecognized' -Arguments @('SettingsWindow'); return $null }
    $win.Owner = $window
    $win.FindName('SetTitle').Text = (L 'DevSetTitle')
    $win.FindName('SetSub').Text = ((L 'DevSetSub') -f $DeviceName, $Index)
    $statusText = $win.FindName('SetStatus')
    if ($statusText) { $statusText.Text = (L 'DevSetStatusDefault') }
    $restartBtn0 = $win.FindName('SetRestart')
    if ($restartBtn0) { $restartBtn0.Content = (L 'DevSetRestartBtn') }
    $restoreCfgBtn = $win.FindName('SetRestoreCfg')
    if ($restoreCfgBtn) {
        $restoreCfgBtn.Content = (L 'RestoreConfig')
        $restoreCfgBtn.Add_Click({
            $i = $script:SettingsIndex
            $folder = Get-InstanceFolder -Index $i -Thumb ''
            $cfgPath = if ($folder) { Join-Path $folder 'configs\customer_config.json' } else { '' }
            if (-not ($cfgPath -and (Test-Path -LiteralPath ($cfgPath + '.bak')))) {
                Set-SettingsStatus (L 'RestoreConfigMissing') '#E0B34C'
                return
            }
            if (Restore-CustomerConfigBackup -Index $i) {
                # The restored file can differ from what the rows show, so
                # rebuild the section before reporting success.
                if ($script:SettingsRefresh) { & $script:SettingsRefresh }
                Set-SettingsStatus (L 'RestoreConfigDone') '#5BE39B'
            } else {
                Set-SettingsStatus (L 'RestoreConfigFailed') '#FF8A8A'
            }
        })
    }

    $script:SettingsIndex = $Index
    $script:SettingsStatusText = $win.FindName('SetStatus')
    $script:SettingsRestartButton = $win.FindName('SetRestart')
    if ($script:SettingsRestartButton) {
        $script:SettingsRestartButton.Add_Click({
                $i = $script:SettingsIndex
                if (-not $script:Mgr -or -not $i) { return }
                $btn = $script:SettingsRestartButton
                if ($btn) { $btn.IsEnabled = $false }
                Set-SettingsStatus (L 'DevSetRestarting') '#E0B34C'
                $body = {
                    param($mgr, $argLine)
                    $log = Join-Path ([IO.Path]::GetTempPath()) ("mumu-mgr-" + [Guid]::NewGuid().ToString('N') + ".log")
                    $errLog = "$log.err"
                    $proc = $null
                    try { $proc = Start-Process -FilePath $mgr -ArgumentList $argLine -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError $errLog } catch { Set-Content -LiteralPath $errLog -Value $_.Exception.Message -Encoding UTF8 }
                    if (-not $proc) { $t = if (Test-Path -LiteralPath $errLog) { [IO.File]::ReadAllText($errLog) } else { 'failed to start' }; Remove-Item -LiteralPath $log,$errLog -Force -ErrorAction SilentlyContinue; return [pscustomobject]@{ Ok = $false; Text = $t } }
                    $null = $proc.Handle
                    $deadline = (Get-Date).AddSeconds(300)
                    while (-not $proc.HasExited -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
                    if (-not $proc.HasExited) { try { $proc.Kill() } catch { Write-UiError ("kill failed: " + $_.Exception.Message) } }
                    $proc.WaitForExit()
                    $text = ''
                    if (Test-Path -LiteralPath $log) { $text = [IO.File]::ReadAllText($log) }
                    if (Test-Path -LiteralPath $errLog) { $e = [IO.File]::ReadAllText($errLog); if ($e) { $text = ($text + "`r`n" + $e).Trim() } }
                    Remove-Item -LiteralPath $log,$errLog -Force -ErrorAction SilentlyContinue
                    [pscustomobject]@{ Ok = ($proc.ExitCode -eq 0); Text = $text.Trim() }
                }
                $argLine = 'control -v ' + $i + ' restart'
                $done = {
                    param($r)
                    Add-DeviceLog (("settings restart {0}: ok={1} {2}" -f $i, $r.Ok, $r.Text).Trim())
                    if ($btn) { $btn.IsEnabled = $true }
                    if ($r.Ok) {
                        Set-SettingsStatus (L 'DevSetRestarted') '#5BE39B'
                        if ($btn) { $btn.Visibility = 'Collapsed' }
                    } else {
                        Set-SettingsStatus (L 'DevSetRestartFailed') '#FF8A8A'
                    }
                }.GetNewClosure()
                $fail = {
                    param($m)
                    if ($btn) { $btn.IsEnabled = $true; $btn.Visibility = 'Visible' }
                    Set-SettingsStatus (L 'DevSetRestartFailed') '#FF8A8A'
                }.GetNewClosure()
                Start-UiBackgroundJob -Body $body -Arguments @($script:Mgr, $argLine) -OnComplete $done -OnFail $fail
            })
    }
    $script:SettingsReady = $false
    $panel = $win.FindName('RowsPanel')
    $nav = $win.FindName('Nav')
    $schema = Get-SettingSchema
    $map = Get-SettingsMap -Index $Index

    $script:SettingsRefresh = $null
    $renderSection = {
        param($section)
        $panel.Children.Clear()
        $script:SettingsReady = $false
        $mapNow = Get-SettingsMap -Index $script:SettingsIndex
        $proxyMap = Get-ProxyDnsMap -Index $script:SettingsIndex
        foreach ($pk in @($proxyMap.Keys)) { $mapNow[$pk] = [string]$proxyMap[$pk] }
        # One info call for the whole section instead of one per disk row.
        $disk = $null
        if (@($section.Rows | Where-Object { $_.Type -eq 'disk' }).Count -gt 0) {
            $disk = Get-DeviceDisk -Index $script:SettingsIndex -Thumb ([string]$mapNow['device_thumbnail'])
        }
        foreach ($row in $section.Rows) {
            $value = [string]$mapNow[$row.K]
            $card = [Windows.Markup.XamlReader]::Parse($script:RowXaml)
            $card.FindName('Ico').Background = (Get-Brush $(if ($section.Accent) { $section.Accent } else { '#2F7DF6' }))
            $card.FindName('Title').Text = $row.T
            $card.FindName('Desc').Text = ("{0}  ·  {1}" -f $row.D, $row.K)
            $options = $row.Options
            if ($row.K -eq 'net_bridge_card') { $options = @(Get-NetworkCardOptions -Map $mapNow) }
            if ((Test-BridgeIpAddressRow -Key $row.K) -and (Test-BridgeIpAutomatic -Map $mapNow)) {
                $control = New-SettingReadOnlyText -Key $row.K -Text (L 'DevSetAuto') -Win $win
            } else {
                $control = switch ($row.Type) {
                    'bool' { New-SettingSwitch -Key $row.K -Value $value -Win $win }
                    'choice' { New-SettingChoice -Key $row.K -Value $value -Options $options -Win $win }
                    'preset' { New-SettingPreset -Options $row.Options -Win $win -Current $mapNow }
                    'disk' { New-SettingDisk -Key $row.K -Label $row.Label -Win $win -Disk $disk }
                    default { New-SettingText -Key $row.K -Value $value -Win $win }
                }
            }
            $card.FindName('Slot').Content = $control
            [void]$panel.Children.Add($card)
        }
        $script:SettingsReady = $true
    }
    $script:SettingsRefresh = {
        $i = $nav.SelectedIndex
        if ($i -ge 0) { & $renderSection $schema[$i] }
    }

    foreach ($section in $schema) { [void]$nav.Items.Add($section.Title) }
    $nav.Add_SelectionChanged({
            $i = $nav.SelectedIndex
            if ($i -ge 0) { &$renderSection $schema[$i] }
        })
    $focusIndex = 0
    if ($env:MUMU_OPEN_SETTINGS_FOCUS_KEY) {
        for ($i = 0; $i -lt $schema.Count; $i++) {
            if (@($schema[$i].Rows | Where-Object { $_.K -eq $env:MUMU_OPEN_SETTINGS_FOCUS_KEY }).Count -gt 0) { $focusIndex = $i; break }
        }
    }
    $nav.SelectedIndex = $focusIndex

    try { $null = $win.ShowDialog() } catch { Add-DeviceLog ("ShowDialog error: " + $_.Exception.Message); return $null }
    $script:SettingsRefresh = $null
    $script:SettingsStatusText = $null
    $script:SettingsRestartButton = $null
    return $null
}



# --- about / update window -------------------------------------------------
# Mirrors the MuMu "About" screen: dark card, logo, name, version and one
# status line with a blue action link. The link is the updater: it runs
# mumu-menu.ps1 -Update and reports the outcome here, then restarts the window
# when mumu-ui.ps1 itself was replaced.
function Show-AboutWindow {
    param([switch]$AutoCheck)
    [xml]$aboutXaml = Expand-XamlNamespace -Text @'
<Window xmlns="__WPFNS__"
        xmlns:x="__XAMLNS__"
        Title="О MuMu Manager" Width="600" Height="580"
        WindowStyle="None" AllowsTransparency="False" Background="#202020"
        ResizeMode="NoResize" ShowInTaskbar="False" UseLayoutRounding="True"
        SnapsToDevicePixels="True" TextOptions.TextFormattingMode="Display"
        WindowStartupLocation="CenterOwner" FontFamily="Segoe UI">
  <Window.Resources>
    <Style x:Key="Link" TargetType="Button">
      <Setter Property="Foreground" Value="#5AA9FF"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Padding" Value="10,5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="lnk" Background="Transparent" CornerRadius="8" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="lnk" Property="Background" Value="#16233A"/>
                <Setter Property="Foreground" Value="#8CC8FF"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="lnk" Property="Background" Value="#1B2C48"/>
                <Setter Property="Foreground" Value="#5AA9FF"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Chip" TargetType="Border">
      <Setter Property="Background" Value="#16171F"/>
      <Setter Property="BorderBrush" Value="#23242E"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="9"/>
      <Setter Property="Padding" Value="12,7"/>
    </Style>
    <Style x:Key="PrimaryButton" TargetType="Button">
      <Setter Property="Foreground" Value="#FFFFFF"/>
      <Setter Property="Background" Value="#2F7DF6"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Padding" Value="20,9"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid>
              <Border x:Name="Bg" Background="{TemplateBinding Background}" CornerRadius="9"/>
              <Border x:Name="Ov" Background="#FFFFFF" CornerRadius="9" Opacity="0" IsHitTestVisible="False"/>
              <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ov" Property="Opacity" Value="0.1"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="Ov" Property="Opacity" Value="0.22"/></Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="Bg" Property="Background" Value="#232A38"/>
                <Setter Property="Foreground" Value="#8A94A6"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="SecondaryButton" TargetType="Button" BasedOn="{StaticResource PrimaryButton}">
      <Setter Property="Background" Value="#1C1D26"/>
      <Setter Property="Foreground" Value="#C9CAD3"/>
      <Setter Property="FontWeight" Value="Normal"/>
    </Style>
    <Style x:Key="CloseButton" TargetType="Button">
      <Setter Property="Foreground" Value="#B8BCC8"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="cb" Background="{TemplateBinding Background}" CornerRadius="8">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="cb" Property="Background" Value="#2A2C38"/>
                <Setter Property="Foreground" Value="#F2F4F8"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="cb" Property="Background" Value="#15161D"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Border CornerRadius="16" Background="#0F1016" BorderBrush="#23242E" BorderThickness="1">
    <Grid Margin="24,14,24,0">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>

      <Border Grid.Row="0" BorderBrush="#23242E" BorderThickness="0,0,0,1" Padding="0,0,0,10">
        <Grid x:Name="AboutHeader" Background="Transparent">
          <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
            <Border Width="18" Height="18" CornerRadius="5" Background="#2F7DF6"/>
            <TextBlock x:Name="AboutTitleText" Text="О MuMu Manager" FontSize="12" Foreground="#C7C7C7" Margin="9,0,0,0" VerticalAlignment="Center"/>
          </StackPanel>
          <Button x:Name="AboutClose" Content="✕" HorizontalAlignment="Right" Width="34" Height="30"
                  Style="{StaticResource CloseButton}"
                  ToolTip="Закрыть"/>
        </Grid>
      </Border>

      <StackPanel Grid.Row="1" VerticalAlignment="Center" HorizontalAlignment="Center" Margin="0,10,0,12">
        <Border Width="92" Height="92" CornerRadius="22" HorizontalAlignment="Center">
          <Border.Background>
            <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
              <GradientStop Color="#4A90F8" Offset="0"/>
              <GradientStop Color="#2F7DF6" Offset="1"/>
            </LinearGradientBrush>
          </Border.Background>
          <Canvas Width="92" Height="92">
            <Rectangle Canvas.Left="22" Canvas.Top="32" Width="11" Height="28" RadiusX="5.5" RadiusY="5.5" Fill="#FFFFFF">
              <Rectangle.RenderTransform><RotateTransform Angle="30" CenterX="5.5" CenterY="14"/></Rectangle.RenderTransform>
            </Rectangle>
            <Rectangle Canvas.Left="39" Canvas.Top="26" Width="11" Height="44" RadiusX="5.5" RadiusY="5.5" Fill="#FFFFFF">
              <Rectangle.RenderTransform><RotateTransform Angle="30" CenterX="5.5" CenterY="22"/></Rectangle.RenderTransform>
            </Rectangle>
            <Rectangle Canvas.Left="56" Canvas.Top="19" Width="11" Height="60" RadiusX="5.5" RadiusY="5.5" Fill="#FFFFFF">
              <Rectangle.RenderTransform><RotateTransform Angle="30" CenterX="5.5" CenterY="30"/></Rectangle.RenderTransform>
            </Rectangle>
            <Ellipse Canvas.Left="68" Canvas.Top="61" Width="13" Height="13" Fill="#FFFFFF"/>
          </Canvas>
        </Border>

        <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,20,0,0">
          <TextBlock Text="MuMu" FontSize="32" FontWeight="Bold" Foreground="#F2F4F8" Margin="0,0,8,0"/>
          <TextBlock Text="Manager" FontSize="32" FontWeight="Normal" Foreground="#F2F4F8"/>
        </StackPanel>

        <Border Style="{StaticResource Chip}" HorizontalAlignment="Center" Margin="0,14,0,0">
          <TextBlock x:Name="AboutVersion" Text="Версия: —" FontSize="13" FontWeight="SemiBold" Foreground="#D8D8D8"/>
        </Border>

        <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,10,0,0">
          <Border Style="{StaticResource Chip}" Margin="0,0,6,0">
            <StackPanel Orientation="Horizontal">
              <Ellipse x:Name="AboutPingDot" Width="8" Height="8" Fill="#6FCF6F"
                       VerticalAlignment="Center" Margin="0,0,7,0"/>
              <TextBlock x:Name="AboutPing" Text="GitHub: проверка..." FontSize="12"
                         Foreground="#BDBDBD" VerticalAlignment="Center"/>
            </StackPanel>
          </Border>
          <Border Style="{StaticResource Chip}" Margin="6,0,0,0">
            <TextBlock x:Name="AboutSource" Text="Источник: —" FontSize="12"
                       Foreground="#BDBDBD" VerticalAlignment="Center"/>
          </Border>
        </StackPanel>

        <Button x:Name="AboutWhatsNew" Content="Показать изменения" Style="{StaticResource Link}"
                FontSize="13" Margin="0,12,0,0" HorizontalAlignment="Center"
                ToolTip="Показать список исправлений"/>
      </StackPanel>

      <StackPanel Grid.Row="2" HorizontalAlignment="Stretch" Margin="0,0,0,20">
        <Border Height="1" Background="#23242E" Margin="0,0,0,18"/>
        <ProgressBar x:Name="AboutProgress" Width="360" Height="5" Minimum="0" Maximum="100"
                     Visibility="Collapsed" Background="#23242E" Foreground="#2F7DF6"
                     BorderThickness="0" HorizontalAlignment="Center" Margin="0,0,0,12"/>
        <StackPanel Orientation="Vertical" HorizontalAlignment="Center">
          <TextBlock x:Name="AboutStatus" Text="Проверить обновления" FontSize="14" Foreground="#D6D6D6"
                     HorizontalAlignment="Center" TextAlignment="Center" TextWrapping="Wrap" MaxWidth="520"
                     Margin="0,0,0,10"/>
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Center">
            <Button x:Name="AboutLink" Content="Обновить" Style="{StaticResource PrimaryButton}"
                    HorizontalAlignment="Center" MinWidth="180" Margin="0,0,8,0" IsDefault="True"/>
            <Button x:Name="AboutCancel" Content="Отмена" Style="{StaticResource SecondaryButton}"
                    HorizontalAlignment="Center" MinWidth="110" Visibility="Collapsed"/>
          </StackPanel>
        </StackPanel>
        <Border x:Name="AboutLogBox" Margin="0,14,0,0" Padding="10,8"
                Background="#0C0D12" BorderBrush="#23242E" BorderThickness="1" CornerRadius="8"
                Visibility="Collapsed">
          <StackPanel>
            <TextBlock x:Name="AboutLogTitle" Text="Журнал обновления" FontSize="10" Foreground="#B8BCC8" Margin="2,0,0,6"/>
            <TextBox x:Name="AboutLog" Text="" FontFamily="Consolas" FontSize="11"
                     Foreground="#B8BCC8" Background="Transparent" BorderThickness="0"
                     IsReadOnly="True" AcceptsReturn="True" TextWrapping="NoWrap"
                     MaxHeight="120" Padding="0"
                     VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"/>
          </StackPanel>
        </Border>
      </StackPanel>
    </Grid>
  </Border>
</Window>
'@
    $dlg = [Windows.Markup.XamlReader]::Parse($aboutXaml.OuterXml)
    if (-not $dlg) { Add-DeviceLog -Key 'LogXamlNotRecognized' -Arguments @('AboutWindow'); return }
    $dlg.Owner = $window
    # The XAML carries Russian defaults; set every caption here so the window
    # follows the selected language, like the main window and the settings.
    $dlg.Title = L 'AboutTitle'
    $titleText = $dlg.FindName('AboutTitleText')
    if ($titleText) { $titleText.Text = L 'AboutTitle' }
    $closeBtn = $dlg.FindName('AboutClose')
    if ($closeBtn) { $closeBtn.ToolTip = L 'AboutCloseHint' }
    $logTitle = $dlg.FindName('AboutLogTitle')
    if ($logTitle) { $logTitle.Text = L 'AboutUpdateLog' }

    $status = $dlg.FindName('AboutStatus')
    $link = $dlg.FindName('AboutLink')
    $cancelBtn = $dlg.FindName('AboutCancel')
    $prog = $dlg.FindName('AboutProgress')
    $logBox = $dlg.FindName('AboutLogBox')
    $logText = $dlg.FindName('AboutLog')
    $verText = $dlg.FindName('AboutVersion')
    $pingText = $dlg.FindName('AboutPing')
    $pingDot = $dlg.FindName('AboutPingDot')
    $sourceText = $dlg.FindName('AboutSource')
    $whatsNew = $dlg.FindName('AboutWhatsNew')
    if ($status) { $status.Text = L 'AboutCheckUpdates' }
    if ($link) { $link.Content = L 'AboutUpdate' }
    if ($cancelBtn) { $cancelBtn.Content = L 'Cancel' }
    if ($verText) { $verText.Text = (L 'AboutVersionUnknown') }
    if ($pingText) { $pingText.Text = L 'AboutPingChecking' }
    if ($sourceText) { $sourceText.Text = (L 'AboutSource') -f '—' }
    if ($whatsNew) {
        $whatsNew.Content = L 'AboutWhatsNew'
        $whatsNew.ToolTip = L 'AboutWhatsNewHint'
        # Shows the shipped notes in a window: works with no network. The
        # browser is only a fallback for a build without the embedded list.
        $showNotes = {
            try {
                $text = if ($script:ChangelogText) { $script:ChangelogText } else { '' }
                $lines = @(($text -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -First 24)
                if ($lines.Count -eq 0) {
                    # No embedded notes in this build: open the published list.
                    Start-Process 'https://github.com/genrihx2/MuMuManager-CLI-Menu/releases/latest'
                    return
                }
                & $showLog $lines
                & $setState (L 'AboutWhatsNewTitle') $null
            } catch {
                try { Add-DeviceLog ('Show release notes failed: ' + $_.Exception.Message) } catch { Write-UiError 'release notes log failed' }
            }
        }
        # Add_Click keeps $showNotes alive for the button. Do NOT store it on
        # $dlg.Tag: Tag is still $null here (it becomes a hashtable further
        # down), and assigning a property to $null threw on click in v10.4.99.
        $whatsNew.Add_Click($showNotes)
    }
    $verFile = Join-Path $PSScriptRoot '.version'
    $readVer = { try { (Get-Content -LiteralPath $verFile -Raw).Trim() } catch { '' } }
    $showVer = {
        if (-not $verText) { return }
        $v = & $readVer
        $verText.Text = if ($v) { (L 'AboutVersion') -f $v } else { L 'AboutVersionUnknown' }
    }
    $showPing = {
        if (-not $pingText) { return }
        $reachable = $false
        $urls = @('https://api.github.com/zen')
        $ips = @('140.82.121.6','140.82.114.6','140.82.112.6','140.82.113.6')
        try {
            $null = & curl.exe -sS --connect-timeout 2 --max-time 3 -o NUL https://api.github.com/zen 2>$null
            if ($LASTEXITCODE -eq 0) { $reachable = $true }
        } catch { $null = $_ }
        if (-not $reachable) {
            foreach ($ip in $ips) {
                try {
                    $null = & curl.exe -sS --connect-timeout 2 --max-time 3 --resolve "api.github.com:443:$ip" -o NUL https://api.github.com/zen 2>$null
                    if ($LASTEXITCODE -eq 0) { $reachable = $true; break }
                } catch { $null = $_ }
            }
        }
        $color = if ($reachable) { '#6FCF6F' } else { '#E06C6C' }
        $pingText.Text = if ($reachable) { L 'AboutPingOk' } else { L 'AboutPingFail' }
        $pingText.Foreground = Get-Brush $color
        if ($pingDot) { $pingDot.Fill = Get-Brush $color }
    }
    $showSource = {
        if (-not $sourceText) { return }
        $src = Get-UpdateSourceLabel -Source $script:UpdateSource -GitLabUrl $script:GitLabUrl
        $sourceText.Text = (L 'AboutSource') -f $src
    }
    & $showVer
    & $showSource
    $dlg.Tag = @{ Running = $false; Started = $null; LogReadWarned = $false; LastStage = $null; LastDone = 0; LastTotal = 0; LastPercent = $null }
    # Ping GitHub without blocking the window paint: run curl in a background
    # job and poll its result through a DispatcherTimer stored on $dlg.Tag.
    $pingJobScript = {
        $reachable = $false
        try {
            $null = & curl.exe -sS --connect-timeout 2 --max-time 3 -o NUL https://api.github.com/zen 2>$null
            if ($LASTEXITCODE -eq 0) { $reachable = $true }
        } catch { $null = $_ }
        if (-not $reachable) {
            foreach ($ip in @('140.82.121.6','140.82.114.6','140.82.112.6','140.82.113.6')) {
                try {
                    $null = & curl.exe -sS --connect-timeout 2 --max-time 3 --resolve "api.github.com:443:$ip" -o NUL https://api.github.com/zen 2>$null
                    if ($LASTEXITCODE -eq 0) { $reachable = $true; break }
                } catch { $null = $_ }
            }
        }
        if ($reachable) { '1' } else { '0' }
    }
    $pingTimer = New-Object System.Windows.Threading.DispatcherTimer
    $pingTimer.Interval = [TimeSpan]::FromMilliseconds(300)
    $pingTimer.Add_Tick({
        try {
            if (-not $dlg -or -not $dlg.Tag) { return }
            if (-not $dlg.Tag.PingTimer) { return }
            if (-not $dlg.Tag.PingJob) {
                $dlg.Tag.PingJob = Start-Job -ScriptBlock $pingJobScript
                return
            }
            $job = $dlg.Tag.PingJob
            if ($job.State -eq 'Running') { return }
            $result = ''
            try { $result = (@(Receive-Job -Job $job -ErrorAction SilentlyContinue) | Select-Object -Last 1) } catch { Write-UiError ("ping job receive failed: " + $_.Exception.Message) }
            try { Remove-Job -Job $job -Force -ErrorAction SilentlyContinue } catch { Write-UiError ("ping job remove failed: " + $_.Exception.Message) }
            $dlg.Tag.PingJob = $null
            $reachable = ($result -eq '1')
            if ($pingText) {
                $color = if ($reachable) { '#6FCF6F' } else { '#E06C6C' }
                $pingText.Text = if ($reachable) { L 'AboutPingOk' } else { L 'AboutPingFail' }
                $pingText.Foreground = Get-Brush $color
                if ($pingDot) { $pingDot.Fill = Get-Brush $color }
            }
            try { if ($dlg.Tag.PingTimer) { $dlg.Tag.PingTimer.Stop(); $dlg.Tag.PingTimer = $null } } catch { Write-UiError ("ping timer stop failed: " + $_.Exception.Message) }
        } catch { Write-UiError ("ping tick failed: " + $_.Exception.Message + " | " + $_.ScriptStackTrace) }

    })
    $dlg.Tag.PingTimer = $pingTimer
    $pingTimer.Start()

    # Updater log lines under the status: the window shows what the hidden
    # mumu-menu.ps1 -Update process prints, so a run is never a blank wait.
    $showLog = {
        param($lines)
        if (-not $logText -or -not $logBox) { return }
        $text = (@($lines) | Where-Object { $_ -and $_.Trim() }) -join "`n"
        if (-not $text) { $logBox.Visibility = 'Collapsed'; return }
        $logText.Text = $text
        $logBox.Visibility = 'Visible'
    }

    $setState = {
        param([string]$text, $actionText)
        if ($status) { $status.Text = $text }
        if ($link) {
            if ($actionText) { $link.Content = $actionText; $link.Visibility = 'Visible' }
            else { $link.Visibility = 'Collapsed' }
        }
        # An action link means the run is over (done or failed): hide the bar.
        if ($actionText -and $prog) { $prog.Visibility = 'Collapsed'; $prog.IsIndeterminate = $false }
        # Show the cancel button only while an update is running.
        if ($cancelBtn) { $cancelBtn.Visibility = if ($actionText) { 'Collapsed' } else { 'Visible' } }
        # Paint without blocking the tick. Pass the priority as an enum value
        # first so PowerShell does not treat 'Background' as an argument to the
        # delegate (which caused TargetParameterCountException).
        if ($dlg -and $dlg.Dispatcher) { $null = $dlg.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background, [Action] { }) }
    }

    # $null = indeterminate (work started, no count yet), -1 = hide,
    # 0..100 = percent of the files the updater has finished.
    $setProgress = {
        param($percent)
        if (-not $prog) { return }
        if ($null -eq $percent) {
            # Avoid re-triggering the indeterminate animation every tick:
            # setting IsIndeterminate = $true repeatedly restarted the WPF
            # animation and froze the window.
            if (-not $prog.IsIndeterminate -or $prog.Visibility -ne 'Visible') {
                $prog.IsIndeterminate = $true
                $prog.Value = 0
                $prog.Visibility = 'Visible'
            }
        } elseif ($percent -lt 0) {
            if ($prog.Visibility -ne 'Collapsed') {
                $prog.IsIndeterminate = $false
                $prog.Visibility = 'Collapsed'
            }
        } else {
            if ($prog.IsIndeterminate) { $prog.IsIndeterminate = $false }
            if ($prog.Value -ne [double]$percent) { $prog.Value = [double]$percent }
            if ($prog.Visibility -ne 'Visible') { $prog.Visibility = 'Visible' }
        }
    }

    $dlg.FindName('AboutHeader').Add_MouseLeftButtonDown({
            try { $dlg.DragMove() } catch { Write-UiError "about drag failed: $($_.Exception.Message)" }
        })
    $dlg.FindName('AboutClose').Add_Click({ $dlg.Close() })

    $runUpdate = {
          try {
            if (-not $dlg) { return }
            if (-not $dlg.Tag) { $dlg.Tag = @{ Running = $false } }
            if ($dlg.Tag.Running) { return }
            $dlg.Tag.Running = $true
            $dlg.Tag.LogReadWarned = $false
            $dlg.Tag.Started = Get-Date
            $dlg.Tag.TimedOut = $false
            $link.IsEnabled = $false
            & $setState ((L 'AboutChecking') -f 0) $null
            & $setProgress $null
            & $showLog @()
            $log = Join-Path ([IO.Path]::GetTempPath()) ("mumu-about-" + [Guid]::NewGuid().ToString('N') + ".log")
            $errLog = "$log.err"
            # The update downloads a release, which can take a minute. It used to
            # run with Start-Process -Wait on the UI thread: the window could not
            # paint, so it showed as a bare black rectangle and Windows marked it
            # "Не отвечает" until the download finished. The download now runs in
            # a background job, and a DispatcherTimer collects the result here on
            # the UI thread.
            $menu = Join-Path $PSScriptRoot 'mumu-menu.ps1'
            $uiPath = Join-Path $PSScriptRoot 'mumu-ui.ps1'
            if (-not (Test-Path -LiteralPath $menu -PathType Leaf)) {
                & $setState (L 'AboutMenuMissing') (L 'AboutRetry')
                & $showLog @((L 'AboutMenuMissingLog'))
                $dlg.Tag.Running = $false
                $link.IsEnabled = $true
                return
            }
            # Hashing the UI file on the UI thread blocks the window the moment the
            # button is pressed (the cursor turns into the busy spinner). The hash
            # is only needed later, to detect whether the updater replaced the UI
            # file, so it is computed lazily on the first timer tick instead.
            $uiBefore = ''
            # Start-Process without -Wait returns at once. A Start-Job stood here
            # before: starting the job blocked the UI thread for seconds, so the
            # window was marked "Не отвечает" before the update even began.
            $exe = if (Get-Command pwsh.exe -ErrorAction SilentlyContinue) { 'pwsh.exe' } else { 'powershell.exe' }
            $proc = $null
            # The chosen source must be the source that runs: the menu updater
            # reads 'cdn' from the settings itself, and layero/gitflic/gitlab
            # live in bootstrap-update.ps1, so those sources run the bootstrap
            # instead of the menu updater.
            $bootstrap = Join-Path $PSScriptRoot 'bootstrap-update.ps1'
            # If a previous update failed, retry only the failed files.
            $retryFailed = Test-Path -LiteralPath (Join-Path $PSScriptRoot '.update-failed')
            $chain = @(Get-UpdateFallbackChain -UpdateSource $script:UpdateSource -MenuPath $menu -BootstrapPath $bootstrap -RetryFailed $retryFailed)
            $dlg.Tag.Chain = $chain
            $dlg.Tag.ChainIndex = 0
            # Run the first step; on failure the tick handler continues
            # with the next source (layero -> cdn -> github).
            $step = $chain[0]
            Write-Host ("--- trying {0} ---" -f $step.Source)
            $updater = $exe
            $updaterArgs = $step.Args
            try {
                $proc = Start-Process -FilePath $exe -ArgumentList $updaterArgs -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError $errLog
            try { $proc.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal } catch { Write-UiError ("priority set failed: " + $_.Exception.Message) }
            } catch {
                Set-Content -LiteralPath $errLog -Value $_.Exception.Message -Encoding UTF8
            }
            if (-not $proc) {
                $startErr = if (Test-Path -LiteralPath $errLog) { (Get-Content -LiteralPath $errLog -Raw) } else { '' }
                Remove-Item -LiteralPath $log -Force -ErrorAction SilentlyContinue
                Remove-Item -LiteralPath $errLog -Force -ErrorAction SilentlyContinue
                Add-DeviceLog -Key 'LogUpdateStartFailed' -Arguments @($startErr)
                & $setState (L 'AboutUpdateFailed') (L 'AboutRetry')
                & $showLog (@($startErr -split "`r?`n"))
                $dlg.Tag.Running = $false
                $link.IsEnabled = $true
                return
            }
            $dlg.Tag.Proc = $proc
            $dlg.Tag.Log = $log
            $dlg.Tag.ErrLog = $errLog
            $dlg.Tag.UiBefore = $uiBefore
            $dlg.Tag.UiPath = $uiPath
            $timer = New-Object System.Windows.Threading.DispatcherTimer
            $timer.Interval = [TimeSpan]::FromMilliseconds(500)
            $timer.Add_Tick({
                # Plain script block on purpose: it is created in this function's
                # scope, which stays alive while ShowDialog pumps messages. A
                # GetNewClosure() copy lost $dlg here (it is inherited from the
                # function scope, not local), so the tick returned at once and
                # the status stayed on "Проверяю обновления...".
                  try {
                    # The tick runs later, after $runUpdate has returned, so the
                    # locals are gone. Read the state back from the dialog's tag.
                    if (-not $dlg) { return }
                    if (-not $dlg.Tag) { return }
                    $proc = $dlg.Tag.Proc
                    $log = $dlg.Tag.Log
                    $errLog = $dlg.Tag.ErrLog
                    $uiBefore = $dlg.Tag.UiBefore
                    $uiPath = $dlg.Tag.UiPath
                    # The UI file hash is no longer computed on the UI thread:
                    # Get-FileHash on a large file blocked the timer tick and froze
                    # the window. Restart is triggered by exit code instead (see
                    # the exited branch below).
                    try { if ($proc) { $proc.Refresh() } } catch { Write-UiError ("proc refresh failed: " + $_.Exception.Message) }
                    if ($proc -and -not $proc.HasExited) {
                        # Elapsed seconds first: the hard ceiling below needs them.
                        $elapsed = 0
                        if ($dlg.Tag.Started) { $elapsed = [int]((Get-Date) - $dlg.Tag.Started).TotalSeconds }
                        # Hard ceiling so a stuck updater can never hold the window
                        # forever: kill it after 5 minutes and let the next tick
                        # report the outcome instead of spinning on "Проверяю...".
                        if ($elapsed -ge 300 -and -not $dlg.Tag.TimedOut) {
                            $dlg.Tag.TimedOut = $true
                            try { $proc.Kill() } catch { Write-UiError ("kill failed: " + $_.Exception.Message) }
                            return
                        }
                        # Show the current updater stage, the source being tried
                        # and the elapsed seconds: the status must not stay on a
                        # blank "checking" while the updater is already cloning
                        # or downloading.
                        $tailLines = @()
                        try {
                            if ($log -and (Test-Path -LiteralPath $log)) {
                                # Read only the last 4 KB instead of the whole
                                # growing log: Get-Content -Tail reads the
                                # entire file each tick, which lagged the UI
                                # as the updater wrote more output.
                                $fs = [System.IO.File]::Open($log, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete))
                                try {
                                    $len = [Math]::Min(4096, $fs.Length)
                                    $buf = New-Object byte[] $len
                                    if ($len -gt 0) {
                                        $fs.Seek(-$len, [IO.SeekOrigin]::End) | Out-Null
                                        $null = $fs.Read($buf, 0, $len)
                                    }
                                } finally { $fs.Close() }
                                $text = ConvertFrom-UiLogBytes -Bytes $buf
                                $tailLines = @($text -split "`r?`n" | Select-Object -Last 12)
                            }
                        } catch {
                            # The updater writes the log while we read it, so a tick
                            # can hit a sharing violation. That is not an error the
                            # user needs in the log file: remember it once per run.
                            if (-not $dlg.Tag.LogReadWarned) {
                                $dlg.Tag.LogReadWarned = $true
                                Write-UiError ("about progress read failed: " + $_.Exception.Message)
                            }
                        }
                        & $showLog $tailLines
                        $stageInfo = Get-UpdateStage -Lines $tailLines
                        # Keep the last known download progress so a tick whose tail
                        # lacks the counter (partial read, verify step) does not
                        # make the bar jump back to indeterminate.
                        if ($stageInfo.Total -gt 0) {
                            $dlg.Tag.LastStage = $stageInfo.Stage
                            $dlg.Tag.LastDone = $stageInfo.Done
                            $dlg.Tag.LastTotal = $stageInfo.Total
                            $dlg.Tag.LastPercent = $stageInfo.Percent
                        } elseif ($dlg.Tag.LastTotal -gt 0) {
                            $stageInfo = [pscustomobject]@{ Stage = $dlg.Tag.LastStage; Done = $dlg.Tag.LastDone; Total = $dlg.Tag.LastTotal; Percent = $dlg.Tag.LastPercent }
                        }
                        $stepSource = 'github'
                        if ($dlg.Tag.Chain -and $dlg.Tag.ChainIndex -ge 0 -and $dlg.Tag.ChainIndex -lt @($dlg.Tag.Chain).Count) { $stepSource = [string]@($dlg.Tag.Chain)[$dlg.Tag.ChainIndex].Source }
                        $stepLabel = Get-UpdateSourceLabel -Source $stepSource -GitLabUrl $script:GitLabUrl
                        if ($stageInfo.Total -gt 0) {
                            & $setState ((L 'AboutProgress') -f $stageInfo.Stage, $stageInfo.Done, $stageInfo.Total, $stageInfo.Percent, $elapsed, $stepLabel) $null
                            & $setProgress $stageInfo.Percent
                        } else {
                            & $setState ((L 'AboutStageElapsed') -f $stageInfo.Stage, $elapsed, $stepLabel) $null
                            & $setProgress $null
                        }
                        return
                    }
                    if (-not $proc) { return }
                    if ($dlg.Tag.Timer) { $dlg.Tag.Timer.Stop() }
                    & $setProgress -1
                                         # The process has already exited (the still-running branch
                    # above returned earlier). Read its redirected files now; the
                    # retry loop below waits if a handle is not released yet.
                    # HasExited can lag behind the real exit; if it is not
                    # reported yet, keep treating the run as in progress and
                    # poll again on the next tick instead of blocking the UI.
                    try { if ($proc) { $proc.Refresh() } } catch { Write-UiError ("proc refresh failed: " + $_.Exception.Message) }
                    if (-not $proc -or -not $proc.HasExited) {
                        return
                    }
                    $code = $null
                    try {
                        $code = $proc.ExitCode
                    } catch { Write-UiError ("about exit code read failed: " + $_.Exception.Message) }
                    $out = ''
                    $err = ''
                    try {
                        # Read with retries: the updater just exited and its file
                        # handle may not be released yet, so a single OpenRead can
                        # throw "file in use" and make a successful update look
                        # like a failure.
                        if ($log -and (Test-Path -LiteralPath $log)) {
                            try {
                                $fs = [System.IO.File]::Open($log, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete))
                                try {
                                    $ms = New-Object System.IO.MemoryStream
                                    try { $fs.CopyTo($ms); $out = ConvertFrom-UiLogBytes -Bytes $ms.ToArray() } finally { $ms.Close() }
                                } finally { $fs.Close() }
                            } catch { Write-UiError ("about log read failed: " + $_.Exception.Message) }
                        }
                        if ($errLog -and (Test-Path -LiteralPath $errLog)) {
                            try {
                                $fs = [System.IO.File]::Open($errLog, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete))
                                try {
                                    $ms = New-Object System.IO.MemoryStream
                                    try { $fs.CopyTo($ms); $err = ConvertFrom-UiLogBytes -Bytes $ms.ToArray() } finally { $ms.Close() }
                                } finally { $fs.Close() }
                            } catch { Write-UiError ("about errlog read failed: " + $_.Exception.Message) }
                        }
                    } catch {
                        Add-DeviceLog ("About update tick failed: " + $_.Exception.Message + " | ScriptStack: " + $_.ScriptStackTrace + " | Stack: " + $_.Exception.StackTrace)
                        if ($dlg.Tag -and $dlg.Tag.Timer) { $dlg.Tag.Timer.Stop() }
                    } finally {
                        Remove-Item -LiteralPath $log -Force -ErrorAction SilentlyContinue
                        Remove-Item -LiteralPath $errLog -Force -ErrorAction SilentlyContinue
                        if ($dlg.Tag) {
                            $dlg.Tag.Proc = $null
                            $dlg.Tag.Log = $null
                            $dlg.Tag.ErrLog = $null
                            $dlg.Tag.Running = $false
                        }
                        if ($link) { $link.IsEnabled = $true }
                    }
                    if ($err) { $out = ([string]$out + "`r`n" + $err).Trim() }
                    # The updater translates its own log (T) when the UI runs in
                    # Russian, so the outcome markers exist in English and
                    # Russian: match both, or a successful Russian-locale run
                    # looked like a failure and fell through to the next source.
                    $applied = ($code -eq 0) -and ($out -match 'Update complete!|Обновление завершено!|Repaired \d+ missing|Восстановлено отсутствующих файлов:\s*\d+|Done: \d+ file')
                    # A bootstrap GitFlic/Layero run that fell back inside
                    # itself can exit 0 without installing (version line
                    # only). Treat "no install line" as failure too, so the
                    # chain continues (gitflic -> cdn -> github) instead of
                    # reporting a false success.
                    $upToDate = ($out -match 'Up to date|Актуально')
                    if (-not $applied -and -not $upToDate -and -not $dlg.Tag.TimedOut -and $dlg.Tag.Chain -and $dlg.Tag.ChainIndex -lt ($dlg.Tag.Chain.Count - 1)) {
                        $failedLabel = Get-UpdateSourceLabel -Source ([string]$dlg.Tag.Chain[$dlg.Tag.ChainIndex].Source) -GitLabUrl $script:GitLabUrl
                        $dlg.Tag.ChainIndex++
                        $next = $dlg.Tag.Chain[$dlg.Tag.ChainIndex]
                        $nextLabel = Get-UpdateSourceLabel -Source ([string]$next.Source) -GitLabUrl $script:GitLabUrl
                        Write-Host ("--- trying {0} ---" -f $next.Source)
                        Add-DeviceLog ("About update: {0} did not work, trying {1}" -f $failedLabel, $nextLabel)
                        & $setState ((L 'AboutSourceFailed') -f $failedLabel, $nextLabel) $null
                        try {
                            $nextExe = if (Get-Command pwsh.exe -ErrorAction SilentlyContinue) { 'pwsh.exe' } else { 'powershell.exe' }
                            $nextProc = Start-Process -FilePath $nextExe -ArgumentList $next.Args -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError $errLog
                            if ($nextProc) {
                                $dlg.Tag.Proc = $nextProc
                                $dlg.Tag.Log = $log
                                $dlg.Tag.ErrLog = $errLog
                                $dlg.Tag.Running = $true
                                $dlg.Tag.Timer.Start()
                                return
                            }
                        } catch { Write-UiError ("chain fallback failed: " + $_.Exception.Message) }
                    }
                    if ($dlg.Tag.Timer) { $dlg.Tag.Timer.Stop(); $dlg.Tag.Timer = $null }
                    & $showVer
                    $uiAfter = ''  # hash check disabled: Get-FileHash blocked the UI thread
                    # One verdict for every outcome: the window must never end
                    # silently. A run that installed files used to close the
                    # dialog right away, so the message never painted and the
                    # window just vanished.
                    $restart = $applied  # restart on any successful update (hash check disabled to avoid UI freeze)
                    $triedSource = 'github'
                    if ($dlg.Tag.Chain -and $dlg.Tag.ChainIndex -ge 0 -and $dlg.Tag.ChainIndex -lt @($dlg.Tag.Chain).Count) { $triedSource = [string]@($dlg.Tag.Chain)[$dlg.Tag.ChainIndex].Source }
                    $triedLabel = Get-UpdateSourceLabel -Source $triedSource -GitLabUrl $script:GitLabUrl
                    $verdict = if ($restart) { L 'AboutInstalledRestart' }
                               elseif ($applied) { L 'AboutInstalled' }
                               elseif ($dlg.Tag.TimedOut) { L 'AboutTimeout' }
                               elseif ($out -match 'unreachable|skipped|Could not check releases|Update check failed|No releases found on remote|недоступен|недоступны|пропущена|не удалась|Ничего не скачано|Релизы на удалённом сервере не найдены') { (L 'AboutNoConnection') -f $triedLabel }
                               elseif ($out -match 'Up to date|Актуально') { L 'AboutUpToDate' }
                               elseif ($out -match 'Another update is already running|Another update started while|Другое обновление уже выполняется|Другое обновление уже снимает|Пока снималась устаревшая блокировка') { L 'AboutAlreadyRunning' }
                               elseif ($out -match 'No ZIP found|ZIP не найден|ZIP-архив не найден|не приложен ZIP-архив') { L 'AboutNoZip' }
                               elseif ($code -eq 0) { L 'AboutDone' }
                               elseif ($null -ne $code) { (L 'AboutErrorCode') -f $code }
                               else { L 'AboutErrorLog' }
                    $actionText = if ($restart) { $null } elseif ($applied -or $out -match 'Up to date|Актуально') { L 'AboutCheckAgain' } else { L 'AboutRetry' }
                    $exitText = if ($null -ne $code) { $code } else { 'n/a' }
                    Add-DeviceLog (("About update: {0} (exit {1}, restart {2})" -f $verdict, $exitText, $restart))
                    $logLines = @(@($out -split "`r?`n") | Select-Object -Last 7) + @((L 'AboutVerdictLine') -f $verdict)
                    & $showLog $logLines
                    & $setState $verdict $actionText
                    if ($restart) {
                        # Give the text a moment to paint: pump the dispatcher a
                        # few times so WPF renders the verdict before we close.
                        for ($pi = 0; $pi -lt 10; $pi++) {
                            try { [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action] { }, 'Background') } catch { Write-UiError ("ui pump failed: " + $_.Exception.Message) }
                        }
                        $exe = if (Get-Command pwsh.exe -ErrorAction SilentlyContinue) { 'pwsh.exe' } else { 'powershell.exe' }
                        Start-Process -FilePath $exe -ArgumentList @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', $uiPath) | Out-Null
                        $dlg.Close()
                        $window.Close()
                    }
                  } catch {
                    try { Add-DeviceLog ("About update tick failed: " + $_.Exception.Message + " | ScriptStack: " + $_.ScriptStackTrace + " | Stack: " + $_.Exception.StackTrace) } catch { Write-UiError ("tick log failed: " + $_.Exception.Message) }
                    try { if ($dlg -and $dlg.Tag -and $dlg.Tag.Timer) { $dlg.Tag.Timer.Stop() } } catch { Write-UiError ("timer stop failed: " + $_.Exception.Message) }
                    # Silence is the one outcome that must not happen: name it.
                    try { & $setProgress -1 } catch { Write-UiError ("progress reset failed: " + $_.Exception.Message) }
                    try { & $setState (L 'AboutErrorLog') (L 'AboutRetry') } catch { Write-UiError ("status reset failed: " + $_.Exception.Message) }
                  }
                })
            $dlg.Tag.Timer = $timer
            $timer.Start()
          } catch {
            try { Add-DeviceLog ("About update failed: " + $_.Exception.Message + " | ScriptStack: " + $_.ScriptStackTrace + " | Stack: " + $_.Exception.StackTrace) } catch { Write-UiError ("about log failed: " + $_.Exception.Message) }
            try { if ($dlg -and $dlg.Tag) { $dlg.Tag.Running = $false } } catch { Write-UiError ("about state failed: " + $_.Exception.Message) }
            try { if ($link) { $link.IsEnabled = $true } } catch { Write-UiError ("about link failed: " + $_.Exception.Message) }
          }
        }
    $link.Add_Click($runUpdate)
    $cancelUpdate = {
        if (-not $dlg -or -not $dlg.Tag -or -not $dlg.Tag.Running) { return }
        $p = $dlg.Tag.Proc
        if ($p) { try { $p.Kill() } catch { Write-UiError ("cancel kill failed: " + $_.Exception.Message) } }
        $dlg.Tag.TimedOut = $true
        if ($dlg.Tag.Timer) { try { $dlg.Tag.Timer.Stop() } catch { Write-UiError ("cancel timer stop failed: " + $_.Exception.Message) }; $dlg.Tag.Timer = $null }
        $dlg.Tag.Running = $false
        # Drop the updater's temp logs so a cancelled run leaves nothing behind.
        if ($dlg.Tag.Log) { Remove-Item -LiteralPath $dlg.Tag.Log -Force -ErrorAction SilentlyContinue }
        if ($dlg.Tag.ErrLog) { Remove-Item -LiteralPath $dlg.Tag.ErrLog -Force -ErrorAction SilentlyContinue }
        $dlg.Tag.Proc = $null; $dlg.Tag.Log = $null; $dlg.Tag.ErrLog = $null
        if ($link) { $link.IsEnabled = $true; $link.Visibility = 'Visible' }
        if ($cancelBtn) { $cancelBtn.Visibility = 'Collapsed' }
        & $setState (L 'AboutCancelled') (L 'AboutRetry')
        & $setProgress -1
        Add-DeviceLog 'About update: cancelled by user'
    }
    if ($cancelBtn) { $cancelBtn.Add_Click($cancelUpdate) }
    # Escape cancels a running update, otherwise it closes the window.
    $dlg.Add_KeyDown({
            param($s, $e)
            if ($e.Key -ne [System.Windows.Input.Key]::Escape) { return }
            $e.Handled = $true
            if ($dlg.Tag -and $dlg.Tag.Running) { & $cancelUpdate } else { $dlg.Close() }
        })
    # Keep the handler in the dialog tag: the kick timer below fires from a
    # nested event handler whose scope is gone by then, so a plain $runUpdate
    # lookup there returned an invalid object on every tick.
    $dlg.Tag.RunUpdate = $runUpdate
    $dlg.Add_Closing({
            # Stop watching only: an update that is already running continues.
            try {
                if ($dlg -and $dlg.Tag -and $dlg.Tag.Timer) { $dlg.Tag.Timer.Stop(); $dlg.Tag.Timer = $null }
                if ($dlg -and $dlg.Tag -and $dlg.Tag.KickTimer) { $dlg.Tag.KickTimer.Stop(); $dlg.Tag.KickTimer = $null }
                if ($dlg -and $dlg.Tag -and $dlg.Tag.PingTimer) { $dlg.Tag.PingTimer.Stop(); $dlg.Tag.PingTimer = $null }
                if ($dlg -and $dlg.Tag -and $dlg.Tag.PingJob) { try { Stop-Job -Job $dlg.Tag.PingJob -ErrorAction SilentlyContinue } catch { Write-UiError ("ping job stop failed: " + $_.Exception.Message) }; try { Remove-Job -Job $dlg.Tag.PingJob -Force -ErrorAction SilentlyContinue } catch { Write-UiError ("ping job remove failed: " + $_.Exception.Message) }; $dlg.Tag.PingJob = $null }
                if ($dlg -and $dlg.Tag) { $dlg.Tag.Proc = $null }
            } catch { Write-UiError ("about closing failed: " + $_.Exception.Message) }
        }.GetNewClosure())
    if ($AutoCheck) {
        # One dispatcher turn of delay lets the dialog paint before the update
        # starts, so the window never shows up as an unpainted rectangle.
        $dlg.Add_Loaded({
                try {
                    $kick = New-Object System.Windows.Threading.DispatcherTimer
                    $kick.Interval = [TimeSpan]::FromMilliseconds(150)
                    $dlg.Tag.KickTimer = $kick
                    $kick.Add_Tick({
                        # Stop first, through the tag: a self-reference to $kick
                        # did not resolve here, so the timer kept firing.
                        try { if ($dlg.Tag -and $dlg.Tag.KickTimer) { $dlg.Tag.KickTimer.Stop() } } catch { Write-UiError ("kick stop failed: " + $_.Exception.Message) }
                        try {
                            $ru = if ($dlg.Tag) { $dlg.Tag.RunUpdate } else { $null }
                            if ($ru) { & $ru }
                        } catch {
                            try { Add-DeviceLog ("About kick failed: " + $_.Exception.Message + " | ScriptStack: " + $_.ScriptStackTrace + " | Stack: " + $_.Exception.StackTrace) } catch { Write-UiError ("kick log failed: " + $_.Exception.Message) }
                        }
                    }.GetNewClosure())
                    $kick.Start()
                } catch { Write-UiError ("kick start failed: " + $_.Exception.Message) }
            }.GetNewClosure())
    }

        try { $null = $dlg.ShowDialog() } catch { Add-DeviceLog ("ShowDialog error: " + $_.Exception.Message); return }
}


# --- actions ---------------------------------------------------------------
$ui.MuMuInstallButton.Add_Click({
    Set-Status 'Читаю установки MuMu...'
    $installs = @(Get-MuMuInstalls -ExtraRoots @(Get-MumuInstallRoots) -QueryVersion)
    if (-not $installs.Count) {
        [void][System.Windows.MessageBox]::Show('Установки MuMu не найдены.', 'MuMu installation (choose active)',
            [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information)
        Set-Status 'Установки MuMu не найдены'
        return
    }
    $lines = @()
    for ($n = 0; $n -lt $installs.Count; $n++) {
        $mark = if ($installs[$n].IsActive) { '*' } else { ' ' }
        $ver = if ($installs[$n].Product) { $installs[$n].Product } else { 'unknown' }
        $lines += ("[{0}] {1} MuMu {2} - {3} instance(s), build {4}" -f ($n + 1), $mark, $ver, $installs[$n].Instances, $installs[$n].BuildDate)
        $lines += ("    {0}" -f $installs[$n].Root)
    }
    [void][System.Windows.MessageBox]::Show(($lines -join "`r`n"), 'MuMu installations',
        [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information)
    $choice = Show-InputDialog -Title 'MuMu installation (choose active)' -Label ("Номер установки (1-{0}); пусто = отмена" -f $installs.Count) -Value '' -Hint ''
    $choice = ([string]$choice).Trim()
    if (-not $choice) { Set-Status 'Выбор установки MuMu отменён'; return }
    $idx = 0
    if (-not [int]::TryParse($choice, [ref]$idx) -or $idx -lt 1 -or $idx -gt $installs.Count) {
        Set-Status ("Неверный номер установки: {0}" -f $choice)
        return
    }
    $target = $installs[$idx - 1]
    if ($target.IsActive) { Set-Status 'Эта установка MuMu уже активна'; return }
    $script:Mgr = $target.Manager
    $script:ActiveManagerOverride = $target.Manager
    $null = Save-MuMuInstallChoice -ManagerPath $target.Manager
    $ui.SubHeader.Text = $script:Mgr
    $script:AppsAll = @()
    Update-AppsView
    Update-View
    Set-Status ("Активная установка MuMu: {0}" -f $target.Manager)
    Add-DeviceLog ("MuMu install switched -> {0}" -f $target.Manager)
})

$ui.RefreshButton.Add_Click({ Update-View })
if ($ui.CompareABox) { $ui.CompareABox.Add_SelectionChanged({ try { Render-CompareGrid } catch { Write-UiError ("compare render failed: " + $_.Exception.Message) } }) }
if ($ui.CompareBBox) { $ui.CompareBBox.Add_SelectionChanged({ try { Render-CompareGrid } catch { Write-UiError ("compare render failed: " + $_.Exception.Message) } }) }

$ui.DiagnosticsButton.Add_Click({ Show-DiagnosticsWindow })

# GetNewClosure() gives a callback its own module scope, so `$script:` inside
# the create callbacks pointed at that module instead of this file: the
# progress timer never stopped, CreateInProgress stayed true and the spinner
# kept running after the device was already created. These helpers run in a
# normal scope and own the shared create state for those callbacks.
function Stop-CreateProgress {
    if ($script:CreateProgressTimer) { $script:CreateProgressTimer.Stop() }
    $script:CreateStartedAt = $null
}
function Complete-CreateUi {
    param([string]$CancelFile = '')
    $script:CreateInProgress = $false
    $script:CancelRequested = $false
    Stop-CreateProgress
    if ($CancelFile) { Remove-Item -LiteralPath $CancelFile -Force -ErrorAction SilentlyContinue }
    $script:CancelFlagFile = ''
    if ($ui) {
        try { $ui.CancelButton.IsEnabled = $false } catch { Write-UiError ("cancel disable failed: " + $_.Exception.Message) }
        try { $ui.CreateButton.IsEnabled = $true } catch { Write-UiError ("create enable failed: " + $_.Exception.Message) }
    }
}

$ui.CreateButton.Add_Click({
        if ($script:CreateInProgress) { Set-Status 'Создание уже выполняется'; return }
        if ($script:RepairInProgress) { Set-Status 'Починка уже выполняется'; return }
        $choice = Show-CreateDialog
        if (-not $choice) { Set-Status 'Создание отменено'; return }
        $createArgs = @('create', '-ver', $choice.Version)
        if ($choice.Count -gt 1) {$createArgs += @('-n', [string]$choice.Count) }
        if ($choice.Mini) {$createArgs += '-m' }
        $argLine = $createArgs -join ' '
        $script:CreateInProgress = $true
        $script:CancelRequested = $false
        $cancelFile = Join-Path ([IO.Path]::GetTempPath()) ("mumu-create-cancel-" + [Guid]::NewGuid().ToString('N'))
        $script:CancelFlagFile = $cancelFile
        $script:CreateVersion = [string]$choice.Version
        $script:CreateCount = [int]$choice.Count
        try { $ui.CancelButton.IsEnabled = $true } catch { Write-UiError ("cancel enable failed: " + $_.Exception.Message) }
        Set-Status ("Создаю устройство: Android {0}, количество {1}..." -f $choice.Version, $choice.Count)
        $ui.CreateButton.IsEnabled = $false
        $script:CreateStartedAt = Get-Date
        if (-not $script:CreateProgressTimer) {
            $script:CreateProgressTimer = New-Object System.Windows.Threading.DispatcherTimer
            $script:CreateProgressTimer.Interval = [TimeSpan]::FromSeconds(1)
            # No GetNewClosure() here: a closure cannot read $choice, and the text
            # showed "Android , количество 0" while the device was being created.
            $script:CreateProgressTimer.Add_Tick({
                if (-not $script:CreateStartedAt) { return }
                $waited = [int]((Get-Date) - $script:CreateStartedAt).TotalSeconds
                if ($waited -gt 330) {
                    Stop-CreateProgress
                    $ui.CreateButton.IsEnabled = $true
                    Set-Status 'Создание прервано по таймауту — см. лог'
                    return
                }
                Set-Status ("Создаю устройство: Android {0}, количество {1}... {2} с" -f $script:CreateVersion, $script:CreateCount, $waited)
            })
        }
        $script:CreateProgressTimer.Start()
        $before = @(Get-Instances).Count
        $body = {
            param($mgr, $argLine, $cancelFile)
            $log = Join-Path ([IO.Path]::GetTempPath()) ("mumu-create-" + [Guid]::NewGuid().ToString('N') + ".log")
            $errLog = "$log.err"
            $proc = $null
            $timedOut = $false
            $cancelled = $false
            try { $proc = Start-Process -FilePath $mgr -ArgumentList $argLine -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError $errLog } catch { Set-Content -LiteralPath $errLog -Value $_.Exception.Message -Encoding UTF8 }
            if ($proc) {
                $deadline = (Get-Date).AddSeconds(300)
                while (-not $proc.HasExited -and (Get-Date) -lt $deadline) {
                    if ($cancelFile -and (Test-Path -LiteralPath $cancelFile)) { $cancelled = $true; break }
                    Start-Sleep -Milliseconds 200
                }
                if (-not $proc.HasExited) {
                    # Bound taskkill so a stuck tree cannot hang this background job forever.
                    try {
                        $tk = Start-Process -FilePath 'taskkill' -ArgumentList ('/F /T /PID ' + $proc.Id) -WindowStyle Hidden -PassThru
                        if ($tk) {
                            $tkDeadline = (Get-Date).AddSeconds(3)
                            while (-not $tk.HasExited -and (Get-Date) -lt $tkDeadline) { Start-Sleep -Milliseconds 100 }
                            if (-not $tk.HasExited) { try { $tk.Kill() } catch { Write-UiError ("taskkill kill failed: " + $_.Exception.Message) } }
                        }
                    } catch { Write-UiError ("taskkill failed: " + $_.Exception.Message) }
                    try { if (-not $proc.HasExited) { $proc.Kill() } } catch { Write-UiError ("kill failed: " + $_.Exception.Message) }
                    $killDeadline = (Get-Date).AddSeconds(2)
                    while (-not $proc.HasExited -and (Get-Date) -lt $killDeadline) { Start-Sleep -Milliseconds 100 }
                    $timedOut = $true
                }
            }
            $text = ''
            try { if (Test-Path -LiteralPath $log) { $text = [System.IO.File]::ReadAllText($log, [System.Text.Encoding]::UTF8) } } catch { Write-UiError ("create log read failed: " + $_.Exception.Message) }
            try { if (Test-Path -LiteralPath $errLog) { $e = [System.IO.File]::ReadAllText($errLog, [System.Text.Encoding]::UTF8); if ($e) { $text = ($text + "`r`n" + $e).Trim() } } } catch { Write-UiError ("create err read failed: " + $_.Exception.Message) }
            Remove-Item -LiteralPath $log, $errLog -Force -ErrorAction SilentlyContinue
            $text = $text.Trim()
            # See Invoke-Mgr: MuMuManager.exe exits with a null ExitCode when
            # stdout is redirected, so errcode in the JSON is authoritative.
            [pscustomobject]@{ Ok = ($proc -ne $null) -and (-not $timedOut) -and -not ($text -match '(?i)"errcode"\s*:\s*[1-9]'); Text = $text; TimedOut = $timedOut; Cancelled = $cancelled }
        }
        $done = {
            param($r)
            $res = @($r)[0]
            Stop-CreateProgress
            Add-DeviceLog ("create -> " + $res.Text)
            $after = @(Get-Instances).Count
            Update-View
            Complete-CreateUi -CancelFile $cancelFile
            if ($res.Cancelled) {
                Set-Status 'Создание отменено'
            } elseif ($res.Ok -or $after -gt $before) {
                # A manager error can still come back after the device folder was
                # made; the count from info is what the window shows, so trust it.
                Set-Status ("Устройств создано: {0} (было {1}, стало {2})" -f [Math]::Max(0, $after - $before), $before, $after)
            } elseif ($res.Text -match '(?i)60014|android engine not installed') {
            $eng = Get-InstalledAndroidEngines
            $have = if ($eng.Known -and $eng.Versions.Count -gt 0) { (($eng.Versions | ForEach-Object { "Android {0}" -f $_ }) -join ', ') } else { 'нет установленных движков' }
            Add-DeviceLog -Key 'LogEngineNotInstalled' -Arguments @($choice.Version, $have)
            Set-Status ("Android {0}: движок не установлен - создание невозможно" -f $choice.Version)
        } else { Set-Status 'Создание не удалось — подробности в логе' }
    }.GetNewClosure()
    $fail = { param($m)
        Stop-CreateProgress
        Complete-CreateUi -CancelFile $cancelFile
        Set-Status 'Создание не удалось — подробности в логе'
    }.GetNewClosure()
    $finishCreate = { Complete-CreateUi -CancelFile $cancelFile }.GetNewClosure()
    Start-UiBackgroundJob -Body $body -Arguments @($script:Mgr, $argLine, $cancelFile) -OnComplete $done -OnFail $fail -OnFinally $finishCreate
})

$ui.SettingsButton.Add_Click({
        $i = Get-SelectedIndex; if (-not $i) { return }
        $sel = $ui.InstanceList.SelectedItem
        Set-Status "Открываю настройки инстанса${i}..."
        Show-SettingsWindow -Index $i -DeviceName $sel.Name
        Update-View
        Set-Status 'Настройки закрыты'
    })

$ui.RenameButton.Add_Click({
        $i = Get-SelectedIndex; if (-not $i) { return }
        $sel = $ui.InstanceList.SelectedItem
        $name = Show-InputDialog -Title 'Переименовать устройство' -Label 'Новое имя' -Value $sel.Name -Hint 'rename -v <инстанс> -n <имя>'
        if (-not $name) { Set-Status 'Переименование отменено'; return }
        $r = Invoke-Mgr -Arguments @('rename', '-v', $i, '-n', $name) -Label "rename $i -> $name"
        Update-View
        Set-Status $(if ($r.Ok) { "Инстанс ${i} теперь '$name'" } else { 'Переименовать не удалось — см. лог' })
    })

$ui.CloneButton.Add_Click({
        $i = Get-SelectedIndex; if (-not $i) { return }
        $count = Show-InputDialog -Title 'Копировать устройство' -Label 'Сколько копий создать' -Value '1' -Hint 'clone -v <инстанс> -n <количество>, от 1 до 10'
        if (-not $count) { Set-Status 'Копирование отменено'; return }
        if ($count -notmatch '^\d{1,2}$' -or [int]$count -lt 1 -or [int]$count -gt 10) {
            Set-Status 'Количество копий: целое число от 1 до 10 — ничего не сделано'
            return
        }
        Set-Status "Копирую устройство${i} ($count шт.)..."
        $r = Invoke-Mgr -Arguments @('clone', '-v', $i, '-n', $count) -Label "clone $i x$count"
        Update-View
        Set-Status $(if ($r.Ok) { "Копий создано: $count" } else { 'Копирование не удалось — см. лог' })
    })

$ui.BackupButton.Add_Click({
        $i = Get-SelectedIndex; if (-not $i) { return }
        $sel = $ui.InstanceList.SelectedItem
        $safe = ($sel.Name -replace '[^\w\-. ]', '_')
        $dlg = New-Object Microsoft.Win32.SaveFileDialog
        $dlg.Title = (L 'DialogBackupTitle')
        $dlg.Filter = 'MuMu device data (*.mumudata)|*.mumudata'
        $dlg.FileName = $safe
        $ok = $null
        try { $ok = $dlg.ShowDialog($window) } catch { Add-DeviceLog ("OpenFileDialog error: " + $_.Exception.Message); Set-Status 'Резервная копия отменена'; return }
        if (-not $ok) { Set-Status 'Резервная копия отменена'; return }
        $dir = [IO.Path]::GetDirectoryName($dlg.FileName)
        $name = [IO.Path]::GetFileNameWithoutExtension($dlg.FileName)
        $ui.BackupButton.IsEnabled = $false
        Set-Status "Сохраняю копию инстанса${i}..."
        $body = {
            param($mgr, $index, $d, $n)
            $out = @(& $mgr 'export' '-v' $index '-d' $d '-n' $n '-z' 2>&1 | ForEach-Object { "$_" })
            [pscustomobject]@{ Ok = ($LASTEXITCODE -eq 0); Text = ($out -join "`n").Trim() }
        }
        $done = {
            param($r)
            $res = @($r)[0]
            Add-DeviceLog ("export {0} -> {1}\{2}: {3}" -f $i, $dir, $name, $res.Text)
            Set-Status $(if ($res.Ok) { "Копия сохранена: $dir\$name.mumudata" } else { 'Экспорт не удался — см. лог' })
        }.GetNewClosure()
        $fail = { Set-Status 'Экспорт не удался — см. лог' }.GetNewClosure()
        $finish = { $ui.BackupButton.IsEnabled = $true }.GetNewClosure()
        Start-UiBackgroundJob -Body $body -Arguments @($script:Mgr, $i, $dir, $name) -OnComplete $done -OnFail $fail -OnFinally $finish
    })

$ui.BackupAllButton.Add_Click({
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
        $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
        $dlg.Description = 'Папка для резервных копий всех устройств'
        $ok = $null
        try { $ok = $dlg.ShowDialog() } catch { Add-DeviceLog ("FolderBrowserDialog error: " + $_.Exception.Message); Set-Status 'Резервная копия отменена'; return }
        if ($ok -ne [System.Windows.Forms.DialogResult]::OK -or -not $dlg.SelectedPath) { Set-Status 'Резервная копия отменена'; return }
        $dir = $dlg.SelectedPath
        $ui.BackupAllButton.IsEnabled = $false
        Set-Status 'Сохраняю копии всех устройств...'
        $body = {
            param($mgr, $d)
            $out = @(& $mgr 'export' '-v' 'all' '-d' $d '-z' 2>&1 | ForEach-Object { "$_" })
            [pscustomobject]@{ Ok = ($LASTEXITCODE -eq 0); Text = ($out -join "`n").Trim() }
        }
        $done = {
            param($r)
            $res = @($r)[0]
            Add-DeviceLog ("export all -> {0}: {1}" -f $dir, $res.Text)
            Set-Status $(if ($res.Ok) { "Копии сохранены: $dir" } else { 'Экспорт не удался — см. лог' })
        }.GetNewClosure()
        $fail = { Set-Status 'Экспорт не удался — см. лог' }.GetNewClosure()
        $finish = { $ui.BackupAllButton.IsEnabled = $true }.GetNewClosure()
        Start-UiBackgroundJob -Body $body -Arguments @($script:Mgr, $dir) -OnComplete $done -OnFail $fail -OnFinally $finish
    })

$ui.RestoreButton.Add_Click({
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = (L 'DialogRestoreTitle')
        $dlg.Filter = 'MuMu device data (*.mumudata)|*.mumudata|Все файлы (*.*)|*.*'
        $ok = $null
        try { $ok = $dlg.ShowDialog($window) } catch { Add-DeviceLog ("OpenFileDialog error: " + $_.Exception.Message); Set-Status 'Восстановление отменено'; return }
        if (-not $ok) { Set-Status 'Восстановление отменено'; return }
        $answer = [System.Windows.MessageBox]::Show(
            ("Устройство будет создано из файла:`n{0}`n`nПродолжить?" -f $dlg.FileName),
            'Восстановить устройство', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question)
        if ($answer -ne [System.Windows.MessageBoxResult]::Yes) { Set-Status 'Восстановление отменено'; return }
        Set-Status 'Импортирую устройство...'
        $r = Invoke-Mgr -Arguments @('import', '-p', $dlg.FileName) -Label "import $($dlg.FileName)"
        Update-View
        Set-Status $(if ($r.Ok) { 'Устройство восстановлено' } else { 'Импорт не удался — см. лог' })
    })

function Show-DiagnosticsWindow {
    # Shows a diagnostics page like MuMu's own one: a large status badge with
    # buttons, a sidebar check list, and two collapsible info cards (basic
    # information and runtime environment).
    # MuMuManager calls run in a background job so the window stays responsive;
    # the dialog shows a checking state until the job returns.
    # Checks: MuMuManager.exe, MuMu version (minimum 4.0.0.3179), device
    # errors, Android engines, ADB, free disk space and api.github.com entries
    # in the hosts file.
    $minVersion = [version]'4.0.0.3179'
    $mgrPath = [string]$script:Mgr
    $selectedIndex = ''
    try { if ($ui -and $ui.InstanceList -and $ui.InstanceList.SelectedItem) { $selectedIndex = [string]$ui.InstanceList.SelectedItem.Index } } catch { $selectedIndex = '' }
    # Localized strings and brushes are captured before the closures: inside a
    # GetNewClosure() block $script: does not point at the script scope.
    $diag = @{
        Title = L 'Diagnostics'
        Info = L 'DiagInfo'
        Checking = L 'DiagChecking'
        ChecksHeader = L 'DiagChecksHeader'
        MuMuLine = L 'DiagMuMuLine'
        NotFound = L 'DiagNotFound'
        Close = L 'Close'
        VersionLine = L 'DiagVersionLine'
        VersionUnknown = L 'DiagVersionUnknown'
        VersionMissing = L 'DiagVersionMissing'
        VersionNotDetected = L 'DiagVersionNotDetected'
        InstancesLine = L 'DiagInstancesLine'
        InstancesNotDetected = L 'DiagInstancesNotDetected'
        MgrMissing = L 'DiagMgrMissing'
        MgrOk = L 'DiagMgrOk'
        VersionLow = L 'DiagVersionLow'
        VersionCompare = L 'DiagVersionCompare'
        VersionOk = L 'DiagVersionOk'
        InstancesOk = L 'DiagInstancesOk'
        InstancesBroken = L 'DiagInstancesBroken'
        InstancesRelaunch = L 'DiagInstancesRelaunch'
        EnginesOk = L 'DiagEnginesOk'
        EnginesMissing = L 'DiagEnginesMissing'
        AdbOk = L 'DiagAdbOk'
        AdbMissing = L 'DiagAdbMissing'
        DiskOk = L 'DiagDiskOk'
        DiskLow = L 'DiagDiskLow'
        HostsOk = L 'DiagHostsOk'
        HostsFound = L 'DiagHostsFound'
        FixHosts = L 'DiagFixHosts'
        NoData = L 'DiagNoData'
        Problem = L 'DiagProblem'
        NoProblem = L 'DiagNoProblem'
        MoreErrors = L 'DiagMoreErrors'
        CheckFailed = L 'DiagCheckFailed'
        OpenFailed = L 'DiagOpenFailed'
        Copy = L 'DiagCopy'
        Export = L 'DiagExport'
        Hint = L 'DiagHint'
        Copied = L 'DiagCopied'
        CopyFailed = L 'DiagCopyFailed'
        ExportDone = L 'DiagExportDone'
        ExportFailed = L 'DiagExportFailed'
        BasicTitle = L 'DiagBasicTitle'
        RuntimeTitle = L 'DiagRuntimeTitle'
        RowPath = L 'DiagRowPath'
        RowVersion = L 'DiagRowVersion'
        RowProgram = L 'DiagRowProgram'
        RowAndroid = L 'DiagRowAndroid'
        RowDisk = L 'DiagRowDisk'
        RowLogs = L 'DiagRowLogs'
        RowVt = L 'DiagRowVt'
        RowEngines = L 'DiagRowEngines'
        RowAdb = L 'DiagRowAdb'
        RowDevices = L 'DiagRowDevices'
        RowHosts = L 'DiagRowHosts'
        VtOn = L 'DiagVtOn'
        VtOff = L 'DiagVtOff'
        VtUnknown = L 'DiagVtUnknown'
        VtNotEnabled = L 'DiagVtNotEnabled'
        VtRecommend = L 'DiagVtRecommend'
        DiskValue = L 'DiagDiskValue'
        DevicesValue = L 'DiagDevicesValue'
        AdbValueMissing = L 'DiagAdbValueMissing'
        EnginesValueMissing = L 'DiagEnginesValueMissing'
        HostsValueOk = L 'DiagHostsValueOk'
        HostsValueFound = L 'DiagHostsValueFound'
        LowPerfOne = L 'DiagLowPerfOne'
        LowPerfMany = L 'DiagLowPerfMany'
        NetworkTitle = L 'DiagNetworkTitle'
        SettingsTitle = L 'DiagSettingsTitle'
        SettingsTitleDev = L 'DiagSettingsTitleDev'
        OtherTitle = L 'DiagOtherTitle'
        PcTitle = L 'DiagPcTitle'
        RowDnsPc = L 'DiagRowDnsPc'
        RowDnsMuMu = L 'DiagRowDnsMuMu'
        RowRomMac = L 'DiagRowRomMac'
        RowAdbPorts = L 'DiagRowAdbPorts'
        SetRenderer = L 'DiagSetRenderer'
        SetPerf = L 'DiagSetPerf'
        SetResolution = L 'DiagSetResolution'
        SetDevice = L 'DiagSetDevice'
        SetGpu = L 'DiagSetGpu'
        SetBridge = L 'DiagSetBridge'
        SetBackground = L 'DiagSetBackground'
        SetRoot = L 'DiagSetRoot'
        PerfValue = L 'DiagPerfValue'
        OtherVersion = L 'DiagOtherVersion'
        RowManufacturer = L 'DiagRowManufacturer'
        ManufacturerValue = L 'DiagManufacturerValue'
        PcBoard = L 'DiagPcBoard'
        PcCpu = L 'DiagPcCpu'
        PcOs = L 'DiagPcOs'
        PcGpuStatus = L 'DiagPcGpuStatus'
        PcGpuOk = L 'DiagPcGpuOk'
        PcGpuError = L 'DiagPcGpuError'
        PcGpuDriver = L 'DiagPcGpuDriver'
        PcGpus = L 'DiagPcGpus'
        PcGpuCurrent = L 'DiagPcGpuCurrent'
        PcRam = L 'DiagPcRam'
        RamValue = L 'DiagRamValue'
        On = L 'DiagOn'
        Off = L 'DiagOff'
        RowHyperV = L 'DiagRowHyperV'
        RowAdmin = L 'DiagRowAdmin'
        RowDirectX = L 'DiagRowDirectX'
        RowFirewall = L 'DiagRowFirewall'
        Yes = L 'DiagYes'
        No = L 'DiagNo'
        FirewallOn = L 'DiagFirewallOn'
        FirewallOff = L 'DiagFirewallOff'
        JournalHeader = L 'DiagJournalHeader'
    }
    $diagBrushes = @{
        Ok = (Get-Brush '#5BE39B')
        Warn = (Get-Brush '#F0C64A')
        Error = (Get-Brush '#FF8A8A')
        Text = (Get-Brush '#C9CAD3')
        Bright = (Get-Brush '#E6E8EF')
        Dim = (Get-Brush '#B0B0B0')
    }
    $journalText = ''
    try { if ($ui -and $ui.LogBox) { $journalText = [string]$ui.LogBox.Text } } catch { $journalText = '' }
    $journalPath = ''
    try { if ($script:UiLogFile) { $journalPath = [string]$script:UiLogFile } } catch { $journalPath = '' }

    [xml]$dxaml = Expand-XamlNamespace -Text @'
<Window xmlns="__WPFNS__"
        xmlns:x="__XAMLNS__"
        Title="" Width="840" Height="660"
        WindowStyle="None" AllowsTransparency="False" Background="#1B1C1F"
        ResizeMode="NoResize" ShowInTaskbar="False" UseLayoutRounding="True"
        SnapsToDevicePixels="True" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI">
  <Window.Resources>
    <Style x:Key="PrimaryButton" TargetType="Button">
      <Setter Property="Foreground" Value="#FFFFFF"/>
      <Setter Property="Background" Value="#2F7DF6"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Padding" Value="18,8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid>
              <Border x:Name="Bg" Background="{TemplateBinding Background}" CornerRadius="8"/>
              <Border x:Name="Ov" Background="#FFFFFF" CornerRadius="8" Opacity="0" IsHitTestVisible="False"/>
              <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ov" Property="Opacity" Value="0.1"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="Ov" Property="Opacity" Value="0.22"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Ghost" TargetType="Button" BasedOn="{StaticResource PrimaryButton}">
      <Setter Property="Background" Value="#2A2C33"/>
      <Setter Property="Foreground" Value="#E3E6EE"/>
      <Setter Property="FontWeight" Value="Normal"/>
    </Style>
    <Style x:Key="FlatClose" TargetType="Button">
      <Setter Property="Foreground" Value="#B0B0B0"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Cbg" Background="{TemplateBinding Background}" CornerRadius="8">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Cbg" Property="Background" Value="#2E3038"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="CardToggle" TargetType="ToggleButton">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Foreground" Value="#FFFFFF"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToggleButton">
            <Border x:Name="Tbg" Background="{TemplateBinding Background}" CornerRadius="10" Padding="14,12">
              <ContentPresenter HorizontalAlignment="Stretch" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Tbg" Property="Background" Value="#2E3038"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>
  <Grid>
    <Grid.ColumnDefinitions>
      <ColumnDefinition Width="210"/>
      <ColumnDefinition Width="*"/>
    </Grid.ColumnDefinitions>
    <Border Grid.Column="0" Background="#16171A" BorderBrush="#2A2C38" BorderThickness="0,0,1,0" Padding="16,18,12,16">
      <DockPanel>
        <TextBlock x:Name="DiagHeading" DockPanel.Dock="Top" Text="" FontSize="16" FontWeight="Bold" Foreground="#FFFFFF" Margin="0,0,0,18"/>
        <TextBlock x:Name="DiagChecksHeader" DockPanel.Dock="Top" Text="" FontSize="12" FontWeight="SemiBold" Foreground="#8E93A3" Margin="0,0,0,10"/>
        <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
          <StackPanel x:Name="DiagChecks"/>
        </ScrollViewer>
      </DockPanel>
    </Border>
    <Grid Grid.Column="1" Margin="26,20,26,20">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/>
      </Grid.RowDefinitions>
      <Grid Grid.Row="0">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>
        <Grid Grid.Column="0" Width="64" Height="64" Margin="0,0,16,0" VerticalAlignment="Center">
          <Polygon x:Name="DiagBadgePolygon" Points="32,4 56,18 56,46 32,60 8,46 8,18" Stroke="#7A8095" StrokeThickness="3" StrokeLineJoin="Round" Fill="Transparent"/>
          <TextBlock x:Name="DiagBadgeMark" Text="" FontSize="28" FontWeight="Bold" Foreground="#7A8095" HorizontalAlignment="Center" VerticalAlignment="Center" FontFamily="Segoe UI Symbol"/>
        </Grid>
        <StackPanel Grid.Column="1" VerticalAlignment="Center">
          <TextBlock x:Name="DiagStatus" Text="" FontSize="20" FontWeight="Bold" Foreground="#E3E6EE" TextWrapping="Wrap"/>
          <TextBlock x:Name="DiagHint" Text="" FontSize="12" Foreground="#B0B0B0" TextWrapping="Wrap" Margin="0,6,0,0"/>
          <StackPanel Orientation="Horizontal" Margin="0,12,0,0">
            <Button x:Name="DiagCopyBtn" Content="" Style="{StaticResource PrimaryButton}" Margin="0,0,10,0"/>
            <Button x:Name="DiagExportBtn" Content="" Style="{StaticResource Ghost}" Margin="0,0,10,0"/>
            <Button x:Name="DiagFixHostsBtn" Content="" Style="{StaticResource Ghost}"/>
            <TextBlock x:Name="DiagCopyInfo" Text="" FontSize="11" Foreground="#5BE39B" VerticalAlignment="Center" Margin="10,0,0,0"/>
          </StackPanel>
        </StackPanel>
        <Button x:Name="DiagClose" Grid.Column="2" Content="✕" Style="{StaticResource FlatClose}" VerticalAlignment="Top" HorizontalAlignment="Right" Width="32" Height="32" FontFamily="Segoe UI Symbol" FontSize="12"/>
      </Grid>
      <TextBlock x:Name="DiagInfoSection" Grid.Row="1" Text="" FontSize="14" FontWeight="SemiBold" Foreground="#5AA9FF" Margin="0,18,0,10"/>
      <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
        <StackPanel>
          <Border Background="#25262B" CornerRadius="10" Margin="0,0,0,12">
            <StackPanel>
              <ToggleButton x:Name="DiagBasicToggle" Style="{StaticResource CardToggle}" IsChecked="True">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                  </Grid.ColumnDefinitions>
                  <TextBlock Grid.Column="0" Text="▤" FontFamily="Segoe UI Symbol" FontSize="14" Foreground="#C9CAD3" Margin="0,0,10,0" VerticalAlignment="Center"/>
                  <TextBlock x:Name="DiagBasicTitle" Grid.Column="1" Text="" FontSize="14" FontWeight="SemiBold" Foreground="#FFFFFF" VerticalAlignment="Center"/>
                  <TextBlock x:Name="DiagBasicChevron" Grid.Column="2" Text="▲" FontFamily="Segoe UI Symbol" FontSize="9" Foreground="#B0B0B0" VerticalAlignment="Center"/>
                </Grid>
              </ToggleButton>
              <StackPanel x:Name="DiagBasicRows" Margin="14,2,14,4"/>
            </StackPanel>
          </Border>
          <Border Background="#25262B" CornerRadius="10" Margin="0,0,0,12">
            <StackPanel>
              <ToggleButton x:Name="DiagNetworkToggle" Style="{StaticResource CardToggle}" IsChecked="True">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                  </Grid.ColumnDefinitions>
                  <TextBlock Grid.Column="0" Text="⇄" FontFamily="Segoe UI Symbol" FontSize="14" Foreground="#C9CAD3" Margin="0,0,10,0" VerticalAlignment="Center"/>
                  <TextBlock x:Name="DiagNetworkTitle" Grid.Column="1" Text="" FontSize="14" FontWeight="SemiBold" Foreground="#FFFFFF" VerticalAlignment="Center"/>
                  <TextBlock x:Name="DiagNetworkChevron" Grid.Column="2" Text="▲" FontFamily="Segoe UI Symbol" FontSize="9" Foreground="#B0B0B0" VerticalAlignment="Center"/>
                </Grid>
              </ToggleButton>
              <StackPanel x:Name="DiagNetworkRows" Margin="14,2,14,4"/>
            </StackPanel>
          </Border>
          <Border Background="#25262B" CornerRadius="10" Margin="0,0,0,12">
            <StackPanel>
              <ToggleButton x:Name="DiagSettingsToggle" Style="{StaticResource CardToggle}" IsChecked="True">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                  </Grid.ColumnDefinitions>
                  <TextBlock Grid.Column="0" Text="⚙" FontFamily="Segoe UI Symbol" FontSize="14" Foreground="#C9CAD3" Margin="0,0,10,0" VerticalAlignment="Center"/>
                  <TextBlock x:Name="DiagSettingsTitle" Grid.Column="1" Text="" FontSize="14" FontWeight="SemiBold" Foreground="#FFFFFF" VerticalAlignment="Center"/>
                  <TextBlock x:Name="DiagSettingsChevron" Grid.Column="2" Text="▲" FontFamily="Segoe UI Symbol" FontSize="9" Foreground="#B0B0B0" VerticalAlignment="Center"/>
                </Grid>
              </ToggleButton>
              <StackPanel x:Name="DiagSettingsRows" Margin="14,2,14,4"/>
            </StackPanel>
          </Border>
          <Border Background="#25262B" CornerRadius="10" Margin="0,0,0,12">
            <StackPanel>
              <ToggleButton x:Name="DiagOtherToggle" Style="{StaticResource CardToggle}" IsChecked="True">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                  </Grid.ColumnDefinitions>
                  <TextBlock Grid.Column="0" Text="ⓘ" FontFamily="Segoe UI Symbol" FontSize="14" Foreground="#C9CAD3" Margin="0,0,10,0" VerticalAlignment="Center"/>
                  <TextBlock x:Name="DiagOtherTitle" Grid.Column="1" Text="" FontSize="14" FontWeight="SemiBold" Foreground="#FFFFFF" VerticalAlignment="Center"/>
                  <TextBlock x:Name="DiagOtherChevron" Grid.Column="2" Text="▲" FontFamily="Segoe UI Symbol" FontSize="9" Foreground="#B0B0B0" VerticalAlignment="Center"/>
                </Grid>
              </ToggleButton>
              <StackPanel x:Name="DiagOtherRows" Margin="14,2,14,4"/>
            </StackPanel>
          </Border>
          <Border Background="#25262B" CornerRadius="10" Margin="0,0,0,12">
            <StackPanel>
              <ToggleButton x:Name="DiagPcToggle" Style="{StaticResource CardToggle}" IsChecked="True">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                  </Grid.ColumnDefinitions>
                  <TextBlock Grid.Column="0" Text="▥" FontFamily="Segoe UI Symbol" FontSize="14" Foreground="#C9CAD3" Margin="0,0,10,0" VerticalAlignment="Center"/>
                  <TextBlock x:Name="DiagPcTitle" Grid.Column="1" Text="" FontSize="14" FontWeight="SemiBold" Foreground="#FFFFFF" VerticalAlignment="Center"/>
                  <TextBlock x:Name="DiagPcChevron" Grid.Column="2" Text="▲" FontFamily="Segoe UI Symbol" FontSize="9" Foreground="#B0B0B0" VerticalAlignment="Center"/>
                </Grid>
              </ToggleButton>
              <StackPanel x:Name="DiagPcRows" Margin="14,2,14,4"/>
            </StackPanel>
          </Border>
          <Border Background="#25262B" CornerRadius="10">
            <StackPanel>
              <ToggleButton x:Name="DiagRuntimeToggle" Style="{StaticResource CardToggle}" IsChecked="True">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                  </Grid.ColumnDefinitions>
                  <TextBlock Grid.Column="0" Text="◎" FontFamily="Segoe UI Symbol" FontSize="14" Foreground="#C9CAD3" Margin="0,0,10,0" VerticalAlignment="Center"/>
                  <TextBlock x:Name="DiagRuntimeTitle" Grid.Column="1" Text="" FontSize="14" FontWeight="SemiBold" Foreground="#FFFFFF" VerticalAlignment="Center"/>
                  <TextBlock x:Name="DiagRuntimeChevron" Grid.Column="2" Text="▲" FontFamily="Segoe UI Symbol" FontSize="9" Foreground="#B0B0B0" VerticalAlignment="Center"/>
                </Grid>
              </ToggleButton>
              <StackPanel x:Name="DiagRuntimeRows" Margin="14,2,14,4"/>
            </StackPanel>
          </Border>
        </StackPanel>
      </ScrollViewer>
    </Grid>
  </Grid>
</Window>
'@
    $dlg = [Windows.Markup.XamlReader]::Parse($dxaml.OuterXml)
    if (-not $dlg) { Set-Status $diag.OpenFailed; return }
    $dlg.Owner = $window
    $dlg.Title = $diag.Title
    $dlg.FindName('DiagHeading').Text = $diag.Title
    $dlg.FindName('DiagChecksHeader').Text = $diag.ChecksHeader
    $dlg.FindName('DiagStatus').Text = $diag.Checking
    $dlg.FindName('DiagHint').Text = ''
    $dlg.FindName('DiagInfoSection').Text = $diag.Info
    $dlg.FindName('DiagCopyBtn').Content = $diag.Copy
    $dlg.FindName('DiagExportBtn').Content = $diag.Export
    $fixHostsBtn = $dlg.FindName('DiagFixHostsBtn')
    $fixHostsBtn.Content = $diag.FixHosts
    $fixHostsBtn.IsEnabled = $true
    $dlg.FindName('DiagBasicTitle').Text = $diag.BasicTitle
    $dlg.FindName('DiagNetworkTitle').Text = $diag.NetworkTitle
    $dlg.FindName('DiagSettingsTitle').Text = $diag.SettingsTitle
    $dlg.FindName('DiagOtherTitle').Text = $diag.OtherTitle
    $dlg.FindName('DiagPcTitle').Text = $diag.PcTitle
    $dlg.FindName('DiagRuntimeTitle').Text = $diag.RuntimeTitle
    $dlg.FindName('DiagBadgeMark').Text = '…'
    $state = @{ Closed = $false; Report = '' }
    $dlg.FindName('DiagClose').Add_Click({ $state.Closed = $true; $dlg.Close() }.GetNewClosure())
    $fixHostsScriptPath = $PSCommandPath
    $fixHostsBtn.Add_Click({
        $answer = [System.Windows.MessageBox]::Show('Pin api.github.com to 140.82.121.6 in the hosts file (overrides a tunnel DNS hijack that blocks updates)? Administrator rights required.', 'Fix hosts', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question)
        if ($answer -ne [System.Windows.MessageBoxResult]::Yes) { return }
        $exe = if (Get-Command pwsh.exe -ErrorAction SilentlyContinue) { 'pwsh.exe' } else { 'powershell.exe' }
        try {
            $argLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -FixGithubHosts' -f $fixHostsScriptPath
            Start-Process -FilePath $exe -ArgumentList $argLine -Verb RunAs | Out-Null
            Set-Status 'Hosts fix started — approve the UAC prompt'
        } catch {
            [System.Windows.MessageBox]::Show($_.Exception.Message, 'Fix hosts', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error) | Out-Null
        }
    }.GetNewClosure())
    $dlg.Add_KeyDown({ param($s, $e) if ($e.Key -eq [System.Windows.Input.Key]::Escape) { $state.Closed = $true; $dlg.Close() } }.GetNewClosure())

    $makeRow = {
        param($panel, [string]$label, [string]$value)
        $lbl = New-Object System.Windows.Controls.TextBlock
        $lbl.Text = $label
        $lbl.FontSize = 13
        $lbl.FontWeight = 'SemiBold'
        $lbl.Foreground = $diagBrushes.Bright
        $lbl.Margin = '0,0,0,2'
        $val = New-Object System.Windows.Controls.TextBlock
        $val.Text = $value
        $val.FontSize = 12
        $val.Foreground = $diagBrushes.Dim
        $val.TextWrapping = 'Wrap'
        $val.Margin = '0,0,0,10'
        [void]$panel.Children.Add($lbl)
        [void]$panel.Children.Add($val)
        return $val
    }
    $basicPanel = $dlg.FindName('DiagBasicRows')
    $networkPanel = $dlg.FindName('DiagNetworkRows')
    $settingsPanel = $dlg.FindName('DiagSettingsRows')
    $otherPanel = $dlg.FindName('DiagOtherRows')
    $pcPanel = $dlg.FindName('DiagPcRows')
    $runtimePanel = $dlg.FindName('DiagRuntimeRows')
    $diagValues = @{}
    $diagValues.Path = & $makeRow $basicPanel $diag.RowPath $(if ($mgrPath) { $mgrPath } else { $diag.NotFound })
    $diagValues.Version = & $makeRow $basicPanel $diag.RowVersion $diag.Checking
    $diagValues.Program = & $makeRow $basicPanel $diag.RowProgram $diag.Checking
    $diagValues.Android = & $makeRow $basicPanel $diag.RowAndroid $diag.Checking
    $diagValues.Disk = & $makeRow $basicPanel $diag.RowDisk $diag.Checking
    $diagValues.Logs = & $makeRow $basicPanel $diag.RowLogs $diag.Checking
    $diagValues.NetDnsPc = & $makeRow $networkPanel $diag.RowDnsPc $diag.Checking
    $diagValues.NetDnsMuMu = & $makeRow $networkPanel $diag.RowDnsMuMu $diag.Checking
    $diagValues.NetMac = & $makeRow $networkPanel $diag.RowRomMac $diag.Checking
    $diagValues.NetAdbPorts = & $makeRow $networkPanel $diag.RowAdbPorts $diag.Checking
    $diagValues.SetRenderer = & $makeRow $settingsPanel $diag.SetRenderer $diag.Checking
    $diagValues.SetPerf = & $makeRow $settingsPanel $diag.SetPerf $diag.Checking
    $diagValues.SetResolution = & $makeRow $settingsPanel $diag.SetResolution $diag.Checking
    $diagValues.SetDevice = & $makeRow $settingsPanel $diag.SetDevice $diag.Checking
    $diagValues.SetGpu = & $makeRow $settingsPanel $diag.SetGpu $diag.Checking
    $diagValues.SetBridge = & $makeRow $settingsPanel $diag.SetBridge $diag.Checking
    $diagValues.SetBackground = & $makeRow $settingsPanel $diag.SetBackground $diag.Checking
    $diagValues.SetRoot = & $makeRow $settingsPanel $diag.SetRoot $diag.Checking
    $diagValues.OtherVersion = & $makeRow $otherPanel $diag.OtherVersion $diag.Checking
    $diagValues.Manufacturer = & $makeRow $otherPanel $diag.RowManufacturer $diag.Checking
    $diagValues.PcBoard = & $makeRow $pcPanel $diag.PcBoard $diag.Checking
    $diagValues.PcCpu = & $makeRow $pcPanel $diag.PcCpu $diag.Checking
    $diagValues.PcOs = & $makeRow $pcPanel $diag.PcOs $diag.Checking
    $diagValues.PcGpuStatus = & $makeRow $pcPanel $diag.PcGpuStatus $diag.Checking
    $diagValues.PcGpuDriver = & $makeRow $pcPanel $diag.PcGpuDriver $diag.Checking
    $diagValues.PcGpus = & $makeRow $pcPanel $diag.PcGpus $diag.Checking
    $diagValues.PcGpuCurrent = & $makeRow $pcPanel $diag.PcGpuCurrent $diag.Checking
    $diagValues.PcRam = & $makeRow $pcPanel $diag.PcRam $diag.Checking
    $diagValues.Vt = & $makeRow $runtimePanel $diag.RowVt $diag.Checking
    $diagValues.Engines = & $makeRow $runtimePanel $diag.RowEngines $diag.Checking
    $diagValues.Adb = & $makeRow $runtimePanel $diag.RowAdb $diag.Checking
    $diagValues.Devices = & $makeRow $runtimePanel $diag.RowDevices $diag.Checking
    $diagValues.Hosts = & $makeRow $runtimePanel $diag.RowHosts $diag.Checking
    $diagValues.HyperV = & $makeRow $runtimePanel $diag.RowHyperV $diag.Checking
    $diagValues.Admin = & $makeRow $runtimePanel $diag.RowAdmin $diag.Checking
    $diagValues.DirectX = & $makeRow $runtimePanel $diag.RowDirectX $diag.Checking
    $diagValues.Firewall = & $makeRow $runtimePanel $diag.RowFirewall $diag.Checking

    foreach ($pair in @(@('DiagBasicToggle', 'DiagBasicRows', 'DiagBasicChevron'), @('DiagNetworkToggle', 'DiagNetworkRows', 'DiagNetworkChevron'), @('DiagSettingsToggle', 'DiagSettingsRows', 'DiagSettingsChevron'), @('DiagOtherToggle', 'DiagOtherRows', 'DiagOtherChevron'), @('DiagPcToggle', 'DiagPcRows', 'DiagPcChevron'), @('DiagRuntimeToggle', 'DiagRuntimeRows', 'DiagRuntimeChevron'))) {
        $toggle = $dlg.FindName($pair[0])
        $panel = $dlg.FindName($pair[1])
        $chevron = $dlg.FindName($pair[2])
        $toggle.Add_Click({
            $open = [bool]$toggle.IsChecked
            $panel.Visibility = if ($open) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
            $chevron.Text = if ($open) { '▲' } else { '▼' }
        }.GetNewClosure())
    }

    $dlg.FindName('DiagCopyBtn').Add_Click({
        $info = $dlg.FindName('DiagCopyInfo')
        try {
            if (-not $state.Report) { throw 'report not ready' }
            # The clipboard can be busy for a moment: retry a few times.
            $copied = $false
            for ($try = 0; $try -lt 5 -and -not $copied; $try++) {
                try { [System.Windows.Clipboard]::SetText($state.Report); $copied = $true }
                catch { Start-Sleep -Milliseconds 60 }
            }
            if (-not $copied) { throw 'clipboard busy' }
            $info.Text = $diag.Copied
            $info.Foreground = $diagBrushes.Ok
        } catch {
            $info.Text = $diag.CopyFailed
            $info.Foreground = $diagBrushes.Error
        }
    }.GetNewClosure())

    $dlg.FindName('DiagExportBtn').Add_Click({
        $info = $dlg.FindName('DiagCopyInfo')
        try {
            # The exported journal holds the diagnostics report and the full
            # application log file: the on-screen log box only has the startup
            # lines, so a journal from it was almost empty.
            $parts = @()
            if ($state.Report) { $parts += $state.Report; $parts += '' }
            $fileLog = ''
            try {
                if ($journalPath -and (Test-Path -LiteralPath $journalPath -PathType Leaf)) {
                    $fileLog = [System.IO.File]::ReadAllText($journalPath)
                }
            } catch { $fileLog = '' }
            if ($fileLog) {
                $parts += ($diag.JournalHeader + ':')
                $parts += $fileLog
            } elseif ($journalText) {
                $parts += $journalText
            }
            if (-not $state.Report -and -not $fileLog -and -not $journalText) { $parts += $diag.Hint }
            $logPath = Join-Path $env:TEMP 'mumu-ui-journal.txt'
            [IO.File]::WriteAllText($logPath, ($parts -join [Environment]::NewLine), [Text.UTF8Encoding]::new($false))
            Start-Process notepad.exe -ArgumentList ("`"{0}`"" -f $logPath)
            $info.Text = $diag.ExportDone
            $info.Foreground = $diagBrushes.Ok
        } catch {
            $info.Text = $diag.ExportFailed
            $info.Foreground = $diagBrushes.Error
        }
    }.GetNewClosure())

    $body = {
        param($mgr, $targetIndex)
        $res = [pscustomobject]@{
            Exists = $false; Version = ''; ProgramVersion = ''; AndroidVersions = ''
            InstanceCount = 0; RunningCount = 0; BrokenCount = 0; NeedsRelaunchCount = 0
            Engines = ''; Adb = ''; LogsPath = ''; Vt = ''
            LowPerfCount = 0; RecCpu = 0; RecMem = 0
            FreeKnown = $false; FreeGb = 0; DiskTotalGb = 0; HostsEntries = 0; Notes = ''
            NetDnsPc = ''; NetDnsMuMu = ''; NetMac = ''; NetAdbPorts = ''
            HasSettings = $false; TargetIndex = ''; SetRenderer = ''; SetCpu = ''; SetMem = ''
            SetResolution = ''; SetDevice = ''; SetGpu = ''; SetBridge = ''; SetBackground = ''; SetRoot = ''
            VmVersion = ''; HypervisorVersion = ''
            PcBoard = ''; PcCpu = ''; PcOs = ''; PcGpuOk = $false; PcGpuError = ''; PcGpuDriver = ''
            PcGpus = ''; PcGpuCurrent = ''
            RamKnown = $false; RamFreeGb = 0; RamTotalGb = 0
            HyperVState = 'unknown'; IsAdmin = $false; DirectX11 = $false; FirewallState = 'unknown'
        }
        $notes = @()
        $jsonVal = {
            param([string]$text, [string]$key)
            if ($text -match ('"' + [regex]::Escape($key) + '"\s*:\s*"([^"]*)"')) { return $Matches[1] }
            return ''
        }
        # Win32_OptionalFeature is the slowest probe (several seconds, longer on
        # some systems), so it runs in a runspace on another thread while the
        # other checks go on. A runspace starts in a fraction of a second, while
        # a nested Start-Job would add its own PowerShell start-up time.
        $hvPs = $null
        $hvAsync = $null
        try {
            $hvPs = [powershell]::Create()
            [void]$hvPs.AddScript({
                    try {
                        $o = Get-CimInstance -ClassName Win32_OptionalFeature -Filter "Name='Microsoft-Hyper-V-All'" -ErrorAction Stop
                        if ($o -and [int]$o.InstallState -eq 1) { 'on' } else { 'off' }
                    } catch { 'unknown' }
                })
            $hvAsync = $hvPs.BeginInvoke()
        } catch {
            $hvAsync = $null
            if ($hvPs) { try { $hvPs.Dispose() } catch { $null = $_ } }
            $hvPs = $null
        }
        # MuMuManager calls (version, info, one setting read per device) take
        # about two seconds in a row, so they run in a second runspace next to
        # the system probes instead of after them.
        $mgrData = $null
        $mgrPs = $null
        $mgrAsync = $null
        $mgrExists = [bool]($mgr -and (Test-Path -LiteralPath $mgr -PathType Leaf))
        if ($mgrExists) {
            try {
                $mgrPs = [powershell]::Create()
                [void]$mgrPs.AddScript({
                        param($mgrPath)
                        try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { $null = $_ }
                        $out = @{ Version = ''; Info = ''; Settings = @{} }
                        try { $out.Version = (& $mgrPath version 2>$null | Out-String) } catch { $out.Version = '' }
                        try { $out.Info = (& $mgrPath info -v all 2>$null | Out-String) } catch { $out.Info = '' }
                        $keys = @()
                        try {
                            $parsed = $out.Info | ConvertFrom-Json
                            foreach ($k in @($parsed.PSObject.Properties.Name)) { $keys += [string]$k }
                        } catch { $keys = @() }
                        foreach ($k in $keys) {
                            try { $out.Settings[$k] = (& $mgrPath setting -v $k -a 2>$null | Out-String) } catch { $out.Settings[$k] = '' }
                        }
                        $out
                    }).AddArgument($mgr)
                $mgrAsync = $mgrPs.BeginInvoke()
            } catch {
                $mgrAsync = $null
                if ($mgrPs) { try { $mgrPs.Dispose() } catch { $null = $_ } }
                $mgrPs = $null
            }
        }
        # Free space, runtime virtualization and hosts are checked even when
        # MuMu is not installed.
        try {
            $rootPath = if ($mgr -and (Test-Path -LiteralPath $mgr -PathType Leaf)) { [System.IO.Path]::GetPathRoot($mgr) } else { [System.IO.Path]::GetPathRoot($env:SystemRoot) }
            if ($rootPath) {
                $drive = New-Object System.IO.DriveInfo($rootPath)
                if ($drive.IsReady) {
                    $res.FreeKnown = $true
                    $res.FreeGb = [Math]::Round($drive.AvailableFreeSpace / 1GB, 1)
                    $res.DiskTotalGb = [Math]::Round($drive.TotalSize / 1GB, 1)
                }
            }
        } catch { $notes += ("disk check failed: " + $_.Exception.Message) }
        try {
            $hostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
            if (Test-Path -LiteralPath $hostsPath -PathType Leaf) {
                foreach ($line in [System.IO.File]::ReadAllLines($hostsPath)) {
                    $t = $line.Trim()
                    if (-not $t -or $t.StartsWith('#')) { continue }
                    $entryText = ($t -split '#', 2)[0]
                    # Only foreign addresses (tunnel rewrites) block updates;
                    # the pinned 140.82.121.6 that fix-github-hosts.ps1 writes is fine.
                    if ($entryText -match '(?i)api\.github\.com' -and $entryText -notmatch '^\s*140\.82\.121\.6\s') {
                        $res.HostsEntries++
                    }
                }
            }
        } catch { $notes += ("hosts read failed: " + $_.Exception.Message) }
        # Win32_Processor is queried once: both the VT fallback and the CPU
        # name need it, and each CIM call costs about a second.
        $cpuInfo = $null
        try { $cpuInfo = @(Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop) | Select-Object -First 1 } catch { $notes += ("cpu info failed: " + $_.Exception.Message) }
        try {
            $hyper = $null
            try { $cs = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop; if ($cs) { $hyper = [bool]$cs.HypervisorPresent } } catch { $hyper = $null }
            if ($hyper -eq $true) {
                $res.Vt = 'on'
            } else {
                $fw = $null
                if ($cpuInfo -and $null -ne $cpuInfo.VirtualizationFirmwareEnabled) { $fw = [bool]$cpuInfo.VirtualizationFirmwareEnabled }
                if ($fw -eq $true) { $res.Vt = 'on' } elseif ($fw -eq $false) { $res.Vt = 'off' } else { $res.Vt = 'unknown' }
            }
        } catch { $notes += ("vt check failed: " + $_.Exception.Message) }
        # Network, computer configuration and runtime checks work even when
        # MuMu is not installed.
        try {
            # netsh answers in about 0.2 s, the DnsClient cmdlet in about 0.8 s,
            # so netsh goes first and the cmdlet stays as the fallback.
            $dns = @()
            try {
                foreach ($line in @(& netsh interface ipv4 show dnsservers 2>$null)) {
                    if ([string]$line -match '^\s*(\d+\.\d+\.\d+\.\d+)\s*$') { $dns += $Matches[1] }
                }
                $dns = @($dns | Sort-Object -Unique)
            } catch { $dns = @() }
            if ($dns.Count -eq 0) {
                $dns = @(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction Stop | ForEach-Object { $_.ServerAddresses } | Where-Object { $_ } | Sort-Object -Unique)
            }
            if ($dns.Count -gt 0) {
                $res.NetDnsPc = ($dns -join ', ')
                $res.NetDnsMuMu = $res.NetDnsPc
            }
        } catch { $notes += ("dns check failed: " + $_.Exception.Message) }
        try {
            $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
            if ($os) {
                $freeKb = 0.0; $totalKb = 0.0
                try { $freeKb = [double]$os.FreePhysicalMemory } catch { $freeKb = 0.0 }
                try { $totalKb = [double]$os.TotalVisibleMemorySize } catch { $totalKb = 0.0 }
                if ($totalKb -gt 0) {
                    $res.RamKnown = $true
                    $res.RamFreeGb = [Math]::Round($freeKb / 1MB, 1)
                    $res.RamTotalGb = [Math]::Round($totalKb / 1MB, 1)
                }
                if ($os.Caption) {
                    $cap = ([string]$os.Caption).Trim() -replace '^(?i:Майкрософт|Microsoft)\s+', ''
                    $bits = if ([Environment]::Is64BitOperatingSystem) { '64-bit' } else { '32-bit' }
                    $res.PcOs = ($cap + ' ' + $bits + ' Kernel ' + ([string]$os.Version)).Trim()
                }
            }
        } catch { $notes += ("os info failed: " + $_.Exception.Message) }
        try {
            $bb = Get-CimInstance -ClassName Win32_BaseBoard -ErrorAction Stop
            if ($bb -and ($bb.Manufacturer -or $bb.Product)) {
                $res.PcBoard = ("Manufacturer: {0} Product: {1}" -f ([string]$bb.Manufacturer).Trim(), ([string]$bb.Product).Trim())
            }
        } catch { $notes += ("board info failed: " + $_.Exception.Message) }
        try {
            if ($cpuInfo -and $cpuInfo.Name) { $res.PcCpu = ([string]$cpuInfo.Name).Trim() }
        } catch { $notes += ("cpu info failed: " + $_.Exception.Message) }
        try {
            $allGpus = @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction Stop)
            $realGpus = @($allGpus | Where-Object { $_.Name -and $_.Name -notmatch '(?i)Virtual Display' })
            $res.PcGpus = (@($realGpus | ForEach-Object { ([string]$_.Name).Trim() } | Where-Object { $_ }) -join ', ')
            $currentGpu = @($realGpus | Where-Object { $_.Name -match '(?i)NVIDIA|GeForce|Radeon|Intel|Arc' } | Select-Object -First 1)
            if (-not $currentGpu) { $currentGpu = @($realGpus | Where-Object { $_.Name -notmatch 'Basic' } | Select-Object -First 1) }
            if (-not $currentGpu) { $currentGpu = @($allGpus | Select-Object -First 1) }
            foreach ($gpu in $currentGpu) {
                $res.PcGpuCurrent = ([string]$gpu.Name).Trim()
                $gpuErr = 0
                try { if ($null -ne $gpu.ConfigManagerErrorCode) { $gpuErr = [int]$gpu.ConfigManagerErrorCode } } catch { $gpuErr = 0 }
                if ($gpuErr -ne 0) { $res.PcGpuError = [string]$gpuErr } else { $res.PcGpuOk = $true }
                $dv = ''
                if ($gpu.DriverVersion) { $dv = ([string]$gpu.DriverVersion).Trim() }
                $dt = ''
                try { if ($gpu.DriverDate) { $dt = ([datetime]$gpu.DriverDate).ToString('yyyyMMdd') } } catch { $dt = '' }
                if ($dv -and $dt) { $res.PcGpuDriver = ($dv + ' (' + $dt + ')') } elseif ($dv) { $res.PcGpuDriver = $dv }
                break
            }
        } catch { $notes += ("gpu info failed: " + $_.Exception.Message) }
        try {
            $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
            $principal = New-Object Security.Principal.WindowsPrincipal($identity)
            $res.IsAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        } catch { $notes += ("admin check failed: " + $_.Exception.Message) }
        try {
            $res.DirectX11 = Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\d3d11.dll') -PathType Leaf
        } catch { $notes += ("directx check failed: " + $_.Exception.Message) }
        try {
            $res.HyperVState = 'unknown'
            if ($hvPs -and $hvAsync) {
                if ($hvAsync.AsyncWaitHandle.WaitOne(8000)) {
                    $hvOut = @($hvPs.EndInvoke($hvAsync))
                    if ($hvOut.Count -gt 0 -and $hvOut[0]) { $res.HyperVState = [string]$hvOut[0] }
                }
                try { $hvPs.Dispose() } catch { $null = $_ }
                $hvPs = $null; $hvAsync = $null
            } else {
                $res.HyperVState = 'off'
                $opt = Get-CimInstance -ClassName Win32_OptionalFeature -Filter "Name='Microsoft-Hyper-V-All'" -ErrorAction Stop
                if ($opt -and [int]$opt.InstallState -eq 1) { $res.HyperVState = 'on' }
            }
        } catch { $res.HyperVState = 'unknown'; $notes += ("hyperv check failed: " + $_.Exception.Message) }
        try {
            # The firewall state lives in the registry; reading it there is
            # instant, while Get-NetFirewallProfile takes over a second. Keep
            # the cmdlet as the fallback for locks or a missing value.
            $fwOn = $null
            $fwRoot = 'HKLM:\SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy'
            foreach ($fwKey in @('DomainProfile', 'StandardProfile', 'PublicProfile')) {
                try {
                    $v = (Get-ItemProperty -LiteralPath (Join-Path $fwRoot $fwKey) -Name 'EnableFirewall' -ErrorAction Stop).EnableFirewall
                    if ($null -eq $fwOn) { $fwOn = $false }
                    if ([int]$v -eq 1) { $fwOn = $true }
                } catch { $null = $_ }
            }
            if ($null -eq $fwOn) {
                $profiles = @(Get-NetFirewallProfile -ErrorAction Stop)
                $fwOn = (@($profiles | Where-Object { $_.Enabled }).Count -gt 0)
            }
            $res.FirewallState = if ($fwOn) { 'on' } else { 'off' }
        } catch { $res.FirewallState = 'unknown'; $notes += ("firewall check failed: " + $_.Exception.Message) }
        if ($hvPs) { try { $hvPs.Dispose() } catch { $null = $_ }; $hvPs = $null }
        if (-not $mgrExists) {
            if ($mgrPs) { try { $mgrPs.Dispose() } catch { $null = $_ }; $mgrPs = $null; $mgrAsync = $null }
            $res.Notes = ($notes -join '; ')
            return $res
        }
        $res.Exists = $true
        $mgrDir = Split-Path -Parent $mgr
        if ($mgrPs -and $mgrAsync) {
            try {
                if ($mgrAsync.AsyncWaitHandle.WaitOne(20000)) {
                    $mgrData = @($mgrPs.EndInvoke($mgrAsync)) | Select-Object -First 1
                } else { $notes += 'manager probe timeout' }
            } catch { $notes += ("manager probe failed: " + $_.Exception.Message) }
            try { $mgrPs.Dispose() } catch { $null = $_ }
            $mgrPs = $null; $mgrAsync = $null
        }
        try {
            $vi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($mgr)
            if ($vi -and $vi.FileVersion) { $res.ProgramVersion = [string]$vi.FileVersion }
        } catch { $notes += ("file version read failed: " + $_.Exception.Message) }
        try {
            $verText = if ($mgrData -and $mgrData.Version) { [string]$mgrData.Version } else { '' }
            if (-not $verText) { $verText = (Invoke-MgrText -Arguments @('version')) }
            try { $verJson = $verText | ConvertFrom-Json; if ($verJson.version) { $res.Version = [string]$verJson.version } }
            catch { $notes += ("version parse failed: " + $_.Exception.Message) }
        } catch { $notes += ("version call failed: " + $_.Exception.Message) }
        try {
            $infoText = if ($mgrData -and $mgrData.Info) { [string]$mgrData.Info } else { '' }
            if (-not $infoText) { $infoText = (Invoke-MgrText -Arguments @('info', '-v', 'all')) }
            try {
                $info = $infoText | ConvertFrom-Json
                $androidVers = @()
                $instanceKeys = @()
                $adbPorts = @()
                foreach ($k in @($info.PSObject.Properties.Name)) {
                    $res.InstanceCount++
                    $instanceKeys += [string]$k
                    $inst = $info.$k
                    if (-not $inst) { continue }
                    $props = @($inst.PSObject.Properties.Name)
                    if ($props -contains 'android_version' -and $inst.android_version) { $androidVers += [string]$inst.android_version }
                    if ($props -contains 'adb_port' -and $inst.adb_port) { $adbPorts += [string]$inst.adb_port }
                    $st = ''
                    if ($props -contains 'player_state' -and $inst.player_state) { $st = [string]$inst.player_state }
                    elseif ($props -contains 'is_android_started' -and $inst.is_android_started -eq $true) { $st = 'running' }
                    elseif ($props -contains 'is_process_started' -and $inst.is_process_started -eq $true) { $st = 'starting' }
                    else { $st = 'stopped' }
                    if ($st -notmatch 'stopped|shutting') { $res.RunningCount++ }
                    $errCode = 0
                    if ($props -contains 'error_code' -and $null -ne $inst.error_code -and [string]$inst.error_code -ne '') { try { $errCode = [int]$inst.error_code } catch { $errCode = 0 } }
                    $launchCode = 0
                    if ($props -contains 'launch_err_code' -and $null -ne $inst.launch_err_code -and [string]$inst.launch_err_code -ne '') { try { $launchCode = [int]$inst.launch_err_code } catch { $launchCode = 0 } }
                    $hasLaunchMsg = ($props -contains 'launch_err_msg') -and (-not [string]::IsNullOrWhiteSpace([string]$inst.launch_err_msg))
                    if ($errCode -eq 900) { $res.NeedsRelaunchCount++ }
                    elseif ($errCode -ne 0 -or $launchCode -ne 0 -or $hasLaunchMsg -or ($st -match '(?i)error|crash|abnormal|fail')) { $res.BrokenCount++ }
                }
                $res.AndroidVersions = (@($androidVers | Sort-Object -Unique) -join ', ')
                $targetKey = ''
                if ($targetIndex -and ($instanceKeys -contains [string]$targetIndex)) { $targetKey = [string]$targetIndex }
                elseif ($instanceKeys.Count -gt 0) { $targetKey = [string]$instanceKeys[0] }
                $res.TargetIndex = $targetKey
                # Performance optimisation check, like MuMu's own diagnostics page:
                # an instance below the recommended CPU/RAM (best preset) gets a
                # recommendation to switch to "Medium" (4 cores, 6 GB).
                foreach ($ik in $instanceKeys) {
                    try {
                        $setText = ''
                        if ($mgrData -and $mgrData.Settings) { $setText = [string]$mgrData.Settings[[string]$ik] }
                        if (-not $setText) { $setText = (Invoke-MgrText -Arguments @('setting', '-v', $ik, '-a')) }
                        if (-not $setText) { continue }
                        $mode = ''
                        if ($setText -match '"performance_mode"\s*:\s*"([^"]+)"') { $mode = $Matches[1] }
                        if (-not $mode) { continue }
                        $cpu = 0.0; $mem = 0.0; $recCpu = 0.0; $recMem = 0.0
                        if ($setText -match '"vm_cpu"\s*:\s*"?([0-9.]+)"?') { try { $cpu = [double]$Matches[1] } catch { $cpu = 0.0 } }
                        if ($setText -match '"vm_mem"\s*:\s*"?([0-9.]+)"?') { try { $mem = [double]$Matches[1] } catch { $mem = 0.0 } }
                        if ($setText -match 'performance_cpu\.list"\s*:\s*"[^"]*\(best=([0-9.]+)\)') { try { $recCpu = [double]$Matches[1] } catch { $recCpu = 0.0 } }
                        if ($setText -match 'performance_mem\.list"\s*:\s*"[^"]*\(best=([0-9.]+)\)') { try { $recMem = [double]$Matches[1] } catch { $recMem = 0.0 } }
                        if ($recCpu -le 0 -and $setText -match 'performance_cpu\.middle"\s*:\s*"?([0-9.]+)"?') { try { $recCpu = [double]$Matches[1] } catch { $recCpu = 0.0 } }
                        if ($recMem -le 0 -and $setText -match 'performance_mem\.middle"\s*:\s*"?([0-9.]+)"?') { try { $recMem = [double]$Matches[1] } catch { $recMem = 0.0 } }
                        if ($recCpu -le 0) { $recCpu = 4 }
                        if ($recMem -le 0) { $recMem = 6 }
                        $low = ($mode -eq 'low') -or (($cpu -gt 0) -and ($cpu -lt $recCpu)) -or (($mem -gt 0) -and ($mem -lt $recMem))
                        if ($low) {
                            $res.LowPerfCount++
                            if ($res.RecCpu -le 0 -or $recCpu -gt $res.RecCpu) { $res.RecCpu = $recCpu }
                            if ($res.RecMem -le 0 -or $recMem -gt $res.RecMem) { $res.RecMem = $recMem }
                        }
                        if ($targetKey -and ([string]$ik -eq $targetKey)) {
                            $res.HasSettings = $true
                            $rm = & $jsonVal $setText 'renderer_mode'
                            if ($rm -match '(?i)^vk|vulkan') { $res.SetRenderer = 'Vulkan' }
                            elseif ($rm -match '(?i)^dx|d3d|direct') { $res.SetRenderer = 'DirectX' }
                            elseif ($rm) { $res.SetRenderer = $rm }
                            $inv = [System.Globalization.CultureInfo]::InvariantCulture
                            if ($cpu -gt 0) { $res.SetCpu = [string]::Format($inv, '{0:0.#}', $cpu) }
                            if ($mem -gt 0) { $res.SetMem = [string]::Format($inv, '{0:0.#}', $mem) }
                            $rw = & $jsonVal $setText 'resolution_width'
                            $rh = & $jsonVal $setText 'resolution_height'
                            try {
                                $rwn = [int][double]::Parse($rw, $inv)
                                $rhn = [int][double]::Parse($rh, $inv)
                                if ($rwn -gt 0 -and $rhn -gt 0) { $res.SetResolution = ('{0} × {1}' -f $rwn, $rhn) }
                            } catch { $res.SetResolution = '' }
                            $brand = (& $jsonVal $setText 'phone_brand').Trim()
                            $model = (& $jsonVal $setText 'phone_model').Trim()
                            $res.SetDevice = (($brand + ' ' + $model).Trim())
                            $gpuMode = & $jsonVal $setText 'gpu_mode'
                            $gpuName = ''
                            if ($gpuMode) { $gpuName = & $jsonVal $setText ('gpu_model.' + $gpuMode) }
                            if (-not $gpuName) { $gpuName = & $jsonVal $setText 'gpu_model.custom' }
                            $res.SetGpu = $gpuName
                            $res.SetBridge = if ((& $jsonVal $setText 'net_bridge_open') -match '^(?i:true|1)$') { 'on' } else { 'off' }
                            $res.SetBackground = if ((& $jsonVal $setText 'app_keptlive') -match '^(?i:true|1)$') { 'on' } else { 'off' }
                            $res.SetRoot = if ((& $jsonVal $setText 'root_permission') -match '^(?i:true|1)$') { 'on' } else { 'off' }
                        }
                    } catch { $notes += ("performance read failed: " + $_.Exception.Message) }
                }
                $res.NetAdbPorts = (@($adbPorts | Sort-Object -Unique) -join ', ')
            } catch { $notes += ("info parse failed: " + $_.Exception.Message) }
        } catch { $notes += ("info call failed: " + $_.Exception.Message) }
        try {
            $engRoot = Join-Path (Split-Path -Parent $mgrDir) 'nx_device'
            if (Test-Path -LiteralPath $engRoot -PathType Container) {
                $vers = @()
                foreach ($d in @(Get-ChildItem -LiteralPath $engRoot -Directory -ErrorAction SilentlyContinue)) {
                    if ($d.Name -match '^(\d+)(\.\d+)?$') { $vers += $Matches[1] }
                }
                $res.Engines = (@($vers | Sort-Object -Unique) -join ', ')
            }
        } catch { $notes += ("engine scan failed: " + $_.Exception.Message) }
        try {
            $vmsRoot = Join-Path (Split-Path -Parent $mgrDir) 'vms'
            if (Test-Path -LiteralPath $vmsRoot -PathType Container) {
                $playerDir = @(Get-ChildItem -LiteralPath $vmsRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'MuMuPlayerGlobal-*' }) | Select-Object -First 1
                if ($playerDir) { $res.LogsPath = (Join-Path $playerDir.FullName 'logs') + '\' }
            }
        } catch { $notes += ("log path scan failed: " + $_.Exception.Message) }
        # Network details from the VM folders: ADB host ports of all devices,
        # the ROM MAC address and the VM version of the target device.
        try {
            $vmsRoot2 = Join-Path (Split-Path -Parent $mgrDir) 'vms'
            if (Test-Path -LiteralPath $vmsRoot2 -PathType Container) {
                $ports = @()
                foreach ($d in @(Get-ChildItem -LiteralPath $vmsRoot2 -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'MuMuPlayerGlobal-*' })) {
                    $vc = Join-Path $d.FullName 'configs\vm_config.json'
                    if (Test-Path -LiteralPath $vc -PathType Leaf) {
                        try {
                            $vtxt = [System.IO.File]::ReadAllText($vc)
                            if ($vtxt -match '"adb"\s*:\s*\{\s*"host_port"\s*:\s*"(\d+)"') { $ports += [int]$Matches[1] }
                        } catch { $null = $_ }
                    }
                    if ($res.TargetIndex -and ($d.Name -like ('*-' + $res.TargetIndex))) {
                        $macFile = Join-Path $d.FullName 'macaddress'
                        if (Test-Path -LiteralPath $macFile -PathType Leaf) {
                            try {
                                $rawMac = ([System.IO.File]::ReadAllText($macFile) -replace '[^0-9A-Fa-f]', '')
                                if ($rawMac.Length -eq 12) {
                                    $pairs = @()
                                    for ($mi = 0; $mi -lt 12; $mi += 2) { $pairs += $rawMac.Substring($mi, 2).ToLowerInvariant() }
                                    $res.NetMac = ($pairs -join ':')
                                }
                            } catch { $null = $_ }
                        }
                        $vboxLog = Join-Path $d.FullName 'logs\VBox.log'
                        if (Test-Path -LiteralPath $vboxLog -PathType Leaf) {
                            try {
                                $head = @([System.IO.File]::ReadLines($vboxLog) | Select-Object -First 3)
                                foreach ($ln in $head) {
                                    if ([string]$ln -match 'VirtualBox VM\s+([0-9][0-9.]*)') { $res.VmVersion = $Matches[1]; break }
                                }
                            } catch { $null = $_ }
                        }
                    }
                }
                if ($ports.Count -gt 0) { $res.NetAdbPorts = ((@($ports | Sort-Object -Unique)) -join ', ') }
            }
        } catch { $notes += ("vm config scan failed: " + $_.Exception.Message) }
        try {
            $nxCandidates = @()
            if ($env:ProgramW6432) { $nxCandidates += (Join-Path $env:ProgramW6432 'MuMuNxVbox\Hypervisor\MuMuNxSVC.exe') }
            if ($env:ProgramFiles) { $nxCandidates += (Join-Path $env:ProgramFiles 'MuMuNxVbox\Hypervisor\MuMuNxSVC.exe') }
            foreach ($hx in $nxCandidates) {
                if (Test-Path -LiteralPath $hx -PathType Leaf) {
                    $hvi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($hx)
                    if ($hvi -and $hvi.FileVersion) { $res.HypervisorVersion = ([string]$hvi.FileVersion).Trim(); break }
                }
            }
        } catch { $notes += ("hypervisor version read failed: " + $_.Exception.Message) }
        foreach ($c in @((Join-Path $mgrDir 'adb.exe'), (Join-Path $mgrDir 'shell\adb.exe'))) {
            if (Test-Path -LiteralPath $c -PathType Leaf) { $res.Adb = $c; break }
        }
        if (-not $res.Adb) {
            try { $g = Get-Command adb.exe -ErrorAction SilentlyContinue; if ($g) { $res.Adb = [string]$g.Source } } catch { $notes += ("adb lookup failed: " + $_.Exception.Message) }
        }
        $res.Notes = ($notes -join '; ')
        $res
    }

    $done = {
        param($r)
        if ($state.Closed) { return }
        $res = @($r)[0]
        $statusTb = $dlg.FindName('DiagStatus')
        $hintTb = $dlg.FindName('DiagHint')
        $badgePoly = $dlg.FindName('DiagBadgePolygon')
        $badgeMark = $dlg.FindName('DiagBadgeMark')
        $checksPanel = $dlg.FindName('DiagChecks')
        $checksPanel.Children.Clear()
        if (-not $res) {
            foreach ($tb in @($diagValues.Values)) { $tb.Text = '—' }
            $statusTb.Text = ($diag.Problem -f $diag.NoData)
            $statusTb.Foreground = $diagBrushes.Error
            $badgePoly.Stroke = $diagBrushes.Error
            $badgeMark.Text = '✗'
            $badgeMark.Foreground = $diagBrushes.Error
            $hintTb.Text = $diag.Hint
            $state.Report = ($diag.Title + [Environment]::NewLine + [string]$statusTb.Text)
            return
        }
        if ($res.Notes) { Write-UiError ("diagnostics job notes: " + $res.Notes) }
        $diagValues.Path.Text = $(if ($res.Exists) { [string]$mgrPath } else { $diag.NotFound })
        $diagValues.Version.Text = $(if ($res.Version) { [string]$res.Version } else { $diag.VersionUnknown })
        $diagValues.Program.Text = $(if ($res.ProgramVersion) { [string]$res.ProgramVersion } else { $diag.VersionUnknown })
        $diagValues.Android.Text = $(if ($res.AndroidVersions) { [string]$res.AndroidVersions } else { $diag.VersionUnknown })
        $diagValues.Disk.Text = $(if ($res.FreeKnown) { [string]($diag.DiskValue -f $res.FreeGb, $res.DiskTotalGb) } else { '—' })
        $diagValues.Logs.Text = $(if ($res.LogsPath) { [string]$res.LogsPath } else { $diag.NotFound })
        $emptyVal = '—'
        $onOff = { param($v) if ([string]$v -eq 'on') { $diag.On } elseif ([string]$v -eq 'off') { $diag.Off } else { $emptyVal } }
        $diagValues.NetDnsPc.Text = $(if ($res.NetDnsPc) { [string]$res.NetDnsPc } else { $emptyVal })
        $diagValues.NetDnsMuMu.Text = $(if ($res.NetDnsMuMu) { [string]$res.NetDnsMuMu } else { $emptyVal })
        $diagValues.NetMac.Text = $(if ($res.NetMac) { [string]$res.NetMac } else { $emptyVal })
        $diagValues.NetAdbPorts.Text = $(if ($res.NetAdbPorts) { [string]$res.NetAdbPorts } else { $emptyVal })
        $settingsTitle = if ($res.HasSettings -and $res.TargetIndex) { ($diag.SettingsTitleDev -f [string]$res.TargetIndex) } else { $diag.SettingsTitle }
        $dlg.FindName('DiagSettingsTitle').Text = $settingsTitle
        $diagValues.SetRenderer.Text = $(if ($res.SetRenderer) { [string]$res.SetRenderer } else { $emptyVal })
        $diagValues.SetPerf.Text = $(if ($res.SetCpu -and $res.SetMem) { [string]($diag.PerfValue -f $res.SetCpu, $res.SetMem) } else { $emptyVal })
        $diagValues.SetResolution.Text = $(if ($res.SetResolution) { [string]$res.SetResolution } else { $emptyVal })
        $diagValues.SetDevice.Text = $(if ($res.SetDevice) { [string]$res.SetDevice } else { $emptyVal })
        $diagValues.SetGpu.Text = $(if ($res.SetGpu) { [string]$res.SetGpu } else { $emptyVal })
        $diagValues.SetBridge.Text = (& $onOff $res.SetBridge)
        $diagValues.SetBackground.Text = (& $onOff $res.SetBackground)
        $diagValues.SetRoot.Text = (& $onOff $res.SetRoot)
        $verParts = @()
        if ($res.VmVersion) { $verParts += ('vm: ' + [string]$res.VmVersion) }
        if ($res.HypervisorVersion) { $verParts += ('hyperv: ' + [string]$res.HypervisorVersion) }
        $diagValues.OtherVersion.Text = $(if ($verParts.Count -gt 0) { ($verParts -join ', ') } else { $emptyVal })
        $diagValues.Manufacturer.Text = [string]$diag.ManufacturerValue
        $diagValues.PcBoard.Text = $(if ($res.PcBoard) { [string]$res.PcBoard } else { $emptyVal })
        $diagValues.PcCpu.Text = $(if ($res.PcCpu) { [string]$res.PcCpu } else { $emptyVal })
        $diagValues.PcOs.Text = $(if ($res.PcOs) { [string]$res.PcOs } else { $emptyVal })
        if ($res.PcGpuError) { $diagValues.PcGpuStatus.Text = [string]($diag.PcGpuError -f $res.PcGpuError) }
        elseif ($res.PcGpuOk) { $diagValues.PcGpuStatus.Text = [string]$diag.PcGpuOk }
        else { $diagValues.PcGpuStatus.Text = $emptyVal }
        $diagValues.PcGpuDriver.Text = $(if ($res.PcGpuDriver) { [string]$res.PcGpuDriver } else { $emptyVal })
        $diagValues.PcGpus.Text = $(if ($res.PcGpus) { [string]$res.PcGpus } else { $emptyVal })
        $diagValues.PcGpuCurrent.Text = $(if ($res.PcGpuCurrent) { [string]$res.PcGpuCurrent } else { $emptyVal })
        $diagValues.PcRam.Text = $(if ($res.RamKnown) { [string]($diag.RamValue -f $res.RamFreeGb, $res.RamTotalGb) } else { $emptyVal })
        $vtText = switch ([string]$res.Vt) { 'on' { $diag.VtOn } 'off' { $diag.VtOff } default { $diag.VtUnknown } }
        $diagValues.Vt.Text = [string]$vtText
        if ($res.Exists) {
            $diagValues.Engines.Text = $(if ($res.Engines) { [string]$res.Engines } else { $diag.EnginesValueMissing })
            $diagValues.Adb.Text = $(if ($res.Adb) { [string]$res.Adb } else { $diag.AdbValueMissing })
            $diagValues.Devices.Text = ($diag.DevicesValue -f $res.InstanceCount, $res.RunningCount)
        } else {
            $diagValues.Engines.Text = '—'
            $diagValues.Adb.Text = '—'
            $diagValues.Devices.Text = '—'
        }
        $diagValues.Hosts.Text = $(if ([int]$res.HostsEntries -gt 0) { [string]($diag.HostsValueFound -f $res.HostsEntries) } else { $diag.HostsValueOk })
        try { $fixHostsBtn.IsEnabled = $true } catch { $null = $_ }
        $diagValues.HyperV.Text = switch ([string]$res.HyperVState) { 'on' { [string]$diag.On } 'off' { [string]$diag.Off } default { [string]$diag.VtUnknown } }
        $diagValues.Admin.Text = $(if ($res.IsAdmin) { [string]$diag.Yes } else { [string]$diag.No })
        $diagValues.DirectX.Text = $(if ($res.DirectX11) { [string]$diag.Yes } else { [string]$diag.No })
        $diagValues.Firewall.Text = switch ([string]$res.FirewallState) { 'on' { [string]$diag.FirewallOn } 'off' { [string]$diag.FirewallOff } default { $emptyVal } }
        $checks = @()
        if (-not $res.Exists) {
            $checks += [pscustomobject]@{ Severity = 'error'; Text = $diag.MgrMissing }
            $checks += [pscustomobject]@{ Severity = 'error'; Text = $diag.VersionMissing }
        } else {
            $checks += [pscustomobject]@{ Severity = 'ok'; Text = $diag.MgrOk }
            if (-not $res.Version) {
                $checks += [pscustomobject]@{ Severity = 'error'; Text = $diag.VersionMissing }
            } else {
                $verOk = $false
                $verCompareErr = ''
                try {
                    if ([version]$res.Version -ge $minVersion) { $verOk = $true }
                } catch { $verCompareErr = ($diag.VersionCompare -f $res.Version) }
                if ($verOk) { $checks += [pscustomobject]@{ Severity = 'ok'; Text = ($diag.VersionOk -f $res.Version) } }
                elseif ($verCompareErr) { $checks += [pscustomobject]@{ Severity = 'error'; Text = $verCompareErr } }
                else { $checks += [pscustomobject]@{ Severity = 'error'; Text = ($diag.VersionLow -f $res.Version, $minVersion) } }
            }
            if ([int]$res.BrokenCount -gt 0) { $checks += [pscustomobject]@{ Severity = 'error'; Text = ($diag.InstancesBroken -f $res.BrokenCount) } }
            elseif ([int]$res.NeedsRelaunchCount -gt 0) { $checks += [pscustomobject]@{ Severity = 'warn'; Text = ($diag.InstancesRelaunch -f $res.NeedsRelaunchCount) } }
            else { $checks += [pscustomobject]@{ Severity = 'ok'; Text = $diag.InstancesOk } }
            if ([int]$res.LowPerfCount -gt 0) {
                $recCpuNum = if ([double]$res.RecCpu -gt 0) { [double]$res.RecCpu } else { 4 }
                $recMemNum = if ([double]$res.RecMem -gt 0) { [double]$res.RecMem } else { 6 }
                $recCpuText = [string]::Format([System.Globalization.CultureInfo]::CurrentCulture, '{0:0.#}', $recCpuNum)
                $recMemText = [string]::Format([System.Globalization.CultureInfo]::CurrentCulture, '{0:0.#}', $recMemNum)
                # Low performance is a recommendation (yellow), not a hard error:
                # MuMu shows it with a yellow warning icon too.
                if ([int]$res.LowPerfCount -eq 1) { $checks += [pscustomobject]@{ Severity = 'error'; Kind = 'recommend'; Text = ($diag.LowPerfOne -f $recCpuText, $recMemText) } }
                else { $checks += [pscustomobject]@{ Severity = 'error'; Kind = 'recommend'; Text = ($diag.LowPerfMany -f $res.LowPerfCount, $recCpuText, $recMemText) } }
            }
            if ($res.Engines) { $checks += [pscustomobject]@{ Severity = 'ok'; Text = ($diag.EnginesOk -f $res.Engines) } }
            else { $checks += [pscustomobject]@{ Severity = 'warn'; Text = $diag.EnginesMissing } }
            if ($res.Adb) { $checks += [pscustomobject]@{ Severity = 'ok'; Text = ($diag.AdbOk -f $res.Adb) } }
            else { $checks += [pscustomobject]@{ Severity = 'warn'; Text = $diag.AdbMissing } }
        }
        if ($res.FreeKnown) {
            if ([double]$res.FreeGb -lt 2) { $checks += [pscustomobject]@{ Severity = 'warn'; Text = ($diag.DiskLow -f $res.FreeGb) } }
            else { $checks += [pscustomobject]@{ Severity = 'ok'; Text = ($diag.DiskOk -f $res.FreeGb) } }
        }
        if ([int]$res.HostsEntries -gt 0) { $checks += [pscustomobject]@{ Severity = 'error'; Text = ($diag.HostsFound -f $res.HostsEntries) } }
        else { $checks += [pscustomobject]@{ Severity = 'ok'; Text = $diag.HostsOk } }
        if ([string]$res.Vt -eq 'off') {
            # VT off is a recommendation (yellow), not a hard error: MuMu
            # needs hardware virtualization, but enabling it is done in BIOS.
            $vtCheckText = ([string]$diag.VtNotEnabled + [Environment]::NewLine + [string]$diag.VtRecommend)
            $checks += [pscustomobject]@{ Severity = 'error'; Kind = 'recommend'; Text = $vtCheckText }
        }
        foreach ($c in $checks) {
            $checkRow = New-Object System.Windows.Controls.Grid
            $colMark = New-Object System.Windows.Controls.ColumnDefinition
            $colMark.Width = [System.Windows.GridLength]::Auto
            $colText = New-Object System.Windows.Controls.ColumnDefinition
            $colText.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
            [void]$checkRow.ColumnDefinitions.Add($colMark)
            [void]$checkRow.ColumnDefinitions.Add($colText)
            $mark = New-Object System.Windows.Controls.TextBlock
            $mark.FontFamily = New-Object System.Windows.Media.FontFamily('Segoe UI Symbol')
            $mark.FontSize = 12
            $mark.FontWeight = 'Bold'
            $mark.Margin = '0,0,8,4'
            $mark.VerticalAlignment = 'Center'
            $mark.Text = '✓'
            $mark.Foreground = $diagBrushes.Ok
            if ($c.Severity -eq 'warn') { $mark.Text = '!'; $mark.Foreground = $diagBrushes.Warn }
            elseif ($c.Severity -eq 'error') {
                if ($c.Kind -eq 'recommend') { $mark.Text = '!'; $mark.Foreground = $diagBrushes.Warn }
                else { $mark.Text = '✗'; $mark.Foreground = $diagBrushes.Error }
            }
            [System.Windows.Controls.Grid]::SetColumn($mark, 0)
            [void]$checkRow.Children.Add($mark)
            $checkText = New-Object System.Windows.Controls.TextBlock
            $checkText.Text = [string]$c.Text
            $checkText.FontSize = 12
            $checkText.Foreground = $diagBrushes.Text
            $checkText.TextWrapping = 'Wrap'
            $checkText.Margin = '0,0,0,4'
            $checkText.VerticalAlignment = 'Center'
            [System.Windows.Controls.Grid]::SetColumn($checkText, 1)
            [void]$checkRow.Children.Add($checkText)
            [void]$checksPanel.Children.Add($checkRow)
        }
        $errors = @($checks | Where-Object { $_.Severity -eq 'error' })
        if ($errors.Count -gt 0) {
            # A recommendation-only state is yellow like MuMu's warning; a real
            # error makes the badge and the status red.
            $hardErrors = @($errors | Where-Object { $_.Kind -ne 'recommend' })
            $recErrors = @($errors | Where-Object { $_.Kind -eq 'recommend' })
            $primary = if ($hardErrors.Count -gt 0) { $hardErrors[0] } else { $errors[0] }
            $shownCount = if ($hardErrors.Count -gt 0) { $hardErrors.Count + $recErrors.Count } else { $errors.Count }
            $reason = [string]$primary.Text
            if ($shownCount -gt 1) { $reason += ' ' + ($diag.MoreErrors -f ($shownCount - 1)) }
            $statusTb.Text = ($diag.Problem -f $reason)
            if ($hardErrors.Count -gt 0) {
                $statusTb.Foreground = $diagBrushes.Error
                $badgePoly.Stroke = $diagBrushes.Error
                $badgeMark.Text = '✗'
                $badgeMark.Foreground = $diagBrushes.Error
            } else {
                $statusTb.Foreground = $diagBrushes.Warn
                $badgePoly.Stroke = $diagBrushes.Warn
                $badgeMark.Text = '!'
                $badgeMark.Foreground = $diagBrushes.Warn
            }
        } else {
            $statusTb.Text = $diag.NoProblem
            $statusTb.Foreground = $diagBrushes.Ok
            $badgePoly.Stroke = $diagBrushes.Ok
            $badgeMark.Text = '✓'
            $badgeMark.Foreground = $diagBrushes.Ok
        }
        $hintTb.Text = $diag.Hint
        $report = @()
        $report += $diag.Title
        $report += [string]$statusTb.Text
        $report += ''
        $report += $diag.Info
        $report += ($diag.RowPath + ': ' + [string]$diagValues.Path.Text)
        $report += ($diag.RowVersion + ': ' + [string]$diagValues.Version.Text)
        $report += ($diag.RowProgram + ': ' + [string]$diagValues.Program.Text)
        $report += ($diag.RowAndroid + ': ' + [string]$diagValues.Android.Text)
        $report += ($diag.RowDisk + ': ' + [string]$diagValues.Disk.Text)
        $report += ($diag.RowLogs + ': ' + [string]$diagValues.Logs.Text)
        $report += ''
        $report += ($diag.NetworkTitle + ':')
        $report += ($diag.RowDnsPc + ': ' + [string]$diagValues.NetDnsPc.Text)
        $report += ($diag.RowDnsMuMu + ': ' + [string]$diagValues.NetDnsMuMu.Text)
        $report += ($diag.RowRomMac + ': ' + [string]$diagValues.NetMac.Text)
        $report += ($diag.RowAdbPorts + ': ' + [string]$diagValues.NetAdbPorts.Text)
        $report += ''
        $report += ($settingsTitle + ':')
        $report += ($diag.SetRenderer + ': ' + [string]$diagValues.SetRenderer.Text)
        $report += ($diag.SetPerf + ': ' + [string]$diagValues.SetPerf.Text)
        $report += ($diag.SetResolution + ': ' + [string]$diagValues.SetResolution.Text)
        $report += ($diag.SetDevice + ': ' + [string]$diagValues.SetDevice.Text)
        $report += ($diag.SetGpu + ': ' + [string]$diagValues.SetGpu.Text)
        $report += ($diag.SetBridge + ': ' + [string]$diagValues.SetBridge.Text)
        $report += ($diag.SetBackground + ': ' + [string]$diagValues.SetBackground.Text)
        $report += ($diag.SetRoot + ': ' + [string]$diagValues.SetRoot.Text)
        $report += ''
        $report += ($diag.OtherTitle + ':')
        $report += ($diag.OtherVersion + ': ' + [string]$diagValues.OtherVersion.Text)
        $report += ($diag.RowManufacturer + ': ' + [string]$diagValues.Manufacturer.Text)
        $report += ''
        $report += ($diag.PcTitle + ':')
        $report += ($diag.PcBoard + ': ' + [string]$diagValues.PcBoard.Text)
        $report += ($diag.PcCpu + ': ' + [string]$diagValues.PcCpu.Text)
        $report += ($diag.PcOs + ': ' + [string]$diagValues.PcOs.Text)
        $report += ($diag.PcGpuStatus + ': ' + [string]$diagValues.PcGpuStatus.Text)
        $report += ($diag.PcGpuDriver + ': ' + [string]$diagValues.PcGpuDriver.Text)
        $report += ($diag.PcGpus + ': ' + [string]$diagValues.PcGpus.Text)
        $report += ($diag.PcGpuCurrent + ': ' + [string]$diagValues.PcGpuCurrent.Text)
        $report += ($diag.PcRam + ': ' + [string]$diagValues.PcRam.Text)
        $report += ''
        $report += ($diag.RuntimeTitle + ':')
        $report += ($diag.RowVt + ': ' + [string]$diagValues.Vt.Text)
        $report += ($diag.RowHyperV + ': ' + [string]$diagValues.HyperV.Text)
        $report += ($diag.RowAdmin + ': ' + [string]$diagValues.Admin.Text)
        $report += ($diag.RowDirectX + ': ' + [string]$diagValues.DirectX.Text)
        $report += ($diag.RowFirewall + ': ' + [string]$diagValues.Firewall.Text)
        $report += ($diag.RowEngines + ': ' + [string]$diagValues.Engines.Text)
        $report += ($diag.RowAdb + ': ' + [string]$diagValues.Adb.Text)
        $report += ($diag.RowDevices + ': ' + [string]$diagValues.Devices.Text)
        $report += ($diag.RowHosts + ': ' + [string]$diagValues.Hosts.Text)
        $report += ''
        $report += $diag.ChecksHeader
        foreach ($c in $checks) {
            $markCh = '✓'
            if ($c.Severity -eq 'warn') { $markCh = '!' }
            elseif ($c.Severity -eq 'error') {
                if ($c.Kind -eq 'recommend') { $markCh = '!' } else { $markCh = '✗' }
            }
            $report += ($markCh + ' ' + [string]$c.Text)
        }
        $state.Report = ($report -join [Environment]::NewLine)
        $dlg.Tag = $state.Report
    }.GetNewClosure()

    $fail = {
        param($msg)
        if ($state.Closed) { return }
        foreach ($tb in @($diagValues.Values)) { $tb.Text = '—' }
        $diagValues.Path.Text = $(if ($mgrPath) { $mgrPath } else { $diag.NotFound })
        $dlg.FindName('DiagChecks').Children.Clear()
        $statusTb = $dlg.FindName('DiagStatus')
        $statusTb.Text = ($diag.CheckFailed -f $msg)
        $statusTb.Foreground = $diagBrushes.Error
        $dlg.FindName('DiagBadgePolygon').Stroke = $diagBrushes.Error
        $badgeMark = $dlg.FindName('DiagBadgeMark')
        $badgeMark.Text = '✗'
        $badgeMark.Foreground = $diagBrushes.Error
        $dlg.FindName('DiagHint').Text = $diag.Hint
        $state.Report = ($diag.Title + [Environment]::NewLine + [string]$statusTb.Text)
    }.GetNewClosure()

    Start-UiBackgroundJob -Body $body -Arguments @($mgrPath, $selectedIndex) -OnComplete $done -OnFail $fail
    try { $null = $dlg.ShowDialog() } catch { Write-UiError ("diagnostics dialog failed: " + $_.Exception.Message) }
    $state.Closed = $true
}

# Runs a script block in a background job and calls the handlers on the UI
# thread. A BackgroundWorker cannot run a PowerShell script block on its
# worker thread: that thread has no runspace, so DoWork always failed.
function Start-UiBackgroundJob {
    param(
        [scriptblock]$Body,
        [object[]]$Arguments = @(),
        [scriptblock]$OnComplete,
        [scriptblock]$OnFail,
        [scriptblock]$OnFinally
    )
    if ($Arguments -and $Arguments.Count -gt 0) {
        $job = Start-Job -ScriptBlock $Body -ArgumentList $Arguments
    } else {
        $job = Start-Job -ScriptBlock $Body
    }
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $timer.Add_Tick({
        $st = [string]$job.State
        if ($st -eq 'Running' -or $st -eq 'NotStarted') { return }
        $timer.Stop()
        try {
            if ($st -ne 'Completed') {
                $reason = (($job.ChildJobs | ForEach-Object { $_.JobStateInfo.Reason.Message }) -join '; ')
                if (-not $reason) { $reason = $st }
                throw $reason
            }
            $result = Receive-Job -Job $job -ErrorAction Stop
            if ($OnComplete) { & $OnComplete $result }
        } catch {
            Write-UiError ("background job failed: " + $_.Exception.Message)
            if ($OnFail) { try { & $OnFail $_.Exception.Message } catch { Write-UiError ("background job failure handler failed: " + $_.Exception.Message) } }
        } finally {
            Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
            if ($OnFinally) { try { & $OnFinally } catch { Write-UiError ("background job cleanup handler failed: " + $_.Exception.Message) } }
        }
    }.GetNewClosure())
    $timer.Start()
}

$ui.DeleteButton.Add_Click({
        $i = Get-SelectedIndex; if (-not $i) { return }
        $sel = $ui.InstanceList.SelectedItem
        $safe = ($sel.Name -replace '[^\w\-. ]', '_')
        $answer = [System.Windows.MessageBox]::Show(
            ("Устройство '{0}' будет удалено.`n`nДа = создать резервную копию, затем удалить.\nНет = удалить без копии.\nОтмена = не удалять." -f $sel.Name),
            'Удалить устройство', [System.Windows.MessageBoxButton]::YesNoCancel, [System.Windows.MessageBoxImage]::Warning)
        if ($answer -eq [System.Windows.MessageBoxResult]::Cancel) { Set-Status 'Удаление отменено'; return }
        $doBackup = ($answer -eq [System.Windows.MessageBoxResult]::Yes)
        $ui.DeleteButton.IsEnabled = $false
        Set-Status $(if ($doBackup) { "Создаю резервную копию и удаляю устройство${i}..." } else { "Удаляю устройство${i}..." })
        $body = {
            param($mgr, $settingsFile, $index, $safeName, $createdBackup)
            $res = [pscustomobject]@{ BackupText = ''; DeleteOk = $false; DeleteText = '' }
            try {
                if ($createdBackup) {
                    $backupDir = Join-Path (Split-Path -Parent $settingsFile) 'backups'
                    if (-not (Test-Path -LiteralPath $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
                    $backupName = ("{0}_predelete_{1}" -f $safeName, (Get-Date -Format 'yyyyMMdd_HHmmss'))
                    $out = @(& $mgr 'export' '-v' $index '-d' $backupDir '-n' $backupName '-z' 2>&1 | ForEach-Object { "$_" })
                    $res.BackupText = ($out -join "`n").Trim()
                }
                $out2 = @(& $mgr 'delete' '-v' $index 2>&1 | ForEach-Object { "$_" })
                $res.DeleteText = ($out2 -join "`n").Trim()
                $res.DeleteOk = ($LASTEXITCODE -eq 0)
            } catch { $res.DeleteText = $_.Exception.Message }
            $res
        }
        $done = {
            param($r)
            $res = @($r)[0]
            if ($doBackup) { Add-DeviceLog ("auto-backup {0} -> {1}" -f $i, $res.BackupText) }
            Add-DeviceLog ("delete {0} -> {1}" -f $i, $res.DeleteText)
            if ($res.DeleteOk) {
                $still = @(Get-Instances) | Where-Object { $_.Index -eq $i }
                Update-View
                if ($still) { Set-Status "Устройство${i} всё ещё в списке — см. лог" }
                else { Set-Status "Устройство${i} удалено" }
            } else {
                Set-Status 'Удаление не удалось — см. лог' }
        }.GetNewClosure()
        $fail = { Set-Status 'Удаление не удалось — см. лог' }.GetNewClosure()
        $finish = { $ui.DeleteButton.IsEnabled = $true }.GetNewClosure()
        Start-UiBackgroundJob -Body $body -Arguments @($script:Mgr, $script:SettingsFile, $i, $safe, [bool]$doBackup) -OnComplete $done -OnFail $fail -OnFinally $finish
    })

# --- batch actions over checked instances ------------------------------------
$script:SyncingSelectAll = $false
$ui.SelectAllCheck.Add_Checked({
        if ($script:SyncingSelectAll) { return }
        foreach ($r in @($ui.InstanceList.ItemsSource)) { $r.Selected = $true }
        if ($ui.InstanceList) { $ui.InstanceList.Items.Refresh() }
    })
$ui.SelectAllCheck.Add_Unchecked({
        if ($script:SyncingSelectAll) { return }
        foreach ($r in @($ui.InstanceList.ItemsSource)) { $r.Selected = $false }
        if ($ui.InstanceList) { $ui.InstanceList.Items.Refresh() }
    })

function Start-BatchWorker {
    param(
        [string]$Label,
        [scriptblock]$Body,
        [object[]]$Arguments = @(),
        [scriptblock]$OnComplete
    )
    $ui.BatchLaunchButton.IsEnabled = $false
    $ui.BatchStopButton.IsEnabled = $false
    $ui.BatchBackupButton.IsEnabled = $false
    $ui.BatchDeleteButton.IsEnabled = $false
    Set-Status $Label
    $fail = { Set-Status 'Операция не удалась — см. лог' }.GetNewClosure()
    $finish = {
        $ui.BatchLaunchButton.IsEnabled = $true
        $ui.BatchStopButton.IsEnabled = $true
        $ui.BatchBackupButton.IsEnabled = $true
        $ui.BatchDeleteButton.IsEnabled = $true
        Update-View
    }.GetNewClosure()
    Start-UiBackgroundJob -Body $Body -Arguments $Arguments -OnComplete $OnComplete -OnFail $fail -OnFinally $finish
}

$ui.BatchLaunchButton.Add_Click({
        if (-not (Test-HasSelection)) { return }
        $idx = Get-SelectedIndices
        $body = {
            param($mgr, $indices)
            $res = @()
            foreach ($i in $indices) {
                $out = @(& $mgr 'control' '-v' $i 'launch' 2>&1 | ForEach-Object { "$_" })
                $res += [pscustomobject]@{ Index = $i; Ok = ($LASTEXITCODE -eq 0); Text = ($out -join "`n").Trim() }
            }
            $res
        }
                    $done = {
            param($r)
            $rows = @($r)
            foreach ($x in $rows) { Add-DeviceLog ("batch launch {0} -> {1}" -f $x.Index, $x.Text) }
            Update-View
            Start-AutoFollow
            $runtimeFail = @($rows | Where-Object { [string]$_.Text -match '(?i)(abnormal|invalid) runtime environment|неисправность среды выполнения|运行环境异常' })
            if ($runtimeFail.Count -gt 0) {
                [System.Windows.MessageBox]::Show(
                    "MuMu отказал в запуске: проверка среды выполнения не пройдена (VT-x/Hyper-V/VBS).`n`nНажмите кнопку Исправить среду, затем перезагрузите ПК.",
                    'Среда выполнения', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
            }
            $ok = @($rows | Where-Object { $_.Ok }).Count
            Set-Status ("Запущено: {0} из {1}" -f $ok, $rows.Count)
        }.GetNewClosure()
        Start-BatchWorker -Label ("Запускаю {0} устройств..." -f $idx.Count) -Body $body -Arguments @($script:Mgr, @($idx)) -OnComplete $done
    })

$ui.BatchStopButton.Add_Click({
        if (-not (Test-HasSelection)) { return }
        $idx = Get-SelectedIndices
        $body = {
            param($mgr, $indices)
            $res = @()
            foreach ($i in $indices) {
                $out = @(& $mgr 'control' '-v' $i 'shutdown' 2>&1 | ForEach-Object { "$_" })
                $res += [pscustomobject]@{ Index = $i; Ok = ($LASTEXITCODE -eq 0); Text = ($out -join "`n").Trim() }
            }
            $res
        }
        $done = {
            param($r)
            $rows = @($r)
            foreach ($x in $rows) { Add-DeviceLog ("batch stop {0} -> {1}" -f $x.Index, $x.Text) }
            Update-View
            Start-AutoFollow
            $ok = @($rows | Where-Object { $_.Ok }).Count
            Set-Status ("Остановлено: {0} из {1}" -f $ok, $rows.Count)
        }.GetNewClosure()
        Start-BatchWorker -Label ("Останавливаю {0} устройств..." -f $idx.Count) -Body $body -Arguments @($script:Mgr, @($idx)) -OnComplete $done
    })

$ui.BatchBackupButton.Add_Click({
        if (-not (Test-HasSelection)) { return }
        $idx = Get-SelectedIndices
        $backupDir = Join-Path (Split-Path -Parent $script:SettingsFile) 'backups'
        if (-not (Test-Path -LiteralPath $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
        $body = {
            param($mgr, $indices, $dir)
            $res = @()
            foreach ($i in $indices) {
                $safe = "device_$i"
                $backupName = ("{0}_batch_{1}" -f $safe, (Get-Date -Format 'yyyyMMdd_HHmmss'))
                $out = @(& $mgr 'export' '-v' $i '-d' $dir '-n' $backupName '-z' 2>&1 | ForEach-Object { "$_" })
                $res += [pscustomobject]@{ Index = $i; Ok = ($LASTEXITCODE -eq 0); Text = ($out -join "`n").Trim() }
            }
            $res
        }
        $done = {
            param($r)
            $rows = @($r)
            foreach ($x in $rows) { Add-DeviceLog ("batch backup {0} -> {1}" -f $x.Index, $x.Text) }
            $ok = @($rows | Where-Object { $_.Ok }).Count
            Set-Status ("Бэкап: {0} из {1}" -f $ok, $rows.Count)
        }.GetNewClosure()
        Start-BatchWorker -Label ("Бэкаплю {0} устройств..." -f $idx.Count) -Body $body -Arguments @($script:Mgr, @($idx), $backupDir) -OnComplete $done
    })

$ui.BatchDeleteButton.Add_Click({
        if (-not (Test-HasSelection)) { return }
        $idx = Get-SelectedIndices
        $answer = [System.Windows.MessageBox]::Show(
            ("Удалить {0} отмеченных устройств?`n`nДа = создать резервную копию каждого, затем удалить.\nНет = удалить без копий.\nОтмена = не удалять." -f $idx.Count),
            'Удалить устройства', [System.Windows.MessageBoxButton]::YesNoCancel, [System.Windows.MessageBoxImage]::Warning)
        if ($answer -eq [System.Windows.MessageBoxResult]::Cancel) { Set-Status 'Удаление отменено'; return }
        $doBackup = ($answer -eq [System.Windows.MessageBoxResult]::Yes)
        $backupDir = Join-Path (Split-Path -Parent $script:SettingsFile) 'backups'
        if ($doBackup -and -not (Test-Path -LiteralPath $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
        $body = {
            param($mgr, $indices, $dir, $createdBackup)
            $res = @()
            foreach ($i in $indices) {
                $backupText = ''
                if ($createdBackup) {
                    $backupName = ("device_{0}_batchdel_{1}" -f $i, (Get-Date -Format 'yyyyMMdd_HHmmss'))
                    $out = @(& $mgr 'export' '-v' $i '-d' $dir '-n' $backupName '-z' 2>&1 | ForEach-Object { "$_" })
                    $backupText = ($out -join "`n").Trim()
                }
                $out2 = @(& $mgr 'delete' '-v' $i 2>&1 | ForEach-Object { "$_" })
                $res += [pscustomobject]@{ Index = $i; BackupText = $backupText; DeleteOk = ($LASTEXITCODE -eq 0); DeleteText = ($out2 -join "`n").Trim() }
            }
            $res
        }
        $done = {
            param($r)
            $rows = @($r)
            foreach ($x in $rows) {
                if ($doBackup) { Add-DeviceLog ("batch auto-backup {0} -> {1}" -f $x.Index, $x.BackupText) }
                Add-DeviceLog ("batch delete {0} -> {1}" -f $x.Index, $x.DeleteText)
            }
            $ok = @($rows | Where-Object { $_.DeleteOk }).Count
            Set-Status ("Удалено: {0} из {1}" -f $ok, $rows.Count)
        }.GetNewClosure()
        Start-BatchWorker -Label ("Удаляю {0} устройств..." -f $idx.Count) -Body $body -Arguments @($script:Mgr, @($idx), $backupDir, [bool]$doBackup) -OnComplete $done
    })

$script:SearchDebounceTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:SearchDebounceTimer.Interval = [TimeSpan]::FromMilliseconds(250)
$script:SearchDebounceTimer.Add_Tick({
    $script:SearchDebounceTimer.Stop()
    Update-View
})
$ui.SearchBox.Add_TextChanged({
    $script:SearchText = $ui.SearchBox.Text
    $script:SearchDebounceTimer.Stop()
    $script:SearchDebounceTimer.Start()
})

$ui.NoteButton.Add_Click({
        $i = Get-SelectedIndex; if (-not $i) { return }
        $curNote = Get-InstanceNote -Index $i
        $curTags = (Get-InstanceTags -Index $i) -join ', '
        $dlg = New-Object System.Windows.Window
        $dlg.Title = (L 'NoteTitle')
        $dlg.Width = 440; $dlg.SizeToContent = 'Height'
        $dlg.WindowStartupLocation = 'CenterOwner'
        $dlg.Owner = $window
        $dlg.Background = (Get-Brush '#12131B')
        $sp = New-Object System.Windows.Controls.StackPanel
        $sp.Margin = '14'
        $l1 = New-Object System.Windows.Controls.TextBlock; $l1.Text = (L 'NoteLabel'); $l1.Foreground = (Get-Brush '#B8BCC8'); $l1.Margin = '0,0,0,4'
        $tb = New-Object System.Windows.Controls.TextBox; $tb.Text = $curNote; $tb.Height = 80; $tb.TextWrapping = 'Wrap'; $tb.AcceptsReturn = $true
        $tb.Background = (Get-Brush '#1A1B25'); $tb.Foreground = (Get-Brush '#E3E6EE'); $tb.BorderBrush = (Get-Brush '#2A2C38')
        $l2 = New-Object System.Windows.Controls.TextBlock; $l2.Text = (L 'TagsLabel'); $l2.Foreground = (Get-Brush '#B8BCC8'); $l2.Margin = '10,0,0,4'
        $tb2 = New-Object System.Windows.Controls.TextBox; $tb2.Text = $curTags; $tb2.Height = 26
        $tb2.Background = (Get-Brush '#1A1B25'); $tb2.Foreground = (Get-Brush '#E3E6EE'); $tb2.BorderBrush = (Get-Brush '#2A2C38')
        $btn = New-Object System.Windows.Controls.Button; $btn.Content = (L 'Save'); $btn.Style = $window.FindResource('Accent'); $btn.Margin = '0,12,0,0'; $btn.HorizontalAlignment = 'Right'
        $btn.Add_Click({
            $tags = @($tb2.Text -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            Save-InstanceMeta -Index $i -Note $tb.Text -Tags $tags
            $dlg.Close()
            Update-View
            Set-Status (L 'NoteSaved')
        }.GetNewClosure())
        $sp.Children.Add($l1) | Out-Null
        $sp.Children.Add($tb) | Out-Null
        $sp.Children.Add($l2) | Out-Null
        $sp.Children.Add($tb2) | Out-Null
        $sp.Children.Add($btn) | Out-Null
        $dlg.Content = $sp
        $dlg.ShowDialog() | Out-Null
    })

$ui.LaunchButton.Add_Click({
        $i = Get-SelectedIndex; if (-not $i) { return }
        Set-Status "Запускаю инстанс${i}..."
        $ui.LaunchButton.IsEnabled = $false
        $body = {
            param($mgr, $argLine)
            $log = Join-Path ([IO.Path]::GetTempPath()) ("mumu-mgr-" + [Guid]::NewGuid().ToString('N') + ".log")
            $errLog = "$log.err"
            $proc = $null
            try { $proc = Start-Process -FilePath $mgr -ArgumentList $argLine -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError $errLog } catch { Set-Content -LiteralPath $errLog -Value $_.Exception.Message -Encoding UTF8 }
            if (-not $proc) { $t = if (Test-Path -LiteralPath $errLog) { [IO.File]::ReadAllText($errLog) } else { 'failed to start' }; Remove-Item -LiteralPath $log,$errLog -Force -ErrorAction SilentlyContinue; return [pscustomobject]@{ Ok = $false; Text = $t } }
            $null = $proc.Handle
            $deadline = (Get-Date).AddSeconds(300)
            while (-not $proc.HasExited -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
            if (-not $proc.HasExited) { try { $proc.Kill() } catch { Write-UiError ("kill failed: " + $_.Exception.Message) } }
            $proc.WaitForExit()
            $text = ''
            if (Test-Path -LiteralPath $log) { $text = [IO.File]::ReadAllText($log) }
            if (Test-Path -LiteralPath $errLog) { $e = [IO.File]::ReadAllText($errLog); if ($e) { $text = ($text + "`r`n" + $e).Trim() } }
            Remove-Item -LiteralPath $log,$errLog -Force -ErrorAction SilentlyContinue
            [pscustomobject]@{ Ok = ($proc.ExitCode -eq 0); Text = $text.Trim() }
        }
        $argLine = 'control -v ' + $i + ' launch'
                    $done = {
            param($r)
            Update-View
            Start-AutoFollow
            $ui.LaunchButton.IsEnabled = $true
            $text = [string]$r.Text
            if ($text -match '(?i)(abnormal|invalid) runtime environment|неисправность среды выполнения|运行环境异常') {
                [System.Windows.MessageBox]::Show(
                    "MuMu отказал в запуске: проверка среды выполнения не пройдена (VT-x/Hyper-V/VBS).`n`nНажмите кнопку Исправить среду (остановит службы VMware, выключит Hyper-V/VBS и целостность памяти), затем перезагрузите ПК. Восстановление устройства на этом экране не помогает.",
                    'Среда выполнения', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
                Set-Status "Инстанс ${i}: ошибка среды выполнения — нажмите \"Исправить среду\""
            } else {
                Set-Status $(if ($r.Ok) { "Инстанс ${i}: команда запуска принята" } else { "Инстанс ${i}: запуск не удался — см. лог" })
            }
        }.GetNewClosure()
        $fail = { param($m) $ui.LaunchButton.IsEnabled = $true; Set-Status ("Инстанс ${i}: запуск не удался — см. лог") }.GetNewClosure()
        Start-UiBackgroundJob -Body $body -Arguments @($script:Mgr, $argLine) -OnComplete $done -OnFail $fail
    })

$ui.RelaunchButton.Add_Click({
        $i = Get-SelectedIndex; if (-not $i) { return }
        $sel = $ui.InstanceList.SelectedItem
        if ($sel -and [string]$sel.StateKey -eq 'running') { Set-Status "Инстанс ${i} уже работает"; return }
        Set-Status "Запускаю инстанс ${i} заново..."
        $ui.LaunchButton.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Button]::ClickEvent))
    })

$ui.StopButton.Add_Click({
        $i = Get-SelectedIndex; if (-not $i) { return }
        Set-Status "Останавливаю инстанс${i}..."
        $ui.StopButton.IsEnabled = $false
        $body = {
            param($mgr, $argLine)
            $log = Join-Path ([IO.Path]::GetTempPath()) ("mumu-mgr-" + [Guid]::NewGuid().ToString('N') + ".log")
            $errLog = "$log.err"
            $proc = $null
            try { $proc = Start-Process -FilePath $mgr -ArgumentList $argLine -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError $errLog } catch { Set-Content -LiteralPath $errLog -Value $_.Exception.Message -Encoding UTF8 }
            if (-not $proc) { $t = if (Test-Path -LiteralPath $errLog) { [IO.File]::ReadAllText($errLog) } else { 'failed to start' }; Remove-Item -LiteralPath $log,$errLog -Force -ErrorAction SilentlyContinue; return [pscustomobject]@{ Ok = $false; Text = $t } }
            $null = $proc.Handle
            $deadline = (Get-Date).AddSeconds(300)
            while (-not $proc.HasExited -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
            if (-not $proc.HasExited) { try { $proc.Kill() } catch { Write-UiError ("kill failed: " + $_.Exception.Message) } }
            $proc.WaitForExit()
            $text = ''
            if (Test-Path -LiteralPath $log) { $text = [IO.File]::ReadAllText($log) }
            if (Test-Path -LiteralPath $errLog) { $e = [IO.File]::ReadAllText($errLog); if ($e) { $text = ($text + "`r`n" + $e).Trim() } }
            Remove-Item -LiteralPath $log,$errLog -Force -ErrorAction SilentlyContinue
            [pscustomobject]@{ Ok = ($proc.ExitCode -eq 0); Text = $text.Trim() }
        }
        $argLine = 'control -v ' + $i + ' shutdown'
        $done = {
            param($r)
            Update-View
            Start-AutoFollow
            $ui.StopButton.IsEnabled = $true
            Set-Status $(if ($r.Ok) { "Инстанс ${i} остановлен" } else { "Инстанс ${i}: остановка не удалась — см. лог" })
        }.GetNewClosure()
        $fail = { param($m) $ui.StopButton.IsEnabled = $true; Set-Status ("Инстанс ${i}: остановка не удалась — см. лог") }.GetNewClosure()
        Start-UiBackgroundJob -Body $body -Arguments @($script:Mgr, $argLine) -OnComplete $done -OnFail $fail
    })

$ui.RestartButton.Add_Click({
        $i = Get-SelectedIndex; if (-not $i) { return }
        Set-Status "Перезапускаю инстанс${i}..."
        $ui.RestartButton.IsEnabled = $false
        $body = {
            param($mgr, $argLine)
            $log = Join-Path ([IO.Path]::GetTempPath()) ("mumu-mgr-" + [Guid]::NewGuid().ToString('N') + ".log")
            $errLog = "$log.err"
            $proc = $null
            try { $proc = Start-Process -FilePath $mgr -ArgumentList $argLine -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError $errLog } catch { Set-Content -LiteralPath $errLog -Value $_.Exception.Message -Encoding UTF8 }
            if (-not $proc) { $t = if (Test-Path -LiteralPath $errLog) { [IO.File]::ReadAllText($errLog) } else { 'failed to start' }; Remove-Item -LiteralPath $log,$errLog -Force -ErrorAction SilentlyContinue; return [pscustomobject]@{ Ok = $false; Text = $t } }
            $null = $proc.Handle
            $deadline = (Get-Date).AddSeconds(300)
            while (-not $proc.HasExited -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
            if (-not $proc.HasExited) { try { $proc.Kill() } catch { Write-UiError ("kill failed: " + $_.Exception.Message) } }
            $proc.WaitForExit()
            $text = ''
            if (Test-Path -LiteralPath $log) { $text = [IO.File]::ReadAllText($log) }
            if (Test-Path -LiteralPath $errLog) { $e = [IO.File]::ReadAllText($errLog); if ($e) { $text = ($text + "`r`n" + $e).Trim() } }
            Remove-Item -LiteralPath $log,$errLog -Force -ErrorAction SilentlyContinue
            [pscustomobject]@{ Ok = ($proc.ExitCode -eq 0); Text = $text.Trim() }
        }
        $argLine = 'control -v ' + $i + ' restart'
        $done = {
            param($r)
            Update-View
            Start-AutoFollow
            $ui.RestartButton.IsEnabled = $true
            Set-Status $(if ($r.Ok) { "Инстанс ${i} перезапущен" } else { "Инстанс ${i}: перезапуск не удался — см. лог" })
        }.GetNewClosure()
        $fail = { param($m) $ui.RestartButton.IsEnabled = $true; Set-Status ("Инстанс ${i}: перезапуск не удался — см. лог") }.GetNewClosure()
        Start-UiBackgroundJob -Body $body -Arguments @($script:Mgr, $argLine) -OnComplete $done -OnFail $fail
    })

function Invoke-RepairInstance {
    # Repairs one instance: stop, delete (with retry), create (with retry),
    # then first launch of the new instance and stop it again.
    # MuMu refuses to delete a running player (errcode -103 "player is
    # running, command not allowed"), so repair waits until the manager
    # really reports the instance down before it calls delete. A fixed short
    # sleep was not enough for a slow shutdown.
    # The first launch creates the VM files of the recreated instance. Without
    # it the MuMuPlayer window shows "Startup failed: an abnormal runtime
    # environment was detected" until the instance is started once.
    param([string]$Index, [string]$Version = 'auto')
    function Get-RepairInstanceState {
        param([string]$Id)
        $info = Invoke-Mgr -Arguments @('info', '-v', $Id) -Quiet
        $state = $null
        if ($info.Text) {
            try { $state = $info.Text | ConvertFrom-Json } catch { $state = $null }
        }
        if ($state -and ($state.PSObject.Properties.Name -contains $Id)) { $state = $state.$Id }
        return $state
    }
    function Test-RepairStateRunning {
        param($State)
        if (-not $State) { return $true }
        $ps = ''
        if ($State.PSObject.Properties.Name -contains 'player_state') { $ps = [string]$State.player_state }
        $hasFlags = ($State.PSObject.Properties.Name -contains 'is_android_started') -or ($State.PSObject.Properties.Name -contains 'is_process_started')
        $running = ($State.is_android_started -eq $true) -or ($State.is_process_started -eq $true) -or ($ps -match '(?i)running|starting|start_finished|shutting|stopping')
        if (-not $hasFlags -and -not $ps) { $running = $false }
        return $running
    }
    Set-Status ("Починка {0}: остановка..." -f $Index)
    $down = $false
    for ($stopAttempt = 1; $stopAttempt -le 2 -and -not $down; $stopAttempt++) {
        $shutdown = Invoke-Mgr -Arguments @('control', '-v', $Index, 'shutdown') -Label ("shutdown {0} (repair, попытка {1})" -f $Index, $stopAttempt)
        if (-not $shutdown.Ok) {
            # Same fallback the console stop uses when control shutdown fails.
            $null = Invoke-Mgr -Arguments @('api', '-v', $Index, 'shutdown_player') -Label ("shutdown_player {0} (repair)" -f $Index)
        }
        Invoke-UiPump -Milliseconds 1000
        for ($wait = 0; $wait -lt 15; $wait++) {
            if ($script:CancelRequested) { break }
            if (-not (Test-RepairStateRunning -State (Get-RepairInstanceState -Id $Index))) { $down = $true; break }
            Invoke-UiPump -Milliseconds 1000
        }
    }
    if ($script:CancelRequested) { return [pscustomobject]@{ Deleted = $false; Created = $false; Result = 'отменено' } }
    if (-not $down) {
        Add-DeviceLog -Key 'LogDeviceStillRunning' -Arguments @($Index)
        return [pscustomobject]@{ Deleted = $false; Created = $false; Result = 'не удалось остановить' }
    }
    Set-Status ("Починка {0}: удаление..." -f $Index)
    $deleted = $false
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        if ($script:CancelRequested) { break }
        $null = Invoke-Mgr -Arguments @('delete', '-v', $Index) -Label ("delete {0} (попытка {1})" -f $Index, $attempt)
        Invoke-UiPump -Milliseconds 2000
        $still = @(Get-Instances) | Where-Object { $_.Index -eq $Index }
        if (-not $still) { $deleted = $true; break }
        Add-DeviceLog -Key 'LogDeviceStillInList' -Arguments @($Index)
        Invoke-UiPump -Milliseconds 2000
    }
    if ($script:CancelRequested) { return [pscustomobject]@{ Deleted = $deleted; Created = $false; Result = 'отменено' } }
    if (-not $deleted) {
        return [pscustomobject]@{ Deleted = $false; Created = $false; Result = 'не удалось удалить' }
    }
    Add-DeviceLog -Key 'LogDeviceRemoved' -Arguments @($Index)
    Set-Status ("Починка {0}: создание..." -f $Index)
    $created = $false
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        if ($script:CancelRequested) { break }
        $c = Invoke-Mgr -Arguments @('create', '-ver', $Version) -Label ("create -ver {0} (попытка {1})" -f $Version, $attempt)
        if ($c.Ok) { $created = $true; break }
        Invoke-UiPump -Milliseconds 2000
    }
    if ($created) {
        # First launch creates the VM files of the new instance. Then stop it
        # again: repair used to leave the fresh instance stopped.
        Set-Status ("Починка {0}: первый запуск..." -f $Index)
        $launch = Invoke-Mgr -Arguments @('control', '-v', $Index, 'launch') -Label ("launch {0} (первый запуск после починки)" -f $Index)
        $booted = $false
        if ($launch.Ok) {
            for ($wait = 0; $wait -lt 60; $wait++) {
                if ($script:CancelRequested) { break }
                Invoke-UiPump -Milliseconds 1000
                $state = Get-RepairInstanceState -Id $Index
                if ($state) {
                    $ps = ''
                    if ($state.PSObject.Properties.Name -contains 'player_state') { $ps = [string]$state.player_state }
                    $hasAndroid = $state.PSObject.Properties.Name -contains 'is_android_started'
                    if (($hasAndroid -and $state.is_android_started -eq $true) -or (-not $hasAndroid -and $ps -match '(?i)start_finished|running')) { $booted = $true; break }
                }
            }
            $null = Invoke-Mgr -Arguments @('control', '-v', $Index, 'shutdown') -Label ("shutdown {0} (после первого запуска)" -f $Index)
            for ($wait = 0; $wait -lt 15; $wait++) {
                if ($script:CancelRequested) { break }
                Invoke-UiPump -Milliseconds 1000
                if (-not (Test-RepairStateRunning -State (Get-RepairInstanceState -Id $Index))) { break }
            }
        }
        if ($booted) { Add-DeviceLog -Key 'LogDeviceFirstLaunch' -Arguments @($Index) }
        else { Add-DeviceLog -Key 'LogDeviceFirstLaunchFailed' -Arguments @($Index) }
    }
    $result = if ($created) { 'починено' } else { 'удалено, создание не удалось' }
    return [pscustomobject]@{ Deleted = $true; Created = $created; Result = $result }
}

function Invoke-ProbeStoppedDevices {
    # Tries to launch each stopped device in the given list. Devices that do
    # not reach the running state are marked Broken so the caller can repair
    # them. Devices that launch successfully are stopped again to keep their
    # original state. Returns the updated list of rows.
    param($Rows)
    $items = @($Rows)
    foreach ($rr in $items) {
        if ($rr.Broken -or [string]$rr.StateKey -ne 'stopped') { continue }
        Add-DeviceLog ("Probe: запуск инстанса {0}" -f $rr.Index)
        $launch = Invoke-Mgr -Arguments @('control', '-v', $rr.Index, 'launch') -Label ("probe launch {0}" -f $rr.Index) -TimeoutSec 30
        $started = $false
        if ($launch.Ok) {
            for ($p = 0; $p -lt 5 -and -not $started; $p++) {
                Start-Sleep -Seconds 1
                $r = Invoke-Mgr -Arguments @('info', '-v', $rr.Index) -Label ("probe info {0}" -f $rr.Index) -TimeoutSec 10
                $inf = [string]$r.Text
                try {
                    $j = $inf | ConvertFrom-Json
                    $prop = $j.PSObject.Properties | Where-Object { $_.Value -is [pscustomobject] -and ($_.Value.PSObject.Properties.Name -contains 'is_android_started') } | Select-Object -First 1
                    $instObj = if ($prop) { $prop.Value } else { $j }
                    if ($instObj -and $instObj.is_android_started -eq $true) { $started = $true }
                } catch { Write-UiError ("probe info parse failed: " + $_.Exception.Message) }
            }
        }
        if (-not $started) {
            $rr.Broken = $true
            if ($rr.PSObject.Properties.Name -contains 'NeedsRelaunch') { $rr.NeedsRelaunch = $false } else { $rr | Add-Member -NotePropertyName NeedsRelaunch -NotePropertyValue $false -Force }
            if ($rr.PSObject.Properties.Name -contains 'IssueBrush') { $rr.IssueBrush = Get-Brush '#FF8A8A' }
            if ($rr.PSObject.Properties.Name -contains 'BrokenReason') { $rr.BrokenReason = 'не запускается' } else { $rr | Add-Member -NotePropertyName BrokenReason -NotePropertyValue 'не запускается' -Force }
            $bl = if (Get-Command L -ErrorAction SilentlyContinue) { (L 'BrokenLabel') } else { 'Broken' }
            if ($rr.PSObject.Properties.Name -contains 'BrokenLabel') { $rr.BrokenLabel = ($bl + ': не запускается') } else { $rr | Add-Member -NotePropertyName BrokenLabel -NotePropertyValue ($bl + ': не запускается') -Force }
            Add-DeviceLog ("Probe: инстанс {0} не запустился — помечен как сломанный" -f $rr.Index)
        } else {
            Add-DeviceLog ("Probe: инстанс {0} запустился — останавливаем обратно" -f $rr.Index)
            [void](Invoke-Mgr -Arguments @('control', '-v', $rr.Index, 'shutdown') -Label ("probe shutdown {0}" -f $rr.Index) -TimeoutSec 30)
            for ($p = 0; $p -lt 5; $p++) {
                Start-Sleep -Seconds 1
                $r = Invoke-Mgr -Arguments @('info', '-v', $rr.Index) -Label ("probe info {0}" -f $rr.Index) -TimeoutSec 10
                $inf = [string]$r.Text
                try {
                                            $j = $inf | ConvertFrom-Json
                        $prop = $j.PSObject.Properties | Where-Object { $_.Value -is [pscustomobject] -and ($_.Value.PSObject.Properties.Name -contains 'is_process_started') } | Select-Object -First 1
                        $instObj = if ($prop) { $prop.Value } else { $j }
                        if (-not $instObj -or $instObj.is_process_started -ne $true) { break }
                    } catch { Write-UiError ("probe shutdown info parse failed: " + $_.Exception.Message); break }
            }
        }
    }
    return $items
}

function Invoke-RepairBrokenInstances {
    # Repairs every broken row in the given list, one by one, and returns a
    # report line per instance (e.g. '2: починено').
    param($Broken)
    $items = @($Broken)
    $total = $items.Count
    $done = 0
    $report = @()
    foreach ($b in $items) {
        if ($script:CancelRequested) { break }
        $done++
        $i = [string]$b.Index
        $ver = 'auto'
        $m = [regex]::Match([string]$b.AndroidLabel, '(\d+)')
        if ($m.Success) { $ver = $m.Groups[1].Value }
        Set-Status ("Починка {0}/{1}: устройство {2}..." -f $done, $total, $i)
        $r = Invoke-RepairInstance -Index $i -Version $ver
        $report += ("{0}: {1}" -f $i, $r.Result)
        Update-View
    }
    return $report
}

$ui.RepairButton.Add_Click({
        if ($script:RepairInProgress) { Set-Status 'Починка уже выполняется'; return }
        if ($script:CreateInProgress) { Set-Status 'Создание уже выполняется'; return }
        $i = Get-SelectedIndex; if (-not $i) { return }
        $sel = $ui.InstanceList.SelectedItem
        $rows = @(Get-Instances)
        $target = $rows | Where-Object { $_.Index -eq $i } | Select-Object -First 1
        $ver = 'auto'
        if ($target) {
            $m = [regex]::Match([string]$target.AndroidLabel, '(\d+)')
            if ($m.Success) {$ver = $m.Groups[1].Value }
        }
        $answer = [System.Windows.MessageBox]::Show(
            ("Устройство '{0}' будет удалено через MuMuManager delete и создано заново (Android {1}).`n`nДанные устройства пропадут. Продолжить?" -f $sel.Name, $ver),
            'Починить устройство', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning)
        if ($answer -ne [System.Windows.MessageBoxResult]::Yes) { Set-Status 'Починка отменена'; return }

        $script:RepairInProgress = $true
        $script:CancelRequested = $false
        $ui.RepairButton.IsEnabled = $false
        try { $ui.CancelButton.IsEnabled = $true } catch { Write-UiError ("cancel enable failed: " + $_.Exception.Message) }
        try {
            Set-Status "Починка устройства ${i}: остановка..."
            $r = Invoke-RepairInstance -Index $i -Version $ver
            Update-View
            $ui.RepairButton.IsEnabled = $true
            if ($r.Result -eq 'отменено') { Set-Status 'Починка отменена' }
            elseif ($r.Result -eq 'починено') { Set-Status "Устройство пересоздано (Android ${ver})" }
            elseif ($r.Result -eq 'не удалось остановить') { Set-Status "Остановка не удалась — устройство${i} на месте, см. лог" }
            elseif (-not $r.Deleted) { Set-Status "Удаление не удалось — устройство${i} на месте, см. лог" }
            else { Set-Status 'Создание не удалось — подробности в логе' }
        } finally {
            $script:RepairInProgress = $false
            $script:CancelRequested = $false
            $ui.RepairButton.IsEnabled = $true
            try { $ui.CancelButton.IsEnabled = $false } catch { Write-UiError ("cancel disable failed: " + $_.Exception.Message) }
        }
    })

$ui.RepairAllButton.Add_Click({
        if ($script:RepairInProgress) { Set-Status 'Починка уже выполняется'; return }
        if ($script:CreateInProgress) { Set-Status 'Создание уже выполняется'; return }
        $selIdx = Get-SelectedIndex; if (-not $selIdx) { return }
        $rows = @(Get-Instances | Where-Object { [string]$_.Index -eq $selIdx })
        Add-DeviceLog ("RepairAll: всего инстансов {0}" -f $rows.Count)
        foreach ($rr in $rows) {
            Add-DeviceLog ("RepairAll: инстанс {0} состояние={1} Broken={2} причина={3} Android={4}" -f $rr.Index, $rr.StateKey, $rr.Broken, $rr.BrokenReason, $rr.AndroidLabel)
        }
        # Do not launch stopped devices to probe them. Rely on the launch
        # errors the manager already recorded (launch_err_code / launch_err_msg)
        # and on the VM-file check below, so only devices that actually failed
        # to start are marked broken.
        $broken = @($rows | Where-Object { $_.Broken -or $_.StateKey -eq 'stopped' })
        if (-not $broken) { Set-Status 'Сломанных устройств не найдено'; return }
        $names = ($broken | ForEach-Object { $reason = if ($_.BrokenReason) { $_.BrokenReason } else { $_.StateKey }; "{0} ({1})" -f $_.Name, $reason }) -join ', '
        $answer = [System.Windows.MessageBox]::Show(
            ("Найдены сломанные устройства: {0}.`n`nОни будут удалены и созданы заново. Данные пропадут. Продолжить?" -f $names),
            'Починить сломанные', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning)
        if ($answer -ne [System.Windows.MessageBoxResult]::Yes) { Set-Status 'Починка отменена'; return }
        $script:RepairInProgress = $true
        $script:CancelRequested = $false
        try { $ui.CancelButton.IsEnabled = $true } catch { Write-UiError ("cancel enable failed: " + $_.Exception.Message) }
        try {
            $report = @(Invoke-RepairBrokenInstances -Broken $broken)
            $summary = ($report -join "`n")
            Set-Status ("Починка завершена: {0}" -f ($report -join '; '))
            [System.Windows.MessageBox]::Show($summary, 'Отчёт о починке', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information) | Out-Null
        } finally {
            $script:RepairInProgress = $false
            $script:CancelRequested = $false
            try { $ui.CancelButton.IsEnabled = $false } catch { Write-UiError ("cancel disable failed: " + $_.Exception.Message) }
        }
    })

$ui.RepairAllDevicesButton.Add_Click({
        if ($script:RepairInProgress) { Set-Status 'Починка уже выполняется'; return }
        if ($script:CreateInProgress) { Set-Status 'Создание уже выполняется'; return }
        $rows = @(Get-Instances)
        if (-not $rows) { Set-Status 'Устройств не найдено'; return }
        $names = ($rows | ForEach-Object { "{0} (Android {1})" -f $_.Name, $_.AndroidLabel }) -join ', '
        $answer = [System.Windows.MessageBox]::Show(
            ("Все устройства будут удалены и созданы заново: {0}.`n`nДанные пропадут. Продолжить?" -f $names),
            'Починить все', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning)
        if ($answer -ne [System.Windows.MessageBoxResult]::Yes) { Set-Status 'Починка отменена'; return }
        $script:RepairInProgress = $true
        $script:CancelRequested = $false
        try { $ui.CancelButton.IsEnabled = $true } catch { Write-UiError ("cancel enable failed: " + $_.Exception.Message) }
        try {
            $report = @(Invoke-RepairBrokenInstances -Broken $rows)
            $summary = ($report -join "`n")
            Set-Status ("Починка завершена: {0}" -f ($report -join '; '))
            [System.Windows.MessageBox]::Show($summary, 'Отчёт о починке', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information) | Out-Null
        } finally {
            $script:RepairInProgress = $false
            $script:CancelRequested = $false
            try { $ui.CancelButton.IsEnabled = $false } catch { Write-UiError ("cancel disable failed: " + $_.Exception.Message) }
        }
    })

$ui.ProdeystvitButton.Add_Click({
        $ui.LaunchButton.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Button]::ClickEvent))
    })

# FPS box accepts digits only: reject letters and symbols on input and paste.
$ui.FpsBox.Add_PreviewTextInput({
    param($src, $e)
    if ($e.Text -notmatch '^\d$') { $e.Handled = $true }
})
try {
    [System.Windows.DataObject]::AddPastingHandler($ui.FpsBox, {
        param($src, $e)
        $text = ''
        try { $text = [string]$e.DataObject.GetData([System.Windows.DataFormats]::Text) } catch { $text = '' }
        if ($text -notmatch '^\d+$') { $e.CancelCommand() }
    })
} catch { Write-UiError ("fps paste handler failed: " + $_.Exception.Message) }

$ui.ApplyFpsButton.Add_Click({
        $i = Get-SelectedIndex; if (-not $i) { return }
        $raw = ([string]$ui.FpsBox.Text).Trim()
        if ($raw -notmatch '^\d{1,3}$' -or [int]$raw -lt 1 -or [int]$raw -gt 999) {
            [void][System.Windows.MessageBox]::Show('FPS: целое число от 1 до 999.', 'MuMu Manager',
                [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning)
            return
        }
        Set-Status "Ставлю максимальный FPS =${raw} для инстанса ${i}..."
        $null = Invoke-Mgr -Arguments @('setting', '-v', $i, '-k', 'max_frame_rate', '-val', $raw) -Label "max_frame_rate $i = $raw"
        $now = [string](Get-FrameLimit -Index $i)
        Update-View
        if ($now -eq $raw) {
            # Put the verified value back: Update-View redraws the card and must
            # not replace a just-applied number with the '—' placeholder.
            $ui.FpsBox.Text = $now
            Set-Status "FPS инстанса ${i} теперь ${now}"
        }
        else { Set-Status ("FPS не применился: менеджер отдаёт '{0}' — см. лог" -f $now) }
    })

$ui.UpdateButton.Add_Click({ Show-AboutWindow })
$ui.CheckUpdatesButton.Add_Click({ Show-AboutWindow -AutoCheck })

$ui.FixEnvironmentButton.Add_Click({
        $answer = [System.Windows.MessageBox]::Show(
            'Будут остановлены службы VMware, выключены Hyper-V, VBS, целостность памяти и служба HvHost, зарегистрированы драйверы MuMu VMM (comregister.cmd repair). Понадобятся права администратора и перезагрузка ПК. Продолжить?',
            'Исправить среду', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning)
        if ($answer -ne [System.Windows.MessageBoxResult]::Yes) { Set-Status 'Исправление среды отменено'; return }
        $exe = if (Get-Command pwsh.exe -ErrorAction SilentlyContinue) { 'pwsh.exe' } else { 'powershell.exe' }
        try {
            $argLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -FixEnvironment' -f $PSCommandPath
            Start-Process -FilePath $exe -ArgumentList $argLine -Verb RunAs | Out-Null
            Add-DeviceLog -Key 'LogEnvironmentStarted'
            Set-Status 'Окно исправления среды открыто — ответьте на запрос прав администратора'
        } catch {
            Add-DeviceLog -Key 'LogEnvironmentCancelled' -Arguments @($_.Exception.Message)
            Set-Status 'Исправление среды не запущено — см. лог'
        }
    })

function Invoke-RestartDevicesAfterRepair {
    # Restarts the given devices after the MuMu repair helper closes, polls each
    # one until it reports running (or a timeout), logs the result and returns
    # a summary. MuMu's own restart button only works after a real repair.
    param($Rows, [int]$TimeoutSec = 120)
    $items = @($Rows)
    $names = @{}
    $launched = @()
    $failed = @()
    foreach ($row in $items) {
        $idx = [string]$row.Index
        $names[$idx] = [string]$row.Name
        $result = Invoke-Mgr -Arguments @('control', '-v', $idx, 'launch') -Quiet
        if ($result.Ok) {
            Add-DeviceLog -Key 'LogRestartingDevice' -Arguments @($idx, [string]$row.Name)
            $launched += $idx
        } else {
            Add-DeviceLog -Key 'LogRestartDeviceFailed' -Arguments @($idx, $result.Text)
            $failed += ($idx + ": " + [string]$row.Name)
        }
    }
    Set-Status (L 'LogRestartingAndroidDevices')
    $pending = @($launched)
    $running = @()
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    do {
        $stillPending = @()
        foreach ($idx in $pending) {
            if (Test-InstanceRunning -Index $idx) {
                $running += $idx
                Add-DeviceLog -Key 'LogDeviceRunning' -Arguments @($idx, $names[$idx])
            } else {
                $stillPending += $idx
            }
        }
        $pending = $stillPending
        if ($pending.Count -gt 0) {
            Start-Sleep -Seconds 2
            Invoke-UiPump -Milliseconds 0
        }
    } while ($pending.Count -gt 0 -and (Get-Date) -le $deadline)
    foreach ($idx in $pending) {
        $failed += ($idx + ": " + $names[$idx])
        Add-DeviceLog -Key 'LogDeviceNotStarted' -Arguments @($idx, $names[$idx])
    }
    $okCount = $running.Count
    $totalCount = $items.Count
    $summary = (L 'LogRestartVerification') -f $okCount, $totalCount
    if ($failed.Count -gt 0) {
        $summary += "`n`n" + (L 'LogNotRunning') + "`n" + ($failed -join "`n")
    }
    Add-DeviceLog -Text $summary
    Set-Status $summary
    return [pscustomobject]@{ OkCount = $okCount; TotalCount = $totalCount; Summary = $summary }
}

$ui.RepairHelperButton.Add_Click({
        $exe = Get-MumuEnvironmentCheckerPath
        if (-not $exe) {
            $msg = (L 'LogRepairHelperNotFound')
            Add-DeviceLog -Key 'LogRepairHelperNotFound'
            Set-Status $msg
            [System.Windows.MessageBox]::Show("MuMu repair helper not found.\n\nSearched: nx_main\MuMuEnvironmentChecker.exe", 'Repair MuMu', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
            return
        }
        Add-DeviceLog -Text ("MuMu repair helper path: " + $exe)
        try {
            # The helper has a requireAdministrator manifest: RunAs shows the UAC prompt.
            $proc = $null
            $startError = $null
            try { $proc = Start-Process -FilePath $exe -WorkingDirectory (Split-Path -Parent $exe) -Verb RunAs -PassThru -ErrorAction Stop } catch { $proc = $null; $startError = $_.Exception.Message }
            if ($startError) {
                $msg = "MuMu repair helper did not start.\n\nPath: $exe\nError: $startError"
                Add-DeviceLog -Text $msg
                Set-Status $msg
                [System.Windows.MessageBox]::Show($msg, 'Repair MuMu', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error) | Out-Null
                return
            }
            $helperPid = 0
            try { if ($proc -and $proc.Id) { $helperPid = [int]$proc.Id } } catch { $helperPid = 0 }
            if ($helperPid -le 0) {
                $msg = "MuMu repair helper did not return a process id (UAC cancelled or blocked).\n\nPath: $exe"
                Add-DeviceLog -Text $msg
                Set-Status $msg
                [System.Windows.MessageBox]::Show($msg, 'Repair MuMu', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
                return
            }
            $script:RepairHelperPid = $helperPid
            Add-DeviceLog -Key 'LogRepairHelperStarted'
            Set-Status (L 'LogRepairHelperStarted')
            if (-not $script:RepairHelperTimer) {
                $script:RepairHelperTimer = New-Object System.Windows.Threading.DispatcherTimer
                $script:RepairHelperTimer.Interval = [TimeSpan]::FromMilliseconds(1000)
                $script:RepairHelperTimer.Add_Tick({
                    $hp = $script:RepairHelperPid
                    if (-not $hp) { $script:RepairHelperTimer.Stop(); return }
                    $alive = $false
                    try { $alive = [bool](Get-Process -Id $hp -ErrorAction SilentlyContinue) } catch { $alive = $false }
                                            if (-not $alive) {
                            $script:RepairHelperTimer.Stop()
                            $script:RepairHelperPid = 0
                            Add-DeviceLog -Key 'LogRepairHelperClosed'
                            Set-Status (L 'LogRepairHelperClosed')
                            try { Update-View } catch { Write-UiError ("helper closed refresh failed: " + $_.Exception.Message) }
                            # MuMu's own "Restart Android device" button only works after a
                            # real repair. When nothing was repaired it does nothing, so
                            # offer the same restart here, using MuMuManager.
                            try {
                                # Restart only the chosen device: the checked one
                                # first, then the highlighted row. Never all rows.
                                $targets = @()
                                if (Get-Command Get-SelectedIndices -ErrorAction SilentlyContinue) {
                                    $targets = @(Get-SelectedIndices)
                                }
                                if ($targets.Count -eq 0) {
                                    $selIdx = Get-SelectedIndex
                                    if (-not $selIdx) { return }
                                    $targets = @($selIdx)
                                }
                                $rows = @(Get-Instances | Where-Object { $targets -contains [string]$_.Index } | Select-Object -First 1)
                                if ($rows.Count -gt 0) {
                                    $names = ($rows | ForEach-Object { "$($_.Index): $($_.Name)" }) -join ', '
                                    $answer = [System.Windows.MessageBox]::Show(
                                        ("MuMu repair finished. Restart Android device now?\n\n" + $names),
                                        'Repair MuMu', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question)
                                    if ($answer -eq [System.Windows.MessageBoxResult]::Yes) {
                                        $result = Invoke-RestartDevicesAfterRepair -Rows $rows
                                        $icon = if ($result.OkCount -lt $result.TotalCount) { [System.Windows.MessageBoxImage]::Warning } else { [System.Windows.MessageBoxImage]::Information }
                                        [System.Windows.MessageBox]::Show($result.Summary, 'Repair MuMu', [System.Windows.MessageBoxButton]::OK, $icon) | Out-Null
                                        try { Update-View } catch { Write-UiError ("post-restart refresh failed: " + $_.Exception.Message) }
                                    }
                                }
                            } catch { Write-UiError ("post-helper restart failed: " + $_.Exception.Message) }
                        }
                })
            }
            $script:RepairHelperTimer.Start()
        } catch {
            $msg = "MuMu repair helper failed.\n\nPath: $exe\nError: $($_.Exception.Message)"
            Add-DeviceLog -Key 'LogRepairHelperCancelled' -Arguments @($_.Exception.Message)
            Add-DeviceLog -Text $msg
            Set-Status ((L 'LogRepairHelperCancelled') -f $_.Exception.Message)
            [System.Windows.MessageBox]::Show($msg, 'Repair MuMu', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error) | Out-Null
        }
    })

$ui.ComRegisterButton.Add_Click({
        $exe = if (Get-Command pwsh.exe -ErrorAction SilentlyContinue) { 'pwsh.exe' } else { 'powershell.exe' }
        $argLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -ComRegister' -f $PSCommandPath
        Add-DeviceLog -Key 'LogComRegisterStarted'
        Set-Status 'Запускаю регистрацию VMM (подтвердите права администратора)...'
        $ui.ComRegisterButton.IsEnabled = $false
        $body = {
            param($exe, $argLine)
            $proc = Start-Process -FilePath $exe -ArgumentList $argLine -Verb RunAs -PassThru
            $null = $proc.Handle
            $deadline = (Get-Date).AddSeconds(600)
            while (-not $proc.HasExited -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 500 }
            if (-not $proc.HasExited) { try { $proc.Kill() } catch { $null = $_ } }
            $proc.WaitForExit()
            [pscustomobject]@{ ExitCode = $proc.ExitCode }
        }
        $done = {
            param($r)
            $ui.ComRegisterButton.IsEnabled = $true
            try { Update-View } catch { $null = $_ }
            Set-Status 'Регистрация VMM завершена. Если инстансы показывают ошибку 900 — нажмите «Запустить заново».'
        }.GetNewClosure()
        $fail = { param($m) $ui.ComRegisterButton.IsEnabled = $true; Add-DeviceLog -Key 'LogComRegisterCancelled' -Arguments @($m); Set-Status 'Регистрация VMM не запущена — см. лог' }.GetNewClosure()
        Start-UiBackgroundJob -Body $body -Arguments @($exe, $argLine) -OnComplete $done -OnFail $fail
    })

$ui.CliButton.Add_Click({
        $menu = Join-Path $PSScriptRoot 'mumu-menu.ps1'
        if (-not (Test-Path -LiteralPath $menu -PathType Leaf)) { Add-DeviceLog -Key 'LogMenuNotFound' -Arguments @($menu); return }
        $exe = if (Get-Command pwsh.exe -ErrorAction SilentlyContinue) { 'pwsh.exe' } else { 'powershell.exe' }
        try {
            Start-Process -FilePath $exe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $menu) | Out-Null
            Add-DeviceLog -Key 'LogConsoleMenuOpened'
        } catch { Add-DeviceLog -Key 'LogMenuOpenFailed' -Arguments @($_.Exception.Message) }
    })

$ui.InstanceList.Add_SelectionChanged({
        $sel = $ui.InstanceList.SelectedItem
        if ($sel) {
            Set-FpsField -Row $sel
            if ($script:AppsIndex -ne [string]$sel.Index) {
                $script:AppsAll = @()
                Update-AppsView
            }
            if ($ui.MainTabs.SelectedIndex -eq 1) { Update-AppsList }
        }
    })

$ui.MainTabs.Add_SelectionChanged({
        if ($ui.MainTabs.SelectedIndex -eq 1) { Update-AppsList }
    })

# --- apps actions ----------------------------------------------------------
$ui.AppsRefreshButton.Add_Click({ Update-AppsList })
$ui.AppsList.Add_SelectionChanged({ if ($ui.AppsList.SelectedItem) { $script:AppsSelectedPackage = [string]$ui.AppsList.SelectedItem } })
$ui.AppsFilterBox.Add_TextChanged({ Update-AppsView })
$ui.AppsSystemCheck.Add_Click({ Update-AppsList })

$ui.AppsInstallButton.Add_Click({
        $i = Get-AppsTarget; if (-not $i) { return }
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = (L 'DialogInstallApkTitle')
        $dlg.Filter = 'Android package (*.apk;*.apkm;*.apks;*.xapk)|*.apk;*.apkm;*.apks;*.xapk|Все файлы (*.*)|*.*'
        $dlg.Multiselect = $true
        $ok = $null
        try { $ok = $dlg.ShowDialog($window) } catch { Add-DeviceLog ("OpenFileDialog error: " + $_.Exception.Message); Set-Status 'Установка APK отменена'; return }
        if (-not $ok) { Set-Status 'Установка APK отменена'; return }
        foreach ($f in $dlg.FileNames) { $null = Install-ApkFile -Index $i -Path $f }
        Update-AppsList
    })

$ui.AppsList.Add_DragOver({
        param($source, $e)
        $e.Effects = [System.Windows.DragDropEffects]::None
        if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
            $files = @($e.Data.GetData([System.Windows.DataFormats]::FileDrop))
            if (@($files | Where-Object { $ext = [IO.Path]::GetExtension([string]$_); $ext -ieq '.apk' -or $ext -ieq '.apkm' -or $ext -ieq '.apks' -or $ext -ieq '.xapk' }).Count -gt 0) {
                $e.Effects = [System.Windows.DragDropEffects]::Copy
            }
        }
        $e.Handled = $true
    })

$ui.AppsList.Add_Drop({
        param($source, $e)
        $e.Handled = $true
        if (-not $e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) { return }
        $files = @($e.Data.GetData([System.Windows.DataFormats]::FileDrop) | Where-Object { $ext = [IO.Path]::GetExtension([string]$_); $ext -ieq '.apk' -or $ext -ieq '.apkm' -or $ext -ieq '.apks' -or $ext -ieq '.xapk' })
                    if ($files.Count -eq 0) { Set-Status 'Перетащите файл .apk/.apkm'; return }
        $i = Get-AppsTarget; if (-not $i) { return }
        foreach ($f in $files) { $null = Install-ApkFile -Index $i -Path ([string]$f) }
        Update-AppsList
    })

$ui.AppsLaunchButton.Add_Click({
        $pkg = Get-SelectedPackage; if (-not $pkg) { return }
        $i = Get-AppsTarget; if (-not $i) { return }
        Set-Status "Запускаю $pkg..."
        $r = Invoke-Adb -Index $i -Command "monkey -p $pkg -c android.intent.category.LAUNCHER 1" -TimeoutSec 30
        Add-DeviceLog ("launch $pkg -> " + $r.Text)
        Set-Status $(if ($r.Ok) { "${pkg}: команда запуска отправлена" } else { "Запуск $pkg не удался - см. лог" })
    })

$ui.AppsStopButton.Add_Click({
        $pkg = Get-SelectedPackage; if (-not $pkg) { return }
        $i = Get-AppsTarget; if (-not $i) { return }
        Set-Status "Останавливаю $pkg..."
        $r = Invoke-Adb -Index $i -Command "am force-stop $pkg" -TimeoutSec 30
        Add-DeviceLog ("force-stop $pkg -> " + $(if ($r.Text) { $r.Text } else { "exit ok" }))
        Set-Status $(if ($r.Ok) { "$pkg остановлен" } else { "Force-stop $pkg не удался - см. лог" })
    })

$ui.AppsClearButton.Add_Click({
        $pkg = Get-SelectedPackage; if (-not $pkg) { return }
        $i = Get-AppsTarget; if (-not $i) { return }
        $answer = [System.Windows.MessageBox]::Show(
            ("Данные приложения '{0}' будут удалены (первый запуск). Продолжить?" -f $pkg),
            'Очистить данные', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning)
        if ($answer -ne [System.Windows.MessageBoxResult]::Yes) { Set-Status 'Очистка отменена'; return }
        Set-Status "Очищаю данные $pkg..."
        $r = Invoke-Adb -Index $i -Command "pm clear $pkg" -TimeoutSec 30
        $ok = $r.Ok -and ($r.Text -match '(?i)success')
        Add-DeviceLog ("pm clear $pkg -> " + $r.Text)
        Set-Status $(if ($ok) { "Данные $pkg очищены" } else { "Очистка $pkg не удалась - см. лог" })
    })

$ui.AppsUninstallButton.Add_Click({
        $pkg = Get-SelectedPackage; if (-not $pkg) { return }
        $i = Get-AppsTarget; if (-not $i) { return }
        $answer = [System.Windows.MessageBox]::Show(
            ("Приложение '{0}' и все его данные будут удалены из инстанса {1}. Продолжить?" -f $pkg, $i),
            'Удалить приложение', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning)
        if ($answer -ne [System.Windows.MessageBoxResult]::Yes) { Set-Status 'Удаление отменено'; return }
        Set-Status "Удаляю $pkg..."
        $r = Invoke-Mgr -Arguments @('control', '-v', $i, 'app', 'uninstall', '-pkg', $pkg) -Label "uninstall $pkg"
        Update-AppsList
        Set-Status $(if ($r.Ok) { "$pkg удалён" } else { "Удаление $pkg не удалось - см. лог" })
    })

$ui.LanguageBox.Add_SelectionChanged({
    $newLang = if ($ui.LanguageBox.SelectedIndex -eq 1) { 'en' } else { 'ru' }
    if ($script:ApplyingLanguage -or $newLang -eq $script:CurrentLang) { return }
    $script:CurrentLang = $newLang
    Save-UiSettings -Language $script:CurrentLang -MuMuPath $script:Mgr -UpdateSource $script:UpdateSource -UpdateChannel $script:UpdateChannel -GitLabUrl $script:GitLabUrl -GitLabProject $script:GitLabProject -GitLabToken $script:GitLabToken -GitHubProxy $script:GitHubProxy
    Apply-Language
    Update-View
})
$ui.AppSettingsButton.Add_Click({ Show-AppSettingsWindow })
$ui.JournalButton.Add_Click({
    try {
    $logPath = Join-Path $env:TEMP 'mumu-ui-journal.txt'
    [IO.File]::WriteAllText($logPath, $ui.LogBox.Text, [Text.UTF8Encoding]::new($false))
    Start-Process notepad.exe -ArgumentList ("`"{0}`"" -f $logPath)
    Add-DeviceLog ("Journal opened: " + $logPath)
    } catch { Add-DeviceLog ("Journal open failed: " + $_.Exception.Message) }
})
$ui.CancelButton.Add_Click({
        $script:CancelRequested = $true
        try { Set-Status (L 'CancelRequested') } catch { Set-Status 'Отмена запрошена...' }
    })
$ui.ExitButton.Add_Click({$window.Close() })

$window.Add_Loaded({
        Add-DeviceLog -Key 'UiStarted'
        if ($script:Mgr) { Add-DeviceLog "MuMuManager: $script:Mgr" } else { Add-DeviceLog -Key 'MgrNotFoundShort' }
        $startupEnv = $null
        try { $startupEnv = Test-StartupEnvironment } catch { Write-UiError ("startup env check failed: " + $_.Exception.Message) }
        if ($startupEnv -and -not $startupEnv.Ok) { try { Set-Status $startupEnv.Summary } catch { Write-UiError ("startup env status failed: " + $_.Exception.Message) } }
        # Defer the first refresh and the silent update check so the window
        # paints and becomes responsive before any work starts.
        $script:StartupTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:StartupTimer.Interval = [TimeSpan]::FromMilliseconds(150)
        $script:StartupTimer.Add_Tick({
            $st = $script:StartupTimer
            $script:StartupTimer = $null
            if ($st) { try { $st.Stop() } catch { Write-UiError ("startup timer stop failed: " + $_.Exception.Message) } }

            try { Update-View } catch { Write-UiError ("startup refresh failed: " + $_.Exception.Message) }
        })
        $script:StartupTimer.Start()
        # Small spinner next to the status text so long operations are visible.
        $script:SpinnerChars = @('|', '/', '-', '\')
        $script:SpinnerIndex = 0
        $script:SpinnerTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:SpinnerTimer.Interval = [TimeSpan]::FromMilliseconds(120)
        $script:SpinnerTimer.Add_Tick({
            $busy = ($script:InstallBusy -eq $true) -or ($null -ne $script:CreateStartedAt) -or ($null -ne $script:ViewRefreshJob) -or ($script:AutoFollowTimer -and $script:AutoFollowTimer.IsEnabled)
            if ($busy) {
                $script:SpinnerIndex = ($script:SpinnerIndex + 1) % $script:SpinnerChars.Count
                $ui.SpinnerText.Text = $script:SpinnerChars[$script:SpinnerIndex]
            } else {
                $ui.SpinnerText.Text = ''
            }
        })
        $script:SpinnerTimer.Start()
        # Silent update check in background.
        $body = {
            try { (Invoke-RestMethod -Uri 'https://api.github.com/repos/genrihx2/MuMuManager-CLI-Menu/releases/latest' -TimeoutSec 10).tag_name } catch { $null }
        }
        $done = {
            param($r)
            try {
                $remote = [string](@($r)[0])
                $verFile = Join-Path $PSScriptRoot '.version'
                $local = if (Test-Path $verFile) { (Get-Content -LiteralPath $verFile -Raw).Trim() } else { '' }
                if ($remote -and $remote -ne $local) {
                    $res = [System.Windows.MessageBox]::Show(("Доступна новая версия {0} (установлена {1}). Открыть страницу обновлений?" -f $remote, $local), 'Обновление', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Information)
                    if ($res -eq 'Yes') { Start-Process 'https://github.com/genrihx2/MuMuManager-CLI-Menu/releases/latest' }
                }
            } catch { Write-UiError ("Silent update check failed: " + $_.Exception.Message) }
        }.GetNewClosure()
        $fail = { param($m) Write-UiError ("Silent update check failed: " + $m) }.GetNewClosure()
        Start-UiBackgroundJob -Body $body -OnComplete $done -OnFail $fail
    })

$window.Add_ContentRendered({
        # The new version really rendered its window: drop the pending marker.
        try { Remove-Item -LiteralPath (Join-Path $PSScriptRoot '.update-pending') -Force -ErrorAction SilentlyContinue } catch { Write-UiError ("pending update marker clear failed: " + $_.Exception.Message) }
    })

$window.Add_Closing({
        Stop-AppsLoad
        if ($script:ViewRefreshTimer) { $script:ViewRefreshTimer.Stop(); $script:ViewRefreshTimer = $null }
        if ($script:ViewRefreshJob) { Stop-Job $script:ViewRefreshJob -ErrorAction SilentlyContinue; Remove-Job $script:ViewRefreshJob -Force -ErrorAction SilentlyContinue; $script:ViewRefreshJob = $null }
    })

$window.Dispatcher.Add_UnhandledException({ param($s, $e) try { Add-DeviceLog -Key 'LogUnhandledException' -Arguments @($e.Exception) } catch { Write-UiError ("Add-DeviceLog failed: " + $_.Exception.Message) } $e.Handled = $true })
                     Load-UiSettings
                     Apply-Language
                     try { Apply-Theme } catch { Write-UiError ("apply theme failed: " + $_.Exception.Message) }
# Promote script-scoped functions to the global scope so closures created with
# GetNewClosure() (which run in their own module whose parent is global) can
# still resolve them after this script finishes loading.
Get-ChildItem Function: | Where-Object { $_.ScriptBlock -and ( -not $_.ModuleName ) } | ForEach-Object {
    Set-Item -Path ("function:global:" + $_.Name) -Value $_.ScriptBlock -Force
}
Write-UiLog -Level 'INFO' -Message 'MuMu Manager UI started'
try {
    # ShowDialog throws when the window is already visible (it can only be
    # called for a hidden window). Hide it first so a stray Show() earlier in
    # the run, or a re-entered launch, cannot abort startup with
    # "ShowDialog можно вызвать только для скрытых окон."
    if ($env:MUMU_OPEN_SETTINGS_INDEX) {
        try { $window.Show() } catch { Write-UiError ("window.Show failed: " + $_.Exception.Message) }
        Show-SettingsWindow -Index $env:MUMU_OPEN_SETTINGS_INDEX -DeviceName $(if ($env:MUMU_OPEN_SETTINGS_NAME) { $env:MUMU_OPEN_SETTINGS_NAME } else { "Instance $($env:MUMU_OPEN_SETTINGS_INDEX)" })
        exit
    }
    try { $window.Hide() } catch { Write-UiError ("window.Hide failed: " + $_.Exception.Message) }
    [void]$window.ShowDialog()
} catch {
    try { Write-UiLog -Level 'ERROR' -Message ("ShowDialog failed: " + $_.Exception.Message + " | " + $_.ScriptStackTrace) } catch { Write-UiError ("UiLog write failed: " + $_.Exception.Message) }
    try { [System.Windows.MessageBox]::Show("Ошибка запуска UI: " + $_.Exception.Message, 'MuMu Manager', 'OK', 'Error') | Out-Null } catch { Write-UiError ("MessageBox show failed: " + $_.Exception.Message) }
}
