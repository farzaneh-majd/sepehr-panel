#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [string]$VmName = "Sepehr-Panel-Server",
    [string]$SwitchName = "Sepehr-LAN",
    [string]$RootPath = "D:\Hyper-V",
    [UInt64]$VmDiskSizeBytes = 100GB
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

function Write-Step {
    param([string]$Message)
    Write-Host "`n==> $Message" -ForegroundColor Cyan
}

function Move-ToBackup {
    param(
        [Parameter(Mandatory)] [string]$Path,
        [Parameter(Mandatory)] [string]$BackupDirectory,
        [Parameter(Mandatory)] [string]$Stamp
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        return
    }

    $leaf = Split-Path -Leaf $Path
    $destination = Join-Path $BackupDirectory "$Stamp-$leaf"
    Move-Item -LiteralPath $Path -Destination $destination
    Write-Host "Preserved: $destination" -ForegroundColor Yellow
}

function Invoke-ResumableDownload {
    param(
        [Parameter(Mandatory)] [string]$Uri,
        [Parameter(Mandatory)] [string]$Destination
    )

    & curl.exe --fail --location --continue-at - --retry 100 --retry-all-errors --retry-delay 10 --output $Destination $Uri
    if ($LASTEXITCODE -ne 0) {
        throw "Download failed: $Uri"
    }
}

$vmRoot = Join-Path $RootPath "Virtual Machines"
$diskRoot = Join-Path $RootPath "Virtual Hard Disks"
$isoRoot = Join-Path $RootPath "ISO"
$backupRoot = Join-Path $RootPath "Backups"
$tempRoot = Join-Path $RootPath "Temp"
$logRoot = Join-Path $RootPath "Logs"
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"

$cloudArchiveName = "ubuntu-24.04-server-cloudimg-amd64.img"
$cloudBaseUri = "https://cloud-images.ubuntu.com/releases/noble/release"
$cloudArchive = Join-Path $isoRoot $cloudArchiveName
$checksumFile = Join-Path $isoRoot "ubuntu-noble-SHA256SUMS"
$osVhdx = Join-Path $diskRoot "$VmName.vhdx"
$seedVhdx = Join-Path $diskRoot "$VmName-cidata.vhdx"
$sshKey = Join-Path $env:USERPROFILE ".ssh\sepehr_panel_ed25519"
$sshPublicKey = "$sshKey.pub"

Write-Host @"

Sepehr Panel Hyper-V Server Builder
-----------------------------------
This process uses the official generic Ubuntu 24.04 LTS cloud image.
Docker Desktop is used only to convert that image into Hyper-V format.
It does not format or repartition the physical D: drive.

If an existing '$VmName' VM is found, its virtual disks will be moved to:
  $backupRoot

The failed VM can therefore be recovered until its backup is deliberately removed.
"@ -ForegroundColor White

$confirmation = Read-Host "Type REBUILD to continue"
if ($confirmation -cne "REBUILD") {
    Write-Host "Cancelled. No changes were made." -ForegroundColor Yellow
    exit 0
}

Write-Step "Checking Hyper-V and storage"
if (-not (Get-Command Get-VM -ErrorAction SilentlyContinue)) {
    throw "The Hyper-V PowerShell module is not installed."
}
if (-not (Get-VMSwitch -Name $SwitchName -ErrorAction SilentlyContinue)) {
    throw "The Hyper-V switch '$SwitchName' does not exist."
}

New-Item -ItemType Directory -Force -Path $vmRoot, $diskRoot, $isoRoot, $backupRoot, $tempRoot, $logRoot | Out-Null
$transcriptPath = Join-Path $logRoot "build-$stamp.log"
$transcriptStarted = $false
Start-Transcript -Path $transcriptPath -Force | Out-Null
$transcriptStarted = $true
trap {
    Write-Host "`nBuild failed. Full log: $transcriptPath" -ForegroundColor Red
    if ($transcriptStarted) {
        Stop-Transcript -ErrorAction SilentlyContinue | Out-Null
    }
    break
}

