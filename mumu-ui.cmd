@echo off
:: mumu-ui.cmd - Windows launcher for mumu-ui.ps1
::
:: Double-click (or run from cmd/PowerShell) opens the MuMu Manager window.
:: -STA is required by WPF; -ExecutionPolicy Bypass applies to this process
:: only, so no policy, registry or elevation change is involved.
::
:: Usage:
::   mumu-ui.cmd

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

set "UI_SCRIPT=%SCRIPT_DIR%mumu-ui.ps1"
if not exist "%UI_SCRIPT%" (
    echo [ERROR] mumu-ui.ps1 not found next to this launcher.
    endlocal & exit /b 2
)

if exist "%SCRIPT_DIR%.update-pending" (
    echo [INFO] Previous update did not start - rolling back from backup...
    if exist "%SCRIPT_DIR%mumu-menu.ps1" "%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%mumu-menu.ps1" -Rollback >nul 2>&1
    del /f /q "%SCRIPT_DIR%.update-pending" >nul 2>&1
)

"%PS_EXE%" -NoProfile -STA -ExecutionPolicy Bypass -File "%UI_SCRIPT%"
set "RC=!ERRORLEVEL!"
endlocal & exit /b %RC%