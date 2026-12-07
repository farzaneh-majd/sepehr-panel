#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [string]$VmName = "Sepehr-Panel-Server",
    [string]$RootPath = "D:\Hyper-V",
    [string]$VmAddress = "192.168.253.2",
    [string]$PrivatePrefix = "192.168.253.0/24",
    [string]$HostPrivateAddress = "192.168.253.1"
)

$ErrorActionPreference = "Stop"
$logRoot = Join-Path $RootPath "Logs"
New-Item -ItemType Directory -Force -Path $logRoot | Out-Null
$logPath = Join-Path $logRoot "machine-startup.log"

function Write-StartupLog([string]$Message) {
    $line = "{0:u} {1}" -f (Get-Date), $Message
    Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
}

try {
    Write-StartupLog "Starting machine-level Sepehr Panel service."
    $vm = Get-VM -Name $VmName -ErrorAction Stop
    $adapter = Get-VMNetworkAdapter -VMName $VmName | Select-Object -First 1
    if (-not $adapter.SwitchName) { throw "The VM network adapter is disconnected." }

    $hostAdapter = Get-NetAdapter -Name "vEthernet ($($adapter.SwitchName))" -ErrorAction Stop
    if (-not (Get-NetIPAddress -InterfaceIndex $hostAdapter.ifIndex -AddressFamily IPv4 -IPAddress $HostPrivateAddress -ErrorAction SilentlyContinue)) {
        New-NetIPAddress -InterfaceIndex $hostAdapter.ifIndex -IPAddress $HostPrivateAddress -PrefixLength 24 -SkipAsSource $true | Out-Null
    }

    $natName = "Sepehr-Panel-Private-NAT"
    if (-not (Get-NetNat -Name $natName -ErrorAction SilentlyContinue)) {
        New-NetNat -Name $natName -InternalIPInterfaceAddressPrefix $PrivatePrefix | Out-Null
    }

    Set-Service -Name iphlpsvc -StartupType Automatic
    Start-Service -Name iphlpsvc
    & netsh.exe interface portproxy delete v4tov4 listenaddress=0.0.0.0 listenport=3000 2>$null | Out-Null
    & netsh.exe interface portproxy add v4tov4 listenaddress=0.0.0.0 listenport=3000 connectaddress=$VmAddress connectport=3000 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "The web port-forwarding rule could not be created." }

    if (-not (Get-NetFirewallRule -DisplayName "Sepehr Panel Web" -ErrorAction SilentlyContinue)) {
        New-NetFirewallRule -DisplayName "Sepehr Panel Web" -Direction Inbound -Action Allow -Protocol TCP -LocalPort 3000 -RemoteAddress LocalSubnet -Profile Any | Out-Null
    }

    if ($vm.State -ne "Running") { Start-VM -Name $VmName | Out-Null }

    $deadline = (Get-Date).AddMinutes(10)
    do {
        try {
            $response = Invoke-WebRequest -UseBasicParsing -Uri "http://localhost:3000" -TimeoutSec 5
            if ($response.StatusCode -ge 200 -and $response.StatusCode -lt 500) {
                Write-StartupLog "Sepehr Panel is healthy at http://localhost:3000."
                exit 0
            }
        } catch {}
        Start-Sleep -Seconds 5
    } while ((Get-Date) -lt $deadline)

    throw "The VM started, but the website did not become healthy within ten minutes."
} catch {
    Write-StartupLog "ERROR: $($_.Exception.Message)"
    exit 1
}
