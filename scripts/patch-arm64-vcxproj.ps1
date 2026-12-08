param(
    [Parameter(Mandatory = $true)]
    [string]$VcxprojPath
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $VcxprojPath)) {
    throw "ZeroTierOne.vcxproj not found at: $VcxprojPath"
}

$resolvedVcxproj = (Resolve-Path -LiteralPath $VcxprojPath).Path
$repoRoot = (Resolve-Path -LiteralPath (Join-Path (Split-Path -Parent $resolvedVcxproj) '..\..')).Path

Write-Host "Patching $resolvedVcxproj (repo root: $repoRoot) for clean Windows ARM64 build..."

[xml]$xml = Get-Content -LiteralPath $resolvedVcxproj -Raw -Encoding UTF8
$ns = New-Object System.Xml.XmlNamespaceManager($xml.NameTable)
$ns.AddNamespace('msb', 'http://schemas.microsoft.com/developer/msbuild/2003')

# 1. Remove bogus x86 SSE2 flags on ARM64 configurations (prevents cl warning D9002)
$sseNodes = $xml.SelectNodes("//msb:EnableEnhancedInstructionSet[contains(@Condition, '|ARM64') and text()='StreamingSIMDExtensions2']", $ns)
foreach ($node in $sseNodes) {
    Write-Host "  - Removing invalid SSE2 flag for $($node.Condition)"
    $null = $node.ParentNode.RemoveChild($node)
}

# 2. Disable unused MFC on Release|ARM64 so v143 (VS 2022) builds cleanly without ARM64 ATL/MFC libraries
$releaseArm64Config = $xml.SelectSingleNode("//msb:PropertyGroup[@Condition=`"'`$(Configuration)|`$(Platform)'=='Release|ARM64'`" and @Label='Configuration']", $ns)
if (-not $releaseArm64Config) {
    throw "Could not find Release|ARM64 Configuration PropertyGroup in $resolvedVcxproj"
}
$mfcNode = $releaseArm64Config.SelectSingleNode('msb:UseOfMfc', $ns)
if ($mfcNode -and $mfcNode.InnerText -ne 'false') {
    $mfcNode.InnerText = 'false'
    Write-Host "  - Set Release|ARM64 UseOfMfc=false (MFC/ATL are unused)"
}

# 3. Patch Release|ARM64 ClCompile settings
$releaseArm64Compile = $xml.SelectSingleNode("//msb:ItemDefinitionGroup[@Condition=`"'`$(Configuration)|`$(Platform)'=='Release|ARM64'`"]/msb:ClCompile", $ns)
if (-not $releaseArm64Compile) {
    throw "Could not find Release|ARM64 ItemDefinitionGroup/ClCompile in $resolvedVcxproj"
}

# 3a. Fix ZT_BUILD_ARCHITECTURE=2 (x64) -> 4 (ZT_ARCHITECTURE_ARM64)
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

# 3b. Align RuntimeTypeInfo with Release|x64 (true)
$rttiNode = $releaseArm64Compile.SelectSingleNode('msb:RuntimeTypeInfo', $ns)
if ($rttiNode -and $rttiNode.InnerText -ne 'true') {
    $rttiNode.InnerText = 'true'
    Write-Host "  - Set Release|ARM64 RuntimeTypeInfo=true (matching Release|x64)"
}

