@echo off
setlocal EnableExtensions EnableDelayedExpansion
:: disable-hyperv.cmd - turn off Hyper-V and VBS on Windows 11 for MuMu Player.
::
:: Run it as administrator (the script asks for elevation itself if needed).
:: It turns off:
::   - Memory integrity (HVCI)
::   - VBS and Credential Guard
::   - Hyper-V launch at boot (bcdedit hypervisorlaunchtype off)
::   - Windows features: Hyper-V, Virtual Machine Platform,
::     Windows Hypervisor Platform, Windows Sandbox, WSL
::   - HV Host Service (HvHost)
:: Then it asks to restart the PC.
::
:: Check only (prints the current state, changes nothing):
::   disable-hyperv.cmd CHECK
::
:: After the restart, enable VT in BIOS (SVM Mode on AMD, VT-x on Intel),
:: then start MuMu as administrator.

title Disable Hyper-V and VBS

set "CHECK_MODE=0"
if /i "%~1"=="CHECK" set "CHECK_MODE=1"

:: Re-run elevated when started without administrator rights.
fltmc >nul 2>&1
if errorlevel 1 (
    echo Requesting administrator rights...
    if "!CHECK_MODE!"=="1" (
        powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -ArgumentList 'CHECK' -Verb RunAs"
    ) else (
        powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    )
    exit /b
)

if "!CHECK_MODE!"=="1" goto :Check

echo.
echo === Disabling Hyper-V and VBS ===
echo.

echo [1/6] Memory integrity (HVCI)...
reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity" /v Enabled /t REG_DWORD /d 0 /f >nul

echo [2/6] VBS and Credential Guard...
reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard" /v EnableVirtualizationBasedSecurity /t REG_DWORD /d 0 /f >nul
reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\CredentialGuard" /v Enabled /t REG_DWORD /d 0 /f >nul
reg add "HKLM\SYSTEM\CurrentControlSet\Control\Lsa" /v LsaCfgFlags /t REG_DWORD /d 0 /f >nul

echo [3/6] Hypervisor at boot...
bcdedit /set hypervisorlaunchtype off >nul
if errorlevel 1 echo    WARNING: bcdedit failed.

echo [4/6] Windows features...
call :DisableFeature Microsoft-Hyper-V-All
call :DisableFeature VirtualMachinePlatform
call :DisableFeature HypervisorPlatform
call :DisableFeature Containers-DisposableClientVM
call :DisableFeature Microsoft-Windows-Subsystem-Linux

echo [5/6] HV Host Service...
sc stop HvHost >nul 2>&1
sc config HvHost start= disabled >nul 2>&1
if errorlevel 1 (
    echo    HvHost is not present or was not changed.
) else (
    echo    HvHost disabled.
)

echo [6/6] Done. The changes apply after a restart.
echo.
echo Reminder: enable SVM Mode (AMD) or VT-x (Intel) in BIOS.
echo.
choice /C YN /M "Restart the PC now"
if errorlevel 2 (
    echo Restart the PC manually later.
    pause
    exit /b 0
)
echo Restarting in 10 seconds. Run "shutdown /a" to cancel.
shutdown /r /t 10 /c "Disable Hyper-V and VBS: restart to apply"
exit /b 0

:DisableFeature
echo    %~1 ...
dism /online /disable-feature /featurename:%~1 /norestart
if errorlevel 1 (
    echo    %~1 - skipped or failed
) else (
    echo    %~1 - disabled
)
exit /b 0

:Check
title Hyper-V and VBS check
echo.
echo === Checking Hyper-V and VBS settings (no changes) ===
echo.

set "HLT=not set (hypervisor starts by default)"
for /f "tokens=2" %%A in ('bcdedit /enum {current} 2^>nul ^| findstr /i "hypervisorlaunchtype"') do set "HLT=%%A"
echo Hypervisor at boot : !HLT!   (Off = ok)

set "HVCI=not set"
for /f "tokens=3" %%A in ('reg query "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity" /v Enabled 2^>nul') do set "HVCI=%%A"
echo Memory integrity  : !HVCI!   (0x0 = off)

set "VBS=not set"
for /f "tokens=3" %%A in ('reg query "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard" /v EnableVirtualizationBasedSecurity 2^>nul') do set "VBS=%%A"
echo VBS               : !VBS!   (0x0 = off)

set "CG=not set"
for /f "tokens=3" %%A in ('reg query "HKLM\SYSTEM\CurrentControlSet\Control\Lsa" /v LsaCfgFlags 2^>nul') do set "CG=%%A"
echo Credential Guard  : !CG!   (0x0 = off)

set "HVHOST=not found"
for /f "tokens=3" %%A in ('reg query "HKLM\SYSTEM\CurrentControlSet\Services\HvHost" /v Start 2^>nul') do set "HVHOST=%%A"
echo HvHost service    : Start=!HVHOST!   (0x4 = disabled)

set "OK=1"
if /i not "!HLT!"=="Off" set "OK=0"
if /i not "!HVCI!"=="0x0" set "OK=0"
if /i not "!VBS!"=="0x0" set "OK=0"
if /i not "!HVHOST!"=="0x4" set "OK=0"
echo.
if "!OK!"=="1" (
    echo Result: Hyper-V and VBS are OFF.
) else (
    echo Result: some settings are still ON. Run this script again without CHECK.
)
echo Note: a restart is needed after a change. Check in Task Manager - CPU
echo that Virtualization is Enabled, then start MuMu as administrator.
echo.
pause
exit /b 0
