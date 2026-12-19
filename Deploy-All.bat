@echo off
setlocal
net session >nul 2>&1
if %errorlevel% neq 0 (
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)
set "CLASH="
for %%f in ("%~dp0Clash.Verge_*_x64-setup.exe") do set "CLASH=%%~ff"
if defined CLASH (
    echo Installing Clash Verge silently...
    start /wait "" "%CLASH%" /S
) else (
    echo No Clash installer found next to this script. Install Clash Verge manually first.
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Setup-HotspotGuard.ps1"
pause
