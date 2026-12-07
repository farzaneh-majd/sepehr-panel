#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [string]$VmName = "Sepehr-Panel-Server",
    [string]$RootPath = "D:\Hyper-V",
    [string]$PrivatePrefix = "192.168.253.0/24",
    [string]$HostPrivateAddress = "192.168.253.1",
    [string]$VmPrivateAddress = "192.168.253.2"
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$vm = Get-VM -Name $VmName -ErrorAction Stop
$vmAdapter = Get-VMNetworkAdapter -VMName $VmName | Select-Object -First 1
if (-not $vmAdapter.SwitchName) { throw "The VM network adapter is not connected to a virtual switch." }

$hostAdapterName = "vEthernet ($($vmAdapter.SwitchName))"
$hostAdapter = Get-NetAdapter -Name $hostAdapterName -ErrorAction Stop
$sshPrivateKey = Join-Path $env:USERPROFILE ".ssh\sepehr_panel_ed25519"
$sshPublicKeyPath = "$sshPrivateKey.pub"
if (-not (Test-Path -LiteralPath $sshPublicKeyPath)) {
    if (-not (Test-Path -LiteralPath $sshPrivateKey)) { throw "The Sepehr Panel SSH key was not found." }
    $generatedPublicKey = & ssh-keygen.exe -y -f $sshPrivateKey
    if ($LASTEXITCODE -ne 0 -or -not $generatedPublicKey) { throw "The public SSH key could not be recovered." }
    [IO.File]::WriteAllText($sshPublicKeyPath, (($generatedPublicKey | Select-Object -First 1).Trim() + "`n"), (New-Object System.Text.UTF8Encoding($false)))
}
$sshPublicKey = (Get-Content -LiteralPath $sshPublicKeyPath -Raw).Trim()
if (-not $sshPublicKey.StartsWith("ssh-")) { throw "The Sepehr Panel public SSH key is invalid." }
$seedDrive = Get-VMHardDiskDrive -VMName $VmName |
    Where-Object { $_.Path -and (Split-Path -Leaf $_.Path) -like "*-cidata.vhdx" } |
    Select-Object -First 1
if (-not $seedDrive) { throw "The VM cloud-init configuration disk was not found." }

Write-Host "`nThe VM did not receive an IPv4 address from the physical network." -ForegroundColor Yellow
Write-Host "This repair will:" -ForegroundColor White
Write-Host "  - preserve the Ubuntu/application virtual disk;" -ForegroundColor White
Write-Host "  - configure the private VM address $VmPrivateAddress;" -ForegroundColor White
Write-Host "  - provide outbound access through Windows NAT; and" -ForegroundColor White
Write-Host "  - expose Sepehr Panel on this Windows computer at port 3000." -ForegroundColor White
Write-Host "It does not format or repartition any physical drive." -ForegroundColor Green

$confirmation = Read-Host "Type REPAIR to continue"
if ($confirmation -cne "REPAIR") {
    Write-Host "Network repair cancelled." -ForegroundColor Yellow
    return
}

$conflictingAddress = Get-NetIPAddress -AddressFamily IPv4 -IPAddress $HostPrivateAddress -ErrorAction SilentlyContinue |
    Where-Object InterfaceIndex -ne $hostAdapter.ifIndex
if ($conflictingAddress) {
    throw "$HostPrivateAddress is already assigned to another Windows interface. No changes were made."
}

if (-not (Get-NetIPAddress -InterfaceIndex $hostAdapter.ifIndex -AddressFamily IPv4 -IPAddress $HostPrivateAddress -ErrorAction SilentlyContinue)) {
    New-NetIPAddress -InterfaceIndex $hostAdapter.ifIndex -IPAddress $HostPrivateAddress -PrefixLength 24 -SkipAsSource $true | Out-Null
}

$natName = "Sepehr-Panel-Private-NAT"
$existingNat = Get-NetNat -Name $natName -ErrorAction SilentlyContinue
if ($existingNat -and $existingNat.InternalIPInterfaceAddressPrefix -ne $PrivatePrefix) {
    throw "A NAT named '$natName' already exists with a different network prefix."
}
if (-not $existingNat) {
    New-NetNat -Name $natName -InternalIPInterfaceAddressPrefix $PrivatePrefix | Out-Null
}

$dnsAddresses = Get-DnsClientServerAddress -InterfaceIndex $hostAdapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Select-Object -ExpandProperty ServerAddresses -ErrorAction SilentlyContinue |
    Where-Object { $_ -match '^\d{1,3}(\.\d{1,3}){3}$' } |
    Select-Object -Unique
if (-not $dnsAddresses) { $dnsAddresses = @("1.1.1.1", "8.8.8.8") }
$dnsYaml = ($dnsAddresses | ForEach-Object { "        - $_" }) -join "`n"
$formattedMac = (($vmAdapter.MacAddress -split '(.{2})' | Where-Object { $_ }) -join ':').ToLowerInvariant()

if ($vm.State -ne "Off") {
    Write-Host "Stopping the VM so its configuration disk can be updated..." -ForegroundColor Cyan
    try {
        Stop-VM -Name $VmName -Force -ErrorAction Stop
    } catch {
        Write-Host "The guest did not respond to a graceful shutdown. Hyper-V will now power off only this VM." -ForegroundColor Yellow
        Write-Host "The physical drives and the VM's application disk will not be formatted or repartitioned." -ForegroundColor Green
        Stop-VM -Name $VmName -TurnOff -Force -ErrorAction Stop
    }
    $stopDeadline = (Get-Date).AddMinutes(2)
    do {
        Start-Sleep -Seconds 2
        $vm = Get-VM -Name $VmName
    } while ($vm.State -ne "Off" -and (Get-Date) -lt $stopDeadline)
    if ($vm.State -ne "Off") {
        throw "The VM did not stop within two minutes. Its configuration disk was not changed."
    }
}

