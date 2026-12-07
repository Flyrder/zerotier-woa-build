param(
    [Parameter(Mandatory = $true)]
    [string]$VcxprojPath
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $VcxprojPath)) {
    throw "ZeroTierOne.vcxproj not found at: $VcxprojPath"
}

Write-Host "Patching $VcxprojPath for clean Windows ARM64 build..."

[xml]$xml = Get-Content -LiteralPath $VcxprojPath -Raw -Encoding UTF8
$ns = New-Object System.Xml.XmlNamespaceManager($xml.NameTable)
$ns.AddNamespace('msb', 'http://schemas.microsoft.com/developer/msbuild/2003')

# 1. Remove bogus x86 SSE2 flags on ARM64 configurations (prevents cl warning D9002)
$sseNodes = $xml.SelectNodes("//msb:EnableEnhancedInstructionSet[contains(@Condition, '|ARM64') and text()='StreamingSIMDExtensions2']", $ns)
foreach ($node in $sseNodes) {
    Write-Host "  - Removing invalid SSE2 flag for $($node.Condition)"
    $null = $node.ParentNode.RemoveChild($node)
}

# 2. Patch Release|ARM64 ClCompile settings
$releaseArm64Compile = $xml.SelectSingleNode("//msb:ItemDefinitionGroup[@Condition=`"'`$(Configuration)|`$(Platform)'=='Release|ARM64'`"]/msb:ClCompile", $ns)
if (-not $releaseArm64Compile) {
    throw "Could not find Release|ARM64 ItemDefinitionGroup/ClCompile in $VcxprojPath"
}

# 2a. Fix ZT_BUILD_ARCHITECTURE=2 (x64) -> 4 (ZT_ARCHITECTURE_ARM64)
$defsNode = $releaseArm64Compile.SelectSingleNode('msb:PreprocessorDefinitions', $ns)
if ($defsNode) {
    $oldDefs = $defsNode.InnerText
    $newDefs = $oldDefs -replace 'ZT_BUILD_ARCHITECTURE=2', 'ZT_BUILD_ARCHITECTURE=4'
    # Disable auto-update on custom ARM64 builds so upstream x64 updaters don't overwrite the ARM64 binary
    $newDefs = $newDefs -replace 'ZT_SOFTWARE_UPDATE_DEFAULT="apply"', 'ZT_SOFTWARE_UPDATE_DEFAULT="disable"'
    if ($newDefs -ne $oldDefs) {
        $defsNode.InnerText = $newDefs
        Write-Host "  - Updated PreprocessorDefinitions: ZT_BUILD_ARCHITECTURE=4, ZT_SOFTWARE_UPDATE_DEFAULT=`"disable`""
    }
}

# 2b. Align RuntimeTypeInfo with Release|x64 (true)
$rttiNode = $releaseArm64Compile.SelectSingleNode('msb:RuntimeTypeInfo', $ns)
if ($rttiNode -and $rttiNode.InnerText -ne 'true') {
    $rttiNode.InnerText = 'true'
    Write-Host "  - Set Release|ARM64 RuntimeTypeInfo=true (matching Release|x64)"
}

# Save preserving UTF-8 with BOM (standard for VS .vcxproj files)
$settings = New-Object System.Xml.XmlWriterSettings
$settings.Indent = $true
$settings.Encoding = New-Object System.Text.UTF8Encoding($true)
$settings.NewLineChars = "`r`n"

$writer = [System.Xml.XmlWriter]::Create((Resolve-Path -LiteralPath $VcxprojPath).Path, $settings)
try {
    $xml.Save($writer)
} finally {
    $writer.Close()
}

Write-Host "Patch complete."
