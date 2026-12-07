#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Installs or upgrades ZeroTier One with native Windows ARM64 binaries.

.DESCRIPTION
    Supports both:
      1. Fresh install on Windows 11 ARM64 (service, signed ARM64 TAP driver, CLI wrappers, and optional Desktop Tray UI).
      2. Upgrading an existing official ZeroTier One installation to replace the emulated x64 daemon/UI with native ARM64 binaries while preserving identity and network configs.

.PARAMETER NoUI
    Skip installing and launching the ZeroTier Desktop Tray UI (headless/CLI-only mode).

.PARAMETER NoStart
    Do not start ZeroTierOneService or the Tray UI after installation.
#>
param(
    [switch]$NoUI,
    [switch]$NoStart
)

$ErrorActionPreference = 'Stop'

if ([System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne [System.Runtime.InteropServices.Architecture]::Arm64) {
    Write-Warning "This installer is intended for Windows ARM64. Detected OS architecture: $([System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture)"
}

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$daemonSrc = Join-Path $scriptDir 'zerotier-one_arm64.exe'
$uiSrc     = Join-Path $scriptDir 'zerotier_desktop_ui.exe'
$driverSrc = Join-Path $scriptDir 'driver-arm64'
$cliBatSrc = Join-Path $scriptDir 'zerotier-cli.bat'
$idBatSrc  = Join-Path $scriptDir 'zerotier-idtool.bat'

if (-not (Test-Path -LiteralPath $daemonSrc)) {
    throw "Missing zerotier-one_arm64.exe in $scriptDir"
}

$dataDir = Join-Path $env:ProgramData 'ZeroTier\One'
$appDir  = Join-Path $env:ProgramFiles 'ZeroTier\One'
$serviceName = 'ZeroTierOneService'
$daemonDst = Join-Path $dataDir 'zerotier-one_arm64.exe'
$uiDst     = Join-Path $appDir 'zerotier_desktop_ui.exe'

Write-Host "Stopping running ZeroTier processes and service (if any)..."
Get-Process -Name 'zerotier_desktop_ui' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
$existingSvc = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if ($existingSvc -and $existingSvc.Status -ne 'Stopped') {
    Stop-Service -Name $serviceName -Force -ErrorAction SilentlyContinue
    $existingSvc.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(15))
}
Get-Process -Name 'zerotier-one_arm64', 'zerotier-one_x64', 'zerotier-one_x86' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

Write-Host "Creating directories..."
New-Item -ItemType Directory -Force -Path $dataDir | Out-Null
New-Item -ItemType Directory -Force -Path $appDir | Out-Null

Write-Host "Copying native ARM64 daemon to $daemonDst..."
Copy-Item -LiteralPath $daemonSrc -Destination $daemonDst -Force

if (Test-Path -LiteralPath $driverSrc) {
    Write-Host "Copying official signed ARM64 TAP driver (zttap300) to $dataDir..."
    foreach ($drvFile in @('zttap300.sys', 'zttap300.inf', 'zttap300.cat')) {
        $srcFile = Join-Path $driverSrc $drvFile
        if (Test-Path -LiteralPath $srcFile) {
            Copy-Item -LiteralPath $srcFile -Destination (Join-Path $dataDir $drvFile) -Force
        }
    }
}

Write-Host "Installing CLI wrappers to $appDir..."
Copy-Item -LiteralPath $cliBatSrc -Destination (Join-Path $appDir 'zerotier-cli.bat') -Force
Copy-Item -LiteralPath $idBatSrc  -Destination (Join-Path $appDir 'zerotier-idtool.bat') -Force

# If an official x86 Program Files directory exists from a prior MSI install, update its CLI bat wrappers too
$legacyAppDir = Join-Path ${env:ProgramFiles(x86)} 'ZeroTier\One'
if ($legacyAppDir -and (Test-Path -LiteralPath $legacyAppDir)) {
    Write-Host "Updating legacy CLI wrappers in $legacyAppDir..."
    Copy-Item -LiteralPath $cliBatSrc -Destination (Join-Path $legacyAppDir 'zerotier-cli.bat') -Force
    Copy-Item -LiteralPath $idBatSrc  -Destination (Join-Path $legacyAppDir 'zerotier-idtool.bat') -Force
}

$installedUi = $false
if (-not $NoUI -and (Test-Path -LiteralPath $uiSrc)) {
    Write-Host "Installing native ARM64 Desktop Tray UI to $uiDst..."
    Copy-Item -LiteralPath $uiSrc -Destination $uiDst -Force
    $installedUi = $true

    # Update Run-at-startup registry key if it pointed to an older x64 Desktop UI
    $runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    if (Test-Path $runKey) {
        $currentVal = (Get-ItemProperty -Path $runKey -Name 'ZeroTierUI' -ErrorAction SilentlyContinue).ZeroTierUI
        if ($currentVal) {
            Set-ItemProperty -Path $runKey -Name 'ZeroTierUI' -Value $uiDst
        }
    }
}

Write-Host "Configuring Windows service '$serviceName'..."
$quotedBinPath = "`"$daemonDst`""
if ($existingSvc) {
    & sc.exe config $serviceName binPath= $quotedBinPath start= auto | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "sc.exe config failed with exit code $LASTEXITCODE" }
} else {
    & sc.exe create $serviceName binPath= $quotedBinPath start= auto DisplayName= "ZeroTier One" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "sc.exe create failed with exit code $LASTEXITCODE" }
    & sc.exe description $serviceName "Ethernet Virtualization Service" | Out-Null
    & sc.exe failure $serviceName reset= 86400 actions= restart/5000/restart/5000/restart/5000 | Out-Null
}

Write-Host "Ensuring Windows Firewall rules..."
$fwRuleName = 'ZeroTier One ARM64'
if (-not (Get-NetFirewallRule -DisplayName $fwRuleName -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -DisplayName $fwRuleName -Direction Inbound -Program $daemonDst -Action Allow -Profile Any -Group 'ZeroTierOne' | Out-Null
}
if (-not (Get-NetFirewallRule -DisplayName 'ZeroTier UDP/9993 In' -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -DisplayName 'ZeroTier UDP/9993 In' -Direction Inbound -Protocol UDP -LocalPort 9993 -Action Allow -Profile Any -Group 'ZeroTierOne' | Out-Null
}

Write-Host "Ensuring $appDir is in system PATH..."
$machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
$pathEntries = $machinePath -split ';' | Where-Object { $_ -ne '' }
if ($pathEntries -notcontains $appDir) {
    [Environment]::SetEnvironmentVariable('Path', "$appDir;$machinePath", 'Machine')
}

if (-not $NoStart) {
    Write-Host "Starting $serviceName..."
    Start-Service -Name $serviceName
    Start-Sleep -Seconds 2
    $svc = Get-Service -Name $serviceName
    Write-Host "Service status: $($svc.Status)"

    if ($installedUi) {
        Write-Host "Launching ZeroTier Desktop Tray UI..."
        Start-Process -FilePath $uiDst
    }
}

Write-Host ""
Write-Host "ZeroTier One Windows ARM64 installation complete!"
Write-Host "  Daemon : $daemonDst"
if ($installedUi) {
    Write-Host "  UI     : $uiDst"
}
Write-Host "  CLI    : $appDir\zerotier-cli.bat"
Write-Host "Open a new terminal and run: zerotier-cli info"
