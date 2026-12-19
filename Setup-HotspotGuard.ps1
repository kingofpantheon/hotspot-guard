# Setup-HotspotGuard.ps1
# One-click setup: disable IPv6 + install HotspotGuard scheduled task.
# Requires Administrator. Output is English on purpose (PS 5.1 + UTF-8 pitfalls).

$ErrorActionPreference = "Stop"
$root = "C:\ProgramData\HotspotGuard"
$log  = Join-Path $root "install.log"

function Log($m) {
    "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $m" | Out-File $log -Append -Encoding ascii
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "Please run as Administrator (the .bat wrapper elevates automatically)." -ForegroundColor Red
    exit 1
}

New-Item -ItemType Directory -Force -Path $root | Out-Null
Log "=== install start ==="

# 1. disable IPv6 globally
try {
    New-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters" -Name DisabledComponents -PropertyType DWord -Value 0xFF -Force | Out-Null
    Log "DisabledComponents=0xFF OK"
} catch {
    Log "ERROR registry: $($_.Exception.Message)"
}

# 1b. disable IPv6 binding on adapters immediately (no reboot needed), keep Meta/Tailscale
try {
    Get-NetAdapter | Where-Object { $_.Name -ne "Meta" -and $_.Name -ne "Tailscale" } | ForEach-Object {
        $b = Get-NetAdapterBinding -Name $_.Name -ComponentID ms_tcpip6 -ErrorAction SilentlyContinue
        if ($b -and $b.Enabled) {
            Disable-NetAdapterBinding -Name $_.Name -ComponentID ms_tcpip6 -ErrorAction SilentlyContinue
            Log "disabled IPv6 binding on $($_.Name)"
        }
    }
} catch {
    Log "WARN disable IPv6 binding: $($_.Exception.Message)"
}

# 2. write guard script
$guard = @'
$root = "C:\ProgramData\HotspotGuard"
$log  = Join-Path $root "guard.log"
function Log($m) { "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $m" | Out-File $log -Append -Encoding ascii }
"$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') run" | Set-Content (Join-Path $root "last-run.txt") -Encoding ascii

$pat = @("Microsoft Wi-Fi Direct Virtual Adapter*", "*360*WiFi*", "*Virtual WiFi*", "*Hosted Network*", "*Microsoft Hosted Network*")
Get-NetAdapter | Where-Object {
    $d = $_.InterfaceDescription
    ($pat | Where-Object { $d -like $_ }).Count -gt 0
} | ForEach-Object {
    $b = Get-NetAdapterBinding -Name $_.Name -ComponentID ms_tcpip6 -ErrorAction SilentlyContinue
    if ($b -and $b.Enabled) {
        Disable-NetAdapterBinding -Name $_.Name -ComponentID ms_tcpip6 -ErrorAction SilentlyContinue
        Log "disabled IPv6 on $($_.Name)"
    }
}

$meta = Get-NetAdapter -Name "Meta" -ErrorAction SilentlyContinue
if (-not $meta -or $meta.Status -ne "Up") {
    Log "WARN: Meta TUN not up"
} else {
    Set-NetIPInterface -InterfaceAlias "Meta" -InterfaceMetric 1 -ErrorAction SilentlyContinue
}

$ifs = Get-NetIPInterface -AddressFamily IPv4 | Select-Object InterfaceAlias, InterfaceMetric
$r = Get-NetRoute -DestinationPrefix "0.0.0.0/0" | ForEach-Object {
    $m = ($ifs | Where-Object InterfaceAlias -eq $_.InterfaceAlias).InterfaceMetric
    [PSCustomObject]@{ Alias = $_.InterfaceAlias; Score = [int]$_.RouteMetric + [int]$m }
} | Sort-Object Score | Select-Object -First 1
if ($r -and $r.Alias -ne "Meta") { Log "WARN: default route is $($r.Alias), not Meta" }

$curl = Get-Command curl.exe -ErrorAction SilentlyContinue
if ($curl) {
    $ip = (& curl.exe -4 -s --max-time 5 https://api.ip.sb/ip).Trim()
    if ($ip -match ':') { Log "WARN: egress is IPv6 ($ip)" }
}
'@
$guard | Out-File (Join-Path $root "hotspot-guard.ps1") -Encoding ascii
Log "guard script written"

# 3. register scheduled task
try {
    $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$root\hotspot-guard.ps1`""
    $t1 = New-ScheduledTaskTrigger -AtLogOn
    $t2 = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 2)
    $principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
    Register-ScheduledTask -TaskName "HotspotGuard" -Action $action -Trigger $t1, $t2 -Principal $principal -Force | Out-Null
    Log "ScheduledTask OK"
} catch {
    Log "ERROR task: $($_.Exception.Message)"
}

# 4. run guard now
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root "hotspot-guard.ps1")
Log "guard ran"

# 5. detect Clash Verge
$clash = @(
    "C:\Program Files\Clash Verge\clash-verge.exe",
    "C:\Program Files\Clash Verge Rev\clash-verge.exe",
    "$env:LOCALAPPDATA\Programs\Clash Verge\clash-verge.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($clash) { Log "Clash found: $clash" } else { Log "WARN: Clash Verge not found" }

Log "=== install done ==="

Write-Host ""
Write-Host "Install finished." -ForegroundColor Green
Write-Host "Log: $log"
Write-Host ""
Write-Host "Next steps:" -ForegroundColor Yellow
Write-Host "  1. Open Clash Verge -> Settings -> enable TUN Mode, Auto Launch, Silent Start."
Write-Host "  2. Turn on your hotspot (Windows Mobile Hotspot or 360 WiFi)."
Write-Host "  3. Connect a phone, open https://api.ip.sb/ip, it must show the PC IPv4."
Write-Host ""
