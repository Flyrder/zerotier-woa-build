# ZeroTier One — Native Windows ARM64 Build

Automated GitHub Actions build pipeline producing **native Windows ARM64 (`aarch64-pc-windows-msvc`)** binaries for [ZeroTier One](https://github.com/zerotier/ZeroTierOne) and [ZeroTier Desktop UI](https://github.com/zerotier/DesktopUI), built natively on GitHub-hosted `windows-11-arm` runners.

## What's Included

Each release package (`ZeroTierOne-<version>-windows-arm64.zip`) contains:

- **`zerotier-one_arm64.exe`** — Native Windows ARM64 (`0xAA64`) ZeroTier One service/daemon and CLI.
- **`zerotier_desktop_ui.exe`** — Native Windows ARM64 (`0xAA64`) ZeroTier Desktop system tray UI.
- **`driver-arm64/zttap300.{sys,inf,cat}`** — Official Microsoft-signed ARM64 TAP driver straight from upstream `zerotier/ZeroTierOne/ext/bin/tap-windows-ndis6/arm64/`.
- **`zerotier-cli.bat`** & **`zerotier-idtool.bat`** — Command-line wrapper scripts.
- **`install-arm64.ps1`** & **`uninstall-arm64.ps1`** — PowerShell scripts for fresh installation or upgrading an existing official MSI install from emulated x64 binaries to native ARM64.
- **`SHA256SUMS.txt`** — SHA-256 verification checksums.

## Why This Exists

The official ZeroTier One Windows installer ships a native ARM64 kernel driver (`zttap300.sys`), but still installs the **x64** userspace daemon (`zerotier-one_x64.exe`) and **x64** Desktop UI running under emulation on Windows on ARM. This repository builds both userspace components natively for ARM64.

### Minimal ARM64 Build Patches Applied

Before invoking MSBuild on `windows/ZeroTierOne.sln` with MSVC `v143` (VS 2022), [`scripts/patch-arm64-vcxproj.ps1`](scripts/patch-arm64-vcxproj.ps1) applies targeted ARM64 build and stability fixes:

1. Fixes `ZT_BUILD_ARCHITECTURE=2` (x64) -> `ZT_BUILD_ARCHITECTURE=4` (`ZT_ARCHITECTURE_ARM64`) in `Release|ARM64`.
2. Sets `ZT_SOFTWARE_UPDATE_DEFAULT="disable"` in `Release|ARM64` so upstream x64 auto-updaters do not overwrite the native ARM64 binary.
3. Removes the invalid x86 `/arch:SSE2` (`StreamingSIMDExtensions2`) override on `ZeroTierOneService.cpp` for ARM64 and sets `RuntimeTypeInfo=true` to match `Release|x64`.
4. Disables unused MFC/ATL (`UseOfMfc=false`, removes dead `#include <atlbase.h>` / `afxres.h`, links `shlwapi.lib` explicitly) so the workflow builds cleanly with MSVC `v143` instead of falling back to MSVC `v145` (VS 2026).
5. Rewrites `Node::processBackgroundTasks` (`node/Node.cpp`) to compute `*nextBackgroundTaskDeadline` using explicit local variables rather than nested `std::min`/`std::max` on temporaries, preventing an MSVC ARM64 `/O2` codegen bug (observed in `v145`) that set the poll delay to `0xFFFFFFFF` (~49.7 days) and left the daemon stuck offline / at `REQUESTING_CONFIGURATION`.

Every CI run verifies PE `0xAA64` headers, runs `zerotier-selftest`, and executes a live connectivity smoke test asserting the daemon reaches `online=true` with active `PLANET` paths before publishing a release.

> **Note:** Upstream issue [zerotier/ZeroTierOne#2614](https://github.com/zerotier/ZeroTierOne/issues/2614) tracks community testing of native Windows ARM64 daemons across NAT topologies. If you hit peering issues on a specific network, you can revert by running the official ZeroTier MSI installer.

## Installation

Download the latest `ZeroTierOne-<version>-windows-arm64.zip` from the [Releases](../../releases) page (or GitHub Actions artifacts), extract it, and run in an **Administrator PowerShell**:

```powershell
powershell -ExecutionPolicy Bypass -File .\install-arm64.ps1
```

Options:
- `-NoUI`: Install the service and CLI only (skip Desktop Tray UI).
- `-NoStart`: Install files and configure the service without starting it immediately.

To uninstall (preserves `C:\ProgramData\ZeroTier\One` identity/config unless `-PurgeData` is passed):

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall-arm64.ps1
```

## Triggering a Custom Build

Go to **Actions -> Build ZeroTier One Windows ARM64 -> Run workflow** to build any upstream tag, branch, or commit SHA (e.g., `1.16.2` or `dev`).

## Licenses

- ZeroTier One core (`node/`, `osdep/`, `service/`): MPL-2.0 (`LICENSE-MPL.txt`)
- ZeroTier One bundled controller (`nonfree/`): ZeroTier BSL (`LICENSE.txt`)
- `TapDriver6` (`zttap300.sys`): GPLv2
- ZeroTier Desktop UI: ZeroTier license (see `zerotier/DesktopUI`)