# 4. Link shlwapi.lib explicitly (PathIsDirectoryA in FileDB.cpp was previously pulled in transitively by MFC headers)
$releaseArm64Link = $xml.SelectSingleNode("//msb:ItemDefinitionGroup[@Condition=`"'`$(Configuration)|`$(Platform)'=='Release|ARM64'`"]/msb:Link/msb:AdditionalDependencies", $ns)
if (-not $releaseArm64Link) {
    throw "Could not find Release|ARM64 Link/AdditionalDependencies in $resolvedVcxproj"
}
if ($releaseArm64Link.InnerText -notmatch '(?i)\bshlwapi\.lib\b') {
    $releaseArm64Link.InnerText = "shlwapi.lib;" + $releaseArm64Link.InnerText
    Write-Host "  - Added shlwapi.lib to Release|ARM64 AdditionalDependencies"
}

# Save .vcxproj preserving UTF-8 with BOM (standard for VS .vcxproj files)
$settings = New-Object System.Xml.XmlWriterSettings
$settings.Indent = $true
$settings.Encoding = New-Object System.Text.UTF8Encoding($true)
$settings.NewLineChars = "`r`n"

$writer = [System.Xml.XmlWriter]::Create($resolvedVcxproj, $settings)
try {
    $xml.Save($writer)
} finally {
    $writer.Close()
}

# 5. Remove dead ATL/MFC includes so v143 compiles cleanly without ARM64 ATL/MFC headers
foreach ($relPath in @('one.cpp', 'osdep\WindowsEthernetTap.cpp')) {
    $fullPath = Join-Path $repoRoot $relPath
    if (Test-Path -LiteralPath $fullPath) {
        $src = Get-Content -LiteralPath $fullPath -Raw
        $updated = $src -replace '(?m)^#include <atlbase\.h>\r?\n', ''
        if ($updated -ne $src) {
            Set-Content -LiteralPath $fullPath -Value $updated -NoNewline
            Write-Host "  - Removed unused #include <atlbase.h> from $relPath"
        }
    }
}

$rcPath = Join-Path $repoRoot 'windows\ZeroTierOne\ZeroTierOne.rc'
if (Test-Path -LiteralPath $rcPath) {
    $rcBytes = [System.IO.File]::ReadAllBytes($rcPath)
    $isUtf16Le = ($rcBytes.Length -ge 2 -and $rcBytes[0] -eq 0xFF -and $rcBytes[1] -eq 0xFE)
    $rcEnc = if ($isUtf16Le) { [System.Text.Encoding]::Unicode } else { New-Object System.Text.UTF8Encoding($false) }
    $rcSrc = [System.IO.File]::ReadAllText($rcPath, $rcEnc)
    $rcUpdated = $rcSrc -replace '#include "afxres\.h"', '#include <winres.h>'
    if ($rcUpdated -ne $rcSrc) {
        [System.IO.File]::WriteAllText($rcPath, $rcUpdated, $rcEnc)
        Write-Host "  - Replaced afxres.h with winres.h in windows\ZeroTierOne\ZeroTierOne.rc (encoding preserved)"
    }
}

# 6. Defensively avoid nested std::min/std::max over prvalue temporaries in Node::processBackgroundTasks
#    (Workaround for MSVC ARM64 /O2 codegen bug in v145 that miscompiled the deadline to now + 0xFFFFFFFF)
$nodeCpp = Join-Path $repoRoot 'node\Node.cpp'
if (Test-Path -LiteralPath $nodeCpp) {
    $nodeSrc = Get-Content -LiteralPath $nodeCpp -Raw
    $targetExpr = '*nextBackgroundTaskDeadline = now + (int64_t)std::max(std::min(bondCheckInterval, std::min(timeUntilNextPingCheck, RR->sw->doTimerTasks(tptr, now))), (unsigned long)ZT_CORE_TIMER_TASK_GRANULARITY);'
    if ($nodeSrc.Contains($targetExpr)) {
        $safeBlock = @(
            'const unsigned long timerTasksDelay = RR->sw->doTimerTasks(tptr, now);',
            "`t`tunsigned long nextDelay = (timeUntilNextPingCheck < timerTasksDelay) ? timeUntilNextPingCheck : timerTasksDelay;",
            "`t`tif (bondCheckInterval < nextDelay) {",
            "`t`t`tnextDelay = bondCheckInterval;",
            "`t`t}",
            "`t`tif ((unsigned long)ZT_CORE_TIMER_TASK_GRANULARITY > nextDelay) {",
            "`t`t`tnextDelay = (unsigned long)ZT_CORE_TIMER_TASK_GRANULARITY;",
            "`t`t}",
            "`t`t*nextBackgroundTaskDeadline = now + (int64_t)nextDelay;"
        ) -join "`r`n"
        $nodeUpdated = $nodeSrc.Replace($targetExpr, $safeBlock)
        Set-Content -LiteralPath $nodeCpp -Value $nodeUpdated -NoNewline
        Write-Host "  - Rewrote Node::processBackgroundTasks deadline calculation in node\Node.cpp without nested std::min/std::max temporaries"
    } else {
        Write-Host "  - Note: target nested std::min/std::max expression not found in node\Node.cpp (already patched or upstream changed)"
    }
}

Write-Host "Patch complete."
