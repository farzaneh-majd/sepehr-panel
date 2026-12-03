@echo off
setlocal
title Sepehr Panel Portable VM Builder

net session >nul 2>&1
if errorlevel 1 (
    echo Requesting administrator permission...
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

echo ============================================================
echo          Sepehr Panel Portable VM - Local Staging
echo ============================================================
echo.
echo This creates the VM under D:\Hyper-V and uses the Hyper-V
echo Default Switch. The VM can later be exported to the server.
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Build-Sepehr-HyperV-Server.ps1" -SwitchName "Default Switch" -RootPath "D:\Hyper-V"
set "BUILD_EXIT=%ERRORLEVEL%"

echo.
if not "%BUILD_EXIT%"=="0" (
    echo [ERROR] The VM build did not complete successfully.
    echo Review the newest log in D:\Hyper-V\Logs.
) else (
    echo The VM builder finished successfully.
)
echo.
pause
exit /b %BUILD_EXIT%
