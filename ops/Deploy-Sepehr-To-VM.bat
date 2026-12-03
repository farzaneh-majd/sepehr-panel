@echo off
setlocal
title Deploy Sepehr Panel to Portable VM

net session >nul 2>&1
if errorlevel 1 (
    echo Requesting administrator permission...
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

echo ============================================================
echo       Deploying Sepehr Panel into the portable Ubuntu VM
echo ============================================================
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Deploy-Sepehr-To-VM.ps1"
set "DEPLOY_EXIT=%ERRORLEVEL%"

echo.
if not "%DEPLOY_EXIT%"=="0" (
    echo [ERROR] Deployment did not complete successfully.
    echo Review the newest deploy log in D:\Hyper-V\Logs.
) else (
    echo Sepehr Panel deployment completed successfully.
)
echo.
pause
exit /b %DEPLOY_EXIT%
