#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Uninstalls ZeroTier One Windows ARM64 service and application files.

.PARAMETER PurgeData
    Also delete C:\ProgramData\ZeroTier\One (identity keys, network configs, auth token).
    By default, user data in ProgramData is preserved.
#>
param(
    [switch]$PurgeData
)

$ErrorActionPreference = 'Stop'

$serviceName = 'ZeroTierOneService'
$dataDir = Join-Path $env:ProgramData 'ZeroTier\One'
$appDir  = Join-Path $env:ProgramFiles 'ZeroTier\One'

Write-Host "Stopping ZeroTier UI and service..."
Get-Process -Name 'zerotier_desktop_ui' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
$svc = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if ($svc) {
    if ($svc.Status -ne 'Stopped') {
        Stop-Service -Name $serviceName -Force -ErrorAction SilentlyContinue
        $svc.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(15))
    }
    Write-Host "Removing Windows service '$serviceName'..."
    & sc.exe delete $serviceName | Out-Null
}

Write-Host "Removing firewall rules..."
Get-NetFirewallRule -DisplayName 'ZeroTier One ARM64' -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue

Write-Host "Removing startup entry..."
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
if (Test-Path $runKey) {
    Remove-ItemProperty -Path $runKey -Name 'ZeroTierUI' -ErrorAction SilentlyContinue
}

if (Test-Path -LiteralPath $appDir) {
    Write-Host "Removing $appDir..."
    Remove-Item -LiteralPath $appDir -Recurse -Force
}

Write-Host "Removing $appDir from system PATH..."
$machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
$newPath = ($machinePath -split ';' | Where-Object { $_ -ne '' -and $_ -ne $appDir }) -join ';'
[Environment]::SetEnvironmentVariable('Path', $newPath, 'Machine')

if ($PurgeData) {
    if (Test-Path -LiteralPath $dataDir) {
        Write-Host "Purging $dataDir..."
        Remove-Item -LiteralPath $dataDir -Recurse -Force
    }
} else {
    Write-Host "Preserved data directory: $dataDir (pass -PurgeData to delete it)."
}

Write-Host "Uninstall complete."
