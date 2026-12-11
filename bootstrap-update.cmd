@echo off
:: bootstrap-update.cmd - Windows launcher for bootstrap-update.ps1
::
:: Double-click (or run from cmd/PowerShell) runs the updater with
:: -ExecutionPolicy Bypass, so it works even when the machine policy is
:: Restricted or AllSigned (the .ps1 itself is not code-signed).
::
:: Usage:
::   bootstrap-update.cmd
::   bootstrap-update.cmd -Force
::   bootstrap-update.cmd -WhatIf

setlocal EnableDelayedExpansion

set "SCRIPT_DIR=%~dp0"
set "PS_EXE="
where pwsh >nul 2>&1 && set "PS_EXE=pwsh" || (
    where powershell >nul 2>&1 && set "PS_EXE=powershell"
)

if not defined PS_EXE (
    echo [ERROR] Neither pwsh nor powershell found on PATH.
    endlocal & exit /b 2
)

set "UPD_SCRIPT=%SCRIPT_DIR%bootstrap-update.ps1"
if not exist "%UPD_SCRIPT%" (
    echo [ERROR] bootstrap-update.ps1 not found next to this launcher.
    endlocal & exit /b 2
)

"%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -File "%UPD_SCRIPT%" %*
set "RC=!ERRORLEVEL!"
endlocal & exit /b %RC%