#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [string]$VmName = "Sepehr-Panel-Server",
    [string]$VmIp,
    [string]$RootPath = "D:\Hyper-V"
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$logRoot = Join-Path $RootPath "Logs"
$tempRoot = Join-Path $RootPath "Temp"
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$logPath = Join-Path $logRoot "deploy-$stamp.log"
$archivePath = Join-Path $tempRoot "sepehr-panel-$stamp.tar.gz"
$sshKey = Join-Path $env:USERPROFILE ".ssh\sepehr_panel_ed25519"
$remoteArchive = "/tmp/sepehr-panel-$stamp.tar.gz"
$transcriptStarted = $false
$deploymentVersion = (& git.exe -C $repoRoot rev-parse HEAD 2>$null | Select-Object -First 1)
if (-not $deploymentVersion) { $deploymentVersion = $stamp }
$deploymentVersion = $deploymentVersion.Trim()

New-Item -ItemType Directory -Force -Path $logRoot, $tempRoot | Out-Null
Start-Transcript -Path $logPath -Force | Out-Null
$transcriptStarted = $true
trap {
    Write-Host "`nDeployment failed. Full log: $logPath" -ForegroundColor Red
    if ($transcriptStarted) { Stop-Transcript -ErrorAction SilentlyContinue | Out-Null }
    break
}

function Write-Step([string]$Message) {
    Write-Host "`n==> $Message" -ForegroundColor Cyan
}

function Invoke-Ssh([string]$Command) {
    # Windows PowerShell 5 converts piped text back to CRLF. Write UTF-8 bytes
    # directly so bash never receives stray carriage returns.
    $unixCommand = $Command.Replace("`r", "") + "`n"
    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = "ssh.exe"
    $escapedKey = $sshKey.Replace('"', '\"')
    $startInfo.Arguments = "-i `"$escapedKey`" -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=15 -o ServerAliveInterval=15 -o ServerAliveCountMax=20 sepehradmin@$VmIp bash -s"
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardInput = $true
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $startInfo
    if (-not $process.Start()) { throw "Could not start ssh.exe." }
    $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($unixCommand)
    $process.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
    $process.StandardInput.Close()
    $process.WaitForExit()
    if ($process.ExitCode -ne 0) { throw "Remote command failed with SSH exit code $($process.ExitCode)." }
}

function Wait-SepehrGuestReady {
    $guestDeadline = (Get-Date).AddMinutes(10)
    $attempt = 0
    do {
        $attempt++
        try {
            Invoke-Ssh "timeout 120s cloud-init status --wait >/dev/null 2>&1 || true; test -f /var/lib/cloud/instance/boot-finished; echo SSH_STABLE; hostname; df -h /"
            Write-Host "Ubuntu cloud-init and SSH are stable." -ForegroundColor Green
            return
        } catch {
            Write-Host "Ubuntu is still completing first-boot initialization (attempt $attempt). Retrying..." -ForegroundColor Yellow
            Start-Sleep -Seconds 10
        }
    } while ((Get-Date) -lt $guestDeadline)

    throw "Ubuntu SSH did not remain stable within ten minutes."
}

Write-Step "Locating the running Ubuntu VM"
$vm = Get-VM -Name $VmName -ErrorAction Stop
if ($vm.State -ne "Running") { Start-VM -Name $VmName | Out-Null }

if (-not $VmIp) {
    $adapter = Get-VMNetworkAdapter -VMName $VmName
    $VmIp = $adapter.IPAddresses |
        Where-Object { $_ -match '^\d{1,3}(\.\d{1,3}){3}$' -and $_ -notlike '169.254.*' } |
        Select-Object -First 1

    if (-not $VmIp -and $adapter.MacAddress) {
        $formattedMac = (($adapter.MacAddress -split '(.{2})' | Where-Object { $_ }) -join '-').ToUpperInvariant()
        $VmIp = Get-NetNeighbor -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.LinkLayerAddress.ToUpperInvariant() -eq $formattedMac -and $_.State -ne 'Unreachable' } |
            Select-Object -ExpandProperty IPAddress -First 1
    }
}

if (-not $VmIp) { throw "Could not discover the VM IPv4 address." }
Write-Host "VM address: $VmIp" -ForegroundColor Green

if (-not (Test-Path -LiteralPath $sshKey)) { throw "SSH key not found: $sshKey" }
if (-not (Test-NetConnection -ComputerName $VmIp -Port 22 -InformationLevel Quiet -WarningAction SilentlyContinue)) {
    throw "SSH is not reachable at ${VmIp}:22."
}
Wait-SepehrGuestReady

Write-Step "Packaging the current Sepehr Panel working tree"
if (Test-Path -LiteralPath $archivePath) { Remove-Item -LiteralPath $archivePath -Force }
& tar.exe -czf $archivePath `
    --exclude=.git `
    --exclude=node_modules `
    --exclude=.next `
    --exclude=backups `
    --exclude='backend/*/bin' `
    --exclude='backend/*/obj' `
    -C $repoRoot .
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $archivePath)) {
    throw "Creating the application archive failed."
}

