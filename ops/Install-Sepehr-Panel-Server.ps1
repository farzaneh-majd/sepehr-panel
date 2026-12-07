#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [string]$VmName = "Sepehr-Panel-Server",
    [string]$RootPath = "D:\Hyper-V"
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$interactiveLauncher = Join-Path $repoRoot "Start-Sepehr-Portable.bat"
$userLauncher = Join-Path $repoRoot "Open-Sepehr-Panel.bat"
$machineStartupScript = Join-Path $PSScriptRoot "Start-Sepehr-Server.ps1"
$programDataRoot = Join-Path $env:ProgramData "SepehrPanel"
$commonStartup = [Environment]::GetFolderPath("CommonStartup")
$publicDesktop = [Environment]::GetFolderPath("CommonDesktopDirectory")
$taskName = "Sepehr Panel Server"

function New-SepehrShortcut {
    param(
        [Parameter(Mandatory)] [string]$Path,
        [Parameter(Mandatory)] [string]$Target,
        [string]$Arguments = "",
        [string]$Description = "Sepehr Panel"
    )
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($Path)
    $shortcut.TargetPath = $Target
    $shortcut.Arguments = $Arguments
    $shortcut.WorkingDirectory = $repoRoot
    $shortcut.Description = $Description
    $shortcut.Save()
}

Write-Host @"

============================================================
        Sepehr Panel - One-Time Server Installation
============================================================

This administrator-only setup installs one shared server for this
Windows computer. Other Windows users will only open the website;
they will not receive Hyper-V, Docker, SSH, or UAC prompts.

The MySQL database remains inside the VM's persistent virtual disk.
Normal restarts, sign-outs, and shutdowns do not delete its data.
"@ -ForegroundColor Cyan

if (-not (Get-Command Get-VM -ErrorAction SilentlyContinue)) {
    throw "Hyper-V and its PowerShell module must be installed first."
}

$vm = Get-VM -Name $VmName -ErrorAction SilentlyContinue
if (-not $vm) {
    $switchName = if (Get-VMSwitch -Name "Sepehr-LAN" -ErrorAction SilentlyContinue) {
        "Sepehr-LAN"
    } elseif (Get-VMSwitch -Name "Default Switch" -ErrorAction SilentlyContinue) {
        "Default Switch"
    } else {
        (Get-VMSwitch | Where-Object SwitchType -eq "External" | Select-Object -First 1 -ExpandProperty Name)
    }
    if (-not $switchName) { throw "No usable Hyper-V virtual switch was found." }

    Write-Host "The portable VM is not installed. Starting its guarded builder..." -ForegroundColor Yellow
    & (Join-Path $PSScriptRoot "Build-Sepehr-HyperV-Server.ps1") -VmName $VmName -SwitchName $switchName -RootPath $RootPath
    if (-not $?) { throw "The portable VM builder did not complete." }
    $vm = Get-VM -Name $VmName -ErrorAction Stop
}

Set-VM -Name $VmName -AutomaticStartAction Start -AutomaticStartDelay 20 -AutomaticStopAction ShutDown
Set-VM -Name $VmName -AutomaticCheckpointsEnabled $false

Write-Host "`nStarting the guarded first deployment and health check..." -ForegroundColor Cyan
& $interactiveLauncher
if ($LASTEXITCODE -ne 0) { throw "The initial Sepehr Panel deployment did not complete." }

New-Item -ItemType Directory -Force -Path $programDataRoot | Out-Null
$installation = [ordered]@{
    InstalledAt = (Get-Date).ToString("o")
    Repository = $repoRoot
    VmName = $VmName
    LocalUrl = "http://localhost:3000"
    TeamUrl = "http://$env:COMPUTERNAME`:3000"
}
$installation | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $programDataRoot "installation.json") -Encoding UTF8

$taskAction = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$machineStartupScript`""
$taskTrigger = New-ScheduledTaskTrigger -AtStartup
$taskPrincipal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
$taskSettings = New-ScheduledTaskSettingsSet -StartWhenAvailable -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 2) -ExecutionTimeLimit (New-TimeSpan -Minutes 20) -MultipleInstances IgnoreNew
$task = New-ScheduledTask -Action $taskAction -Trigger $taskTrigger -Principal $taskPrincipal -Settings $taskSettings -Description "Starts the shared Sepehr Panel VM and restores local/LAN access after Windows boots."
Register-ScheduledTask -TaskName $taskName -InputObject $task -Force | Out-Null

New-SepehrShortcut -Path (Join-Path $commonStartup "Sepehr Panel.lnk") -Target $userLauncher -Description "Open Sepehr Panel after Windows sign-in"
New-SepehrShortcut -Path (Join-Path $publicDesktop "Sepehr Panel.lnk") -Target $userLauncher -Description "Open the shared Sepehr Panel"

Start-ScheduledTask -TaskName $taskName
Write-Host "`nInstallation completed successfully." -ForegroundColor Green
Write-Host "All users on this computer: http://localhost:3000" -ForegroundColor Green
Write-Host "Other computers on the LAN: http://$env:COMPUTERNAME`:3000" -ForegroundColor Green
Write-Host "The app will open automatically for each Windows user after sign-in." -ForegroundColor Green
Write-Host "No administrator password is required for normal users." -ForegroundColor Green
