@ECHO OFF
if exist "%~dp0zerotier-one_arm64.exe" (
    "%~dp0zerotier-one_arm64.exe" -i %*
) else (
    "%ProgramData%\ZeroTier\One\zerotier-one_arm64.exe" -i %*
)
