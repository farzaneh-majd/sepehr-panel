@echo off
setlocal
title Install Sepehr Panel Server

net session >nul 2>&1
if errorlevel 1 (
    echo Requesting administrator permission for the one-time server installation...
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0ops\Install-Sepehr-Panel-Server.ps1"
set "INSTALL_EXIT=%ERRORLEVEL%"
echo.
if not "%INSTALL_EXIT%"=="0" (
    echo [ERROR] The server installation did not complete.
    echo Review D:\Hyper-V\Logs and the message above.
) else (
    echo Sepehr Panel is installed for this computer and all Windows users.
)
echo.
pause
exit /b %INSTALL_EXIT%
