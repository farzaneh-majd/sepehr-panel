#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [string]$VmName = "Sepehr-Panel-Server",
    [string]$RootPath = "D:\Hyper-V",
    [string]$RepairVmAddress = "192.168.253.2"
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$deployScript = Join-Path $PSScriptRoot "Deploy-Sepehr-To-VM.ps1"
$networkRepairScript = Join-Path $PSScriptRoot "Repair-Sepehr-VM-Network.ps1"
$sshKey = Join-Path $env:USERPROFILE ".ssh\sepehr_panel_ed25519"
$localVersion = (& git.exe -C $repoRoot rev-parse HEAD 2>$null | Select-Object -First 1)
if ($localVersion) { $localVersion = $localVersion.Trim() }

function Test-SepehrReady([string]$Address) {
    try {
        $webResponse = Invoke-WebRequest -UseBasicParsing -Uri "http://${Address}:3000" -TimeoutSec 5
        $apiResponse = Invoke-WebRequest -UseBasicParsing -Uri "http://${Address}:5000/health" -TimeoutSec 5
        return ($webResponse.StatusCode -ge 200 -and $webResponse.StatusCode -lt 500 -and $apiResponse.StatusCode -eq 200)
    } catch {
        return $false
    }
}

function Get-DeployedVersion([string]$Address) {
    if (-not (Test-Path -LiteralPath $sshKey)) { return $null }
    try {
        $value = & ssh.exe -i $sshKey -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 "sepehradmin@$Address" "cat /opt/sepehr-panel/.sepehr-deployment-version 2>/dev/null || true" 2>$null
        if ($LASTEXITCODE -eq 0 -and $value) { return ($value | Select-Object -First 1).Trim() }
    } catch {}
    return $null
}

function Test-SepehrSsh([string]$Address) {
    if (-not (Test-Path -LiteralPath $sshKey)) { return $false }
    try {
        $probe = & ssh.exe -i $sshKey `
            -o BatchMode=yes `
            -o StrictHostKeyChecking=no `
            -o UserKnownHostsFile=NUL `
            -o ConnectTimeout=5 `
            "sepehradmin@$Address" `
            "echo SEPEHR_SSH_READY" 2>$null
        return ($LASTEXITCODE -eq 0 -and $probe -contains "SEPEHR_SSH_READY")
    } catch {
        return $false
    }
}

Write-Host "Starting Sepehr Panel..." -ForegroundColor Cyan
$vm = Get-VM -Name $VmName -ErrorAction Stop
if ($vm.State -ne "Running") {
    Start-VM -Name $VmName | Out-Null
}

$deadline = (Get-Date).AddMinutes(10)
$ipAddress = $null
$webUrl = $null
$sshReadySince = $null
$networkRepairOffered = $false
$networkWaitStarted = Get-Date
$repairedAddress = $null
if (Test-NetConnection -ComputerName $RepairVmAddress -Port 22 -InformationLevel Quiet -WarningAction SilentlyContinue) {
    $repairedAddress = $RepairVmAddress
}
do {
    $adapter = Get-VMNetworkAdapter -VMName $VmName
    $ipAddress = $adapter.IPAddresses |
        Where-Object { $_ -match '^\d{1,3}(\.\d{1,3}){3}$' -and $_ -notlike '169.254.*' } |
        Select-Object -First 1

    if (-not $ipAddress -and $adapter.MacAddress) {
        $formattedMac = (($adapter.MacAddress -split '(.{2})' | Where-Object { $_ }) -join '-').ToUpperInvariant()
        $ipAddress = Get-NetNeighbor -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.LinkLayerAddress.ToUpperInvariant() -eq $formattedMac -and $_.State -ne 'Unreachable' } |
            Select-Object -ExpandProperty IPAddress -First 1
    }

    if (-not $ipAddress -and $repairedAddress) {
        $repairedSshReady = Test-NetConnection -ComputerName $repairedAddress -Port 22 -InformationLevel Quiet -WarningAction SilentlyContinue
        if ($repairedSshReady) { $ipAddress = $repairedAddress }
    }

    if (-not $ipAddress -and -not $networkRepairOffered -and (Get-Date) -ge $networkWaitStarted.AddSeconds(90)) {
        $networkRepairOffered = $true
        Write-Host "`nThe VM has no IPv4 address. Starting the guarded network repair..." -ForegroundColor Yellow
        & $networkRepairScript -VmName $VmName -RootPath $RootPath -VmPrivateAddress $RepairVmAddress
        $repairedAddress = $RepairVmAddress
        $deadline = (Get-Date).AddMinutes(10)
        Start-Sleep -Seconds 5
        continue
    }

    if ($ipAddress) {
        $webUrl = "http://${ipAddress}:3000"
        if (Test-SepehrReady -Address $ipAddress) {
            if (-not $localVersion -or -not (Test-Path -LiteralPath $sshKey)) {
                Write-Host "Sepehr Panel is ready: $webUrl" -ForegroundColor Green
                Start-Process $webUrl
                exit 0
            }

            $deployedVersion = Get-DeployedVersion -Address $ipAddress
            if ($deployedVersion -eq $localVersion) {
                Write-Host "Sepehr Panel is ready: $webUrl" -ForegroundColor Green
                Start-Process $webUrl
                exit 0
            }

            Write-Host "`nA newer application version is available. Updating the VM..." -ForegroundColor Cyan
            & $deployScript -VmName $VmName -VmIp $ipAddress -RootPath $RootPath
            if (Test-SepehrReady -Address $ipAddress) { exit 0 }
            throw "The application update did not become healthy. Review the newest deployment log in $RootPath\Logs."
        }

        $sshReady = Test-SepehrSsh -Address $ipAddress
        if (-not $sshReady -and -not $networkRepairOffered -and (Get-Date) -ge $networkWaitStarted.AddSeconds(90)) {
            $networkRepairOffered = $true
            Write-Host "`nThe VM network is reachable, but its administrator SSH login is unavailable." -ForegroundColor Yellow
            Write-Host "Starting the guarded network and SSH recovery..." -ForegroundColor Yellow
            & $networkRepairScript -VmName $VmName -RootPath $RootPath -VmPrivateAddress $RepairVmAddress
            $repairedAddress = $RepairVmAddress
            $ipAddress = $RepairVmAddress
            $sshReadySince = $null
            $deadline = (Get-Date).AddMinutes(10)
            Start-Sleep -Seconds 5
            continue
        }
        if ($sshReady) {
            if (-not $sshReadySince) { $sshReadySince = Get-Date }
            if ((Get-Date) -ge $sshReadySince.AddSeconds(30)) {
                Write-Host "`nThe application is not installed or is unhealthy. Deploying it now..." -ForegroundColor Cyan
                & $deployScript -VmName $VmName -VmIp $ipAddress -RootPath $RootPath
                if (Test-SepehrReady -Address $ipAddress) { exit 0 }
                throw "Automatic deployment did not become healthy. Review the newest deployment log in $RootPath\Logs."
            }
        } else {
            $sshReadySince = $null
        }
    }

    Write-Host "." -NoNewline
    Start-Sleep -Seconds 5
} while ((Get-Date) -lt $deadline)

Write-Host "`nThe VM is running, but the website did not become ready within ten minutes." -ForegroundColor Yellow
if ($ipAddress) {
    Write-Host "Last detected address: $ipAddress" -ForegroundColor Yellow
}
Write-Host "Review the newest deployment log in D:\Hyper-V\Logs." -ForegroundColor Yellow
exit 1