$freeBytes = (Get-PSDrive -Name ([IO.Path]::GetPathRoot($RootPath).TrimEnd('\').TrimEnd(':'))).Free
if ($freeBytes -lt 25GB) {
    throw "At least 25 GB of free space is required during conversion. Free space: $([math]::Round($freeBytes / 1GB, 1)) GB."
}

# A failed tar/Convert-VHD attempt can leave a large extracted cloud disk behind.
# Only directories created by this script under its dedicated Temp root are removed.
$resolvedTempRoot = (Resolve-Path -LiteralPath $tempRoot).Path.TrimEnd('\')
Get-ChildItem -LiteralPath $tempRoot -Directory -Filter "cloud-*" -ErrorAction SilentlyContinue | ForEach-Object {
    $candidate = $_.FullName
    if (-not $candidate.StartsWith($resolvedTempRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to remove a temporary directory outside $resolvedTempRoot."
    }
    Remove-Item -LiteralPath $candidate -Recurse -Force
}

Write-Step "Preserving the failed VM, if present"
$existingVm = Get-VM -Name $VmName -ErrorAction SilentlyContinue
if ($existingVm) {
    if ($existingVm.State -ne "Off") {
        Stop-VM -Name $VmName -TurnOff -Force
    }
    Remove-VM -Name $VmName -Force
}
Move-ToBackup -Path $osVhdx -BackupDirectory $backupRoot -Stamp $stamp
Move-ToBackup -Path $seedVhdx -BackupDirectory $backupRoot -Stamp $stamp

Write-Step "Creating the Windows SSH administrator key"
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $sshKey) | Out-Null
if (-not (Test-Path -LiteralPath $sshPublicKey)) {
    & ssh-keygen.exe -q -t ed25519 -f $sshKey -N '""' -C "sepehr-panel-admin"
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $sshPublicKey)) {
        throw "SSH key generation failed."
    }
}
$publicKeyText = (Get-Content -LiteralPath $sshPublicKey -Raw).Trim()

Write-Step "Downloading and verifying the official Ubuntu cloud image"
& curl.exe --fail --location --retry 20 --retry-all-errors --output $checksumFile "$cloudBaseUri/SHA256SUMS"
if ($LASTEXITCODE -ne 0) {
    throw "Could not download Ubuntu SHA256SUMS."
}

$checksumLine = Select-String -LiteralPath $checksumFile -Pattern ([regex]::Escape($cloudArchiveName) + '$') | Select-Object -First 1
if (-not $checksumLine) {
    throw "The Ubuntu checksum list does not contain $cloudArchiveName."
}
$expectedHash = (($checksumLine.Line.Trim() -split '\s+')[0]).ToUpperInvariant()

if (Test-Path -LiteralPath $cloudArchive) {
    $currentHash = (Get-FileHash -LiteralPath $cloudArchive -Algorithm SHA256).Hash.ToUpperInvariant()
    if ($currentHash -ne $expectedHash) {
        Invoke-ResumableDownload -Uri "$cloudBaseUri/$cloudArchiveName" -Destination $cloudArchive
    }
} else {
    Invoke-ResumableDownload -Uri "$cloudBaseUri/$cloudArchiveName" -Destination $cloudArchive
}

$actualHash = (Get-FileHash -LiteralPath $cloudArchive -Algorithm SHA256).Hash.ToUpperInvariant()
if ($actualHash -ne $expectedHash) {
    Move-ToBackup -Path $cloudArchive -BackupDirectory $backupRoot -Stamp "corrupt-$stamp"
    Invoke-ResumableDownload -Uri "$cloudBaseUri/$cloudArchiveName" -Destination $cloudArchive
    $actualHash = (Get-FileHash -LiteralPath $cloudArchive -Algorithm SHA256).Hash.ToUpperInvariant()
}
if ($actualHash -ne $expectedHash) {
    throw "Ubuntu image checksum verification failed."
}
Write-Host "Ubuntu image checksum verified." -ForegroundColor Green

Write-Step "Converting the generic Ubuntu image for Hyper-V"
& docker.exe info --format '{{.ServerVersion}}' | Out-Null
if ($LASTEXITCODE -ne 0) {
    throw "Docker Desktop must be running to convert the generic Ubuntu image."
}

$converterImage = "sepehr-qemu-img:local"
& docker.exe build --tag $converterImage (Join-Path $PSScriptRoot "qemu-img")
if ($LASTEXITCODE -ne 0) {
    throw "Building the local QEMU image converter failed."
}

$dockerMount = "${RootPath}:/hyperv"
& docker.exe run --rm --volume $dockerMount $converterImage `
    convert -p -f qcow2 -O vhdx -o subformat=dynamic `
    "/hyperv/ISO/$cloudArchiveName" `
    "/hyperv/Virtual Hard Disks/$VmName.vhdx"
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $osVhdx)) {
    throw "Converting the generic Ubuntu image to VHDX failed."
}
Resize-VHD -Path $osVhdx -SizeBytes $VmDiskSizeBytes

Write-Step "Creating the cloud-init configuration disk"
New-VHD -Path $seedVhdx -Fixed -SizeBytes 64MB | Out-Null
$mountedSeed = $null
try {
    $mountedSeed = Mount-VHD -Path $seedVhdx -Passthru
    $seedDisk = Get-Disk -Number $mountedSeed.DiskNumber
    Initialize-Disk -Number $seedDisk.Number -PartitionStyle MBR | Out-Null
    $seedPartition = New-Partition -DiskNumber $seedDisk.Number -UseMaximumSize -AssignDriveLetter
    Format-Volume -Partition $seedPartition -FileSystem FAT -NewFileSystemLabel "CIDATA" -Confirm:$false | Out-Null
    $seedVolume = $seedPartition | Get-Volume
    $seedDrive = "$($seedVolume.DriveLetter):"

    $userData = @"
#cloud-config
hostname: sepehr-panel
manage_etc_hosts: true
preserve_hostname: false
disable_root: true
ssh_pwauth: false
package_update: false
package_upgrade: false
growpart:
  mode: auto
  devices: ['/']
  ignore_growroot_disabled: false
resize_rootfs: true
users:
  - name: sepehradmin
    gecos: Sepehr Panel Administrator
    groups: [adm, sudo]
    sudo: ['ALL=(ALL) NOPASSWD:ALL']
    shell: /bin/bash
    lock_passwd: true
    ssh_authorized_keys:
      - $publicKeyText
runcmd:
  - [systemctl, enable, --now, ssh]
"@
    $metaData = @"
instance-id: sepehr-panel-$stamp
local-hostname: sepehr-panel
"@
    $networkConfig = @"
version: 2
ethernets:
  lan:
    match:
      name: 'e*'
    dhcp4: true
    dhcp6: false
    optional: true
"@

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText((Join-Path $seedDrive "user-data"), $userData, $utf8NoBom)
    [IO.File]::WriteAllText((Join-Path $seedDrive "meta-data"), $metaData, $utf8NoBom)
    [IO.File]::WriteAllText((Join-Path $seedDrive "network-config"), $networkConfig, $utf8NoBom)
} finally {
    if ($mountedSeed) {
        Dismount-VHD -Path $seedVhdx -ErrorAction SilentlyContinue
    }
}

Write-Step "Creating and starting the Hyper-V VM"
New-VM -Name $VmName -Generation 2 -MemoryStartupBytes 8GB -VHDPath $osVhdx -SwitchName $SwitchName | Out-Null
Set-VMProcessor -VMName $VmName -Count 4
Set-VMMemory -VMName $VmName -DynamicMemoryEnabled $true -MinimumBytes 4GB -StartupBytes 8GB -MaximumBytes 12GB
Set-VMFirmware -VMName $VmName -EnableSecureBoot On -SecureBootTemplate "MicrosoftUEFICertificateAuthority"
Add-VMHardDiskDrive -VMName $VmName -ControllerType SCSI -ControllerNumber 0 -ControllerLocation 1 -Path $seedVhdx
$bootDisk = Get-VMHardDiskDrive -VMName $VmName | Where-Object ControllerLocation -eq 0
Set-VMFirmware -VMName $VmName -FirstBootDevice $bootDisk
Set-VM -Name $VmName -AutomaticStartAction Start -AutomaticStartDelay 30 -AutomaticStopAction ShutDown
Set-VM -Name $VmName -AutomaticCheckpointsEnabled $false
Start-VM -Name $VmName

Write-Step "Waiting for Ubuntu and SSH"
$ipAddress = $null
$sshReady = $false
for ($attempt = 1; $attempt -le 90; $attempt++) {
    $ipAddress = Get-VMNetworkAdapter -VMName $VmName |
        Select-Object -ExpandProperty IPAddresses |
        Where-Object { $_ -match '^\d{1,3}(\.\d{1,3}){3}$' -and $_ -notlike '169.254.*' } |
        Select-Object -First 1

    if (-not $ipAddress) {
        $vmAdapter = Get-VMNetworkAdapter -VMName $VmName
        if ($vmAdapter.MacAddress) {
            $formattedMac = (($vmAdapter.MacAddress -split '(.{2})' | Where-Object { $_ }) -join '-').ToUpperInvariant()
            $ipAddress = Get-NetNeighbor -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Where-Object { $_.LinkLayerAddress.ToUpperInvariant() -eq $formattedMac -and $_.State -ne 'Unreachable' } |
                Select-Object -ExpandProperty IPAddress -First 1
        }
    }

    if ($ipAddress) {
        $sshReady = Test-NetConnection -ComputerName $ipAddress -Port 22 -InformationLevel Quiet -WarningAction SilentlyContinue
        if ($sshReady) {
            break
        }
    }
    Start-Sleep -Seconds 5
}

Write-Host "`n============================================================" -ForegroundColor Green
if ($sshReady) {
    Write-Host "Ubuntu is ready." -ForegroundColor Green
    Write-Host "VM address: $ipAddress" -ForegroundColor White
    Write-Host "SSH command:" -ForegroundColor White
    Write-Host "ssh -i `"$sshKey`" sepehradmin@$ipAddress" -ForegroundColor Cyan
} else {
    Write-Host "The VM started, but SSH was not detected within 7.5 minutes." -ForegroundColor Yellow
    Write-Host "Open its console with:" -ForegroundColor Yellow
    Write-Host "vmconnect.exe localhost `"$VmName`"" -ForegroundColor Cyan
}
Write-Host "Private SSH key: $sshKey" -ForegroundColor White
Write-Host "Failed VM backups: $backupRoot" -ForegroundColor White
Write-Host "Build log: $transcriptPath" -ForegroundColor White
Write-Host "============================================================`n" -ForegroundColor Green

Start-Process vmconnect.exe -ArgumentList "localhost", "`"$VmName`""
if ($transcriptStarted) {
    Stop-Transcript | Out-Null
}