Write-Step "Copying the application into Ubuntu"
& scp.exe -i $sshKey -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o ConnectTimeout=30 $archivePath "sepehradmin@${VmIp}:$remoteArchive"
if ($LASTEXITCODE -ne 0) { throw "Copying the application archive failed." }

$remoteScript = @'
set -euo pipefail

echo '==> Preparing /opt/sepehr-panel'
sudo install -d -o sepehradmin -g sepehradmin /opt/sepehr-panel
find /opt/sepehr-panel -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
tar -xzf '__REMOTE_ARCHIVE__' -C /opt/sepehr-panel
rm -f '__REMOTE_ARCHIVE__'
cd /opt/sepehr-panel

if [ ! -f .env ]; then
  cp .env.example .env
  mysql_password="$(cat /proc/sys/kernel/random/uuid | tr -d '-')"
  mysql_root_password="$(cat /proc/sys/kernel/random/uuid | tr -d '-')"
  jwt_key="$(cat /proc/sys/kernel/random/uuid | tr -d '-')$(cat /proc/sys/kernel/random/uuid | tr -d '-')"
  sed -i "s|^MYSQL_PASSWORD=.*$|MYSQL_PASSWORD=$mysql_password|" .env
  sed -i "s|^MYSQL_ROOT_PASSWORD=.*$|MYSQL_ROOT_PASSWORD=$mysql_root_password|" .env
  sed -i "s|^JWT_KEY=.*$|JWT_KEY=$jwt_key|" .env
  sed -i 's|^SEED_TEAM_PASSWORD=.*$|SEED_TEAM_PASSWORD=123456789|' .env
fi
sed -i 's|^WEB_ORIGIN=.*$|WEB_ORIGIN=http://__VM_IP__:3000|' .env
sed -i 's|^WEB_PORT=.*$|WEB_PORT=3000|' .env

echo '==> Installing Docker Engine and Compose'
if ! command -v docker >/dev/null 2>&1; then
  sudo apt-get update
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io docker-compose-v2 ca-certificates curl
fi
sudo systemctl enable --now docker
sudo usermod -aG docker sepehradmin

echo '==> Building and starting Sepehr Panel'
sudo docker compose up -d --build

echo '==> Installing the boot-time application service'
sudo tee /etc/systemd/system/sepehr-panel.service >/dev/null <<'SEPEHR_SERVICE'
[Unit]
Description=Sepehr Panel Docker application
Requires=docker.service
After=docker.service network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=/opt/sepehr-panel
ExecStart=/usr/bin/docker compose up -d
ExecStop=/usr/bin/docker compose stop
TimeoutStartSec=0

[Install]
WantedBy=multi-user.target
SEPEHR_SERVICE
sudo systemctl daemon-reload
sudo systemctl enable sepehr-panel.service

echo '==> Waiting for the API and website'
ready=0
for attempt in $(seq 1 120); do
  if curl -fsS http://127.0.0.1:5000/health >/dev/null && curl -fsS http://127.0.0.1:3000/ >/dev/null; then
    ready=1
    break
  fi
  sleep 5
done

sudo docker compose ps
if [ "$ready" -ne 1 ]; then
  sudo docker compose logs --tail=120
  exit 1
fi

printf '%s\n' '__DEPLOYMENT_VERSION__' > /opt/sepehr-panel/.sepehr-deployment-version
echo 'SEPEHR_DEPLOYMENT_READY'
'@
$remoteScript = $remoteScript.Replace('__REMOTE_ARCHIVE__', $remoteArchive).Replace('__VM_IP__', $VmIp).Replace('__DEPLOYMENT_VERSION__', $deploymentVersion)
Invoke-Ssh $remoteScript

Write-Step "Verifying the application from Windows"
$webUrl = "http://${VmIp}:3000"
$apiUrl = "http://${VmIp}:5000/health"
$webResponse = Invoke-WebRequest -UseBasicParsing -Uri $webUrl -TimeoutSec 20
$apiResponse = Invoke-WebRequest -UseBasicParsing -Uri $apiUrl -TimeoutSec 20
if ($webResponse.StatusCode -ne 200 -or $apiResponse.StatusCode -ne 200) {
    throw "Host verification failed. Web=$($webResponse.StatusCode), API=$($apiResponse.StatusCode)."
}

Remove-Item -LiteralPath $archivePath -Force -ErrorAction SilentlyContinue
Write-Host "`nSepehr Panel is ready: $webUrl" -ForegroundColor Green
Write-Host "Deployment log: $logPath" -ForegroundColor White
Start-Process $webUrl

if ($transcriptStarted) {
    Stop-Transcript | Out-Null
}
