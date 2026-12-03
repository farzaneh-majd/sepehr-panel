@echo off
setlocal
title Start Sepehr Panel

net session >nul 2>&1
if errorlevel 1 (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0ops\Open-Sepehr-Panel.ps1"
if errorlevel 1 pause
