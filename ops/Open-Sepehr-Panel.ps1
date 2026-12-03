#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [string]$VmName = "Sepehr-Panel-Server"
)

$ErrorActionPreference = "Stop"

Write-Host "Starting Sepehr Panel..." -ForegroundColor Cyan
$vm = Get-VM -Name $VmName -ErrorAction Stop
if ($vm.State -ne "Running") {
    Start-VM -Name $VmName | Out-Null
}

$deadline = (Get-Date).AddMinutes(10)
$ipAddress = $null
$webUrl = $null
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

    if ($ipAddress) {
        $webUrl = "http://${ipAddress}:3000"
        $apiUrl = "http://${ipAddress}:5000/health"
        try {
            $webResponse = Invoke-WebRequest -UseBasicParsing -Uri $webUrl -TimeoutSec 5
            $apiResponse = Invoke-WebRequest -UseBasicParsing -Uri $apiUrl -TimeoutSec 5
            if ($webResponse.StatusCode -ge 200 -and $webResponse.StatusCode -lt 500 -and $apiResponse.StatusCode -eq 200) {
                Write-Host "Sepehr Panel is ready: $webUrl" -ForegroundColor Green
                Start-Process $webUrl
                exit 0
            }
        } catch {
            # Ubuntu and the containers may still be starting.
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
