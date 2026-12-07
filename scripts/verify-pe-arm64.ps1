param(
    [Parameter(Mandatory = $true)]
    [string[]]$Paths
)

$ErrorActionPreference = 'Stop'

# PE COFF Machine constants
$MACHINE_NAMES = @{
    0x014C = 'x86 (IMAGE_FILE_MACHINE_I386)'
    0x8664 = 'x64 (IMAGE_FILE_MACHINE_AMD64)'
    0xAA64 = 'ARM64 (IMAGE_FILE_MACHINE_ARM64)'
    0xA641 = 'ARM64EC'
}

foreach ($path in $Paths) {
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Binary not found: $path"
    }

    $bytes = [System.IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $path).Path)
    if ($bytes.Length -lt 0x40 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) {
        throw "Not a valid PE file (missing MZ header): $path"
    }

    $peOffset = [BitConverter]::ToInt32($bytes, 0x3C)
    if ($bytes.Length -lt ($peOffset + 6) -or
        $bytes[$peOffset] -ne 0x50 -or $bytes[$peOffset + 1] -ne 0x45 -or
        $bytes[$peOffset + 2] -ne 0x00 -or $bytes[$peOffset + 3] -ne 0x00) {
        throw "Not a valid PE file (missing PE\0\0 signature): $path"
    }

    $machine = [BitConverter]::ToUInt16($bytes, $peOffset + 4)
    $machineHex = '0x{0:X4}' -f $machine
    $machineName = if ($MACHINE_NAMES.ContainsKey([int]$machine)) { $MACHINE_NAMES[[int]$machine] } else { 'Unknown' }
    $sizeBytes = $bytes.Length

    Write-Host "[PE CHECK] $path -> Machine: $machineHex ($machineName), Size: $sizeBytes bytes"

    if ($machine -ne 0xAA64) {
        throw "Expected ARM64 (0xAA64) binary, but got $machineHex ($machineName) for $path"
    }
}

Write-Host "All binaries verified as native Windows ARM64 (0xAA64)."