$mountedSeed = $null
try {
    $mountedSeed = Mount-VHD -Path $seedDrive.Path -Passthru
    $partition = Get-Partition -DiskNumber $mountedSeed.DiskNumber |
        Where-Object {
            $volume = $_ | Get-Volume -ErrorAction SilentlyContinue
            $volume -and $volume.FileSystemLabel -eq "CIDATA"
        } |
        Select-Object -First 1
    if (-not $partition) { throw "The CIDATA volume was not found on the configuration disk." }
    if (-not $partition.DriveLetter) {
        $partition | Add-PartitionAccessPath -AssignDriveLetter
        $partition = Get-Partition -DiskNumber $mountedSeed.DiskNumber -PartitionNumber $partition.PartitionNumber
    }
    $seedRoot = "$($partition.DriveLetter):\"
    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    foreach ($name in @("network-config", "meta-data", "user-data")) {
        $path = Join-Path $seedRoot $name
        if (Test-Path -LiteralPath $path) { Copy-Item -LiteralPath $path -Destination "$path.backup-$stamp" -Force }
    }

    $networkConfig = @"
version: 2
ethernets:
  sepehr_private:
    match:
      macaddress: '$formattedMac'
    dhcp4: false
    dhcp6: false
    addresses:
      - $VmPrivateAddress/24
    routes:
      - to: 0.0.0.0/0
        via: $HostPrivateAddress
    nameservers:
      addresses:
$dnsYaml
"@
    $metaData = @"
instance-id: sepehr-panel-network-repair-$stamp
local-hostname: sepehr-panel
"@
    # A cloud-boothook is used deliberately here instead of the normal users
    # cloud-config module.  Recovery can happen after the original cloud-init
    # instance has partially completed, and the boothook runs early enough to
    # restore the administrator account and SSH before later modules run.
    $userData = @"
#cloud-boothook
#!/bin/sh
set -eu

if ! id -u sepehradmin >/dev/null 2>&1; then
    useradd --create-home --shell /bin/bash --groups adm,sudo sepehradmin
fi

install -d -m 0700 -o sepehradmin -g sepehradmin /home/sepehradmin/.ssh
cat > /home/sepehradmin/.ssh/authorized_keys <<'SEPEHR_PUBLIC_KEY'
$sshPublicKey
SEPEHR_PUBLIC_KEY
chown sepehradmin:sepehradmin /home/sepehradmin/.ssh/authorized_keys
chmod 0600 /home/sepehradmin/.ssh/authorized_keys
passwd --lock sepehradmin >/dev/null 2>&1 || true

cat > /etc/sudoers.d/90-sepehradmin <<'SEPEHR_SUDOERS'
sepehradmin ALL=(ALL) NOPASSWD:ALL
SEPEHR_SUDOERS
chmod 0440 /etc/sudoers.d/90-sepehradmin

install -d -m 0755 /etc/ssh/sshd_config.d
cat > /etc/ssh/sshd_config.d/99-sepehr-panel.conf <<'SEPEHR_SSHD'
PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no
SEPEHR_SSHD

systemctl enable ssh >/dev/null 2>&1 || true
systemctl restart ssh >/dev/null 2>&1 || systemctl restart sshd >/dev/null 2>&1 || true
touch /var/lib/cloud/sepehr-ssh-recovered
"@
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText((Join-Path $seedRoot "network-config"), $networkConfig, $utf8NoBom)
    [IO.File]::WriteAllText((Join-Path $seedRoot "meta-data"), $metaData, $utf8NoBom)
    [IO.File]::WriteAllText((Join-Path $seedRoot "user-data"), $userData, $utf8NoBom)
} finally {
    if ($mountedSeed) { Dismount-VHD -Path $seedDrive.Path -ErrorAction SilentlyContinue }
}

& netsh.exe interface portproxy delete v4tov4 listenaddress=0.0.0.0 listenport=3000 2>$null | Out-Null
& netsh.exe interface portproxy add v4tov4 listenaddress=0.0.0.0 listenport=3000 connectaddress=$VmPrivateAddress connectport=3000 | Out-Null
if ($LASTEXITCODE -ne 0) { throw "Creating the Windows port forwarding rule failed." }

$firewallName = "Sepehr Panel Web"
if (-not (Get-NetFirewallRule -DisplayName $firewallName -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -DisplayName $firewallName -Direction Inbound -Action Allow -Protocol TCP -LocalPort 3000 -RemoteAddress LocalSubnet -Profile Any | Out-Null
}

Write-Host "Starting the repaired VM..." -ForegroundColor Cyan
Start-VM -Name $VmName | Out-Null

$sshReady = $false
for ($attempt = 1; $attempt -le 120; $attempt++) {
    $sshProbe = & ssh.exe -i $sshPrivateKey `
        -o BatchMode=yes `
        -o StrictHostKeyChecking=no `
        -o UserKnownHostsFile=NUL `
        -o ConnectTimeout=5 `
        "sepehradmin@$VmPrivateAddress" `
        "test -f /var/lib/cloud/sepehr-ssh-recovered && echo SEPEHR_SSH_READY" 2>$null
    if ($LASTEXITCODE -eq 0 -and $sshProbe -contains "SEPEHR_SSH_READY") {
        $sshReady = $true
        break
    }
    Start-Sleep -Seconds 5
}
if (-not $sshReady) { throw "The VM was assigned $VmPrivateAddress, but key-authenticated SSH did not become ready within ten minutes." }

Write-Host "VM networking and SSH are ready at $VmPrivateAddress." -ForegroundColor Green
Write-Host "After deployment, team access will be: http://$env:COMPUTERNAME`:3000" -ForegroundColor Green
