[CmdletBinding()]
param(
    [string]$Url = "http://localhost:3000",
    [int]$WaitSeconds = 180
)

$ErrorActionPreference = "Stop"
$deadline = (Get-Date).AddSeconds($WaitSeconds)

do {
    try {
        $response = Invoke-WebRequest -UseBasicParsing -Uri $Url -TimeoutSec 5
        if ($response.StatusCode -ge 200 -and $response.StatusCode -lt 500) {
            Start-Process $Url
            exit 0
        }
    } catch {}
    Start-Sleep -Seconds 3
} while ((Get-Date) -lt $deadline)

$message = "Sepehr Panel is not ready yet.`n`nThe shared server starts automatically. Wait a minute and open Sepehr Panel again.`n`nAddress: $Url"
try {
    Add-Type -AssemblyName PresentationFramework -ErrorAction Stop
    [System.Windows.MessageBox]::Show($message, "Sepehr Panel", "OK", "Information") | Out-Null
} catch {
    Write-Host $message
}
exit 1
