@echo off
setlocal
title Open Sepehr Panel

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0ops\Open-Sepehr-Panel-User.ps1"
exit /b %ERRORLEVEL%
