# Restore-Network.ps1
# Undo HotspotGuard network changes and restore normal IPv6/IPv4 networking.
# Requires Administrator. Output is English on purpose (PS 5.1 + UTF-8 pitfalls).

$ErrorActionPreference = "Continue"
$root = "C:\ProgramData\HotspotGuard"
$log  = Join-Path $root "restore.log"

function Log($m) {
    "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $m" | Out-File $log -Append -Encoding ascii
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "Please run as Administrator (the .bat wrapper elevates automatically)." -ForegroundColor Red
    exit 1
}

New-Item -ItemType Directory -Force -Path $root | Out-Null
Log "=== restore start ==="

# 1. stop the guard from re-applying its settings
try {
    $task = Get-ScheduledTask -TaskName "HotspotGuard" -ErrorAction SilentlyContinue
    if ($task) {
        Unregister-ScheduledTask -TaskName "HotspotGuard" -Confirm:$false -ErrorAction Stop
        Log "removed scheduled task HotspotGuard"
    } else {
        Log "scheduled task HotspotGuard not present"
    }
} catch {
    Log "ERROR removing task: $($_.Exception.Message)"
}

# 2. re-enable IPv6 globally (0 = enabled; takes effect after a reboot)
try {
    Set-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters" -Name DisabledComponents -Value 0 -Type DWord -ErrorAction Stop
    Log "DisabledComponents=0 OK (IPv6 enabled after reboot)"
} catch {
    Log "ERROR registry: $($_.Exception.Message)"
}

# 3. re-enable the ms_tcpip6 binding on every adapter that has it.
#    An earlier revision disabled these one by one on all physical adapters and left them
#    behind when only the registry value was restored later.
$reEnabled = 0
$failed = 0
try {
    $bindings = @(Get-NetAdapterBinding -ComponentID "ms_tcpip6" -ErrorAction SilentlyContinue)
    foreach ($b in $bindings) {
        if ($b.Enabled) { continue }
        try {
            Enable-NetAdapterBinding -Name $b.Name -ComponentID "ms_tcpip6" -ErrorAction Stop
            $reEnabled++
            Log "enabled IPv6 binding on $($b.Name)"
        } catch {
            $failed++
            Log "WARN enable IPv6 binding on $($b.Name): $($_.Exception.Message)"
        }
    }
} catch {
    Log "ERROR enumerating IPv6 bindings: $($_.Exception.Message)"
}
Log "IPv6 bindings re-enabled: $reEnabled, failed: $failed"

# 4. the guard pinned the Clash TUN interface ("Meta") to metric 1 every run.
#    Return that interface to automatic metric if it is present.
try {
    $meta = Get-NetIPInterface -InterfaceAlias "Meta" -AddressFamily IPv4 -ErrorAction SilentlyContinue
    if ($meta) {
        Set-NetIPInterface -InterfaceIndex $meta.ifIndex -AddressFamily IPv4 -AutomaticMetric Enabled -ErrorAction Stop
        Log "Meta IPv4 metric restored to automatic"
    }
} catch {
    Log "WARN reset Meta metric: $($_.Exception.Message)"
}

# 5. make Windows redo name resolution on the restored stack
try { & ipconfig /flushdns | Out-Null; Log "DNS cache flushed" } catch { Log "WARN flushdns: $($_.Exception.Message)" }

# 6. remove the old guard script; scheduled task is already gone
try {
    $guardFile = Join-Path $root "hotspot-guard.ps1"
    if (Test-Path $guardFile) { Remove-Item $guardFile -Force -ErrorAction Stop; Log "removed hotspot-guard.ps1" }
} catch {
    Log "WARN remove guard script: $($_.Exception.Message)"
}

Log "=== restore done; reboot required ==="

Write-Host ""
Write-Host "Restore finished." -ForegroundColor Green
Write-Host "Log: $log"
Write-Host "IPv6 bindings re-enabled: $reEnabled (failed: $failed)"
Write-Host ""
Write-Host "Next steps:" -ForegroundColor Yellow
Write-Host "  1. REBOOT WINDOWS so IPv6 is fully restored."
Write-Host "  2. Open Clash Verge and turn off TUN Mode, Auto Launch and Silent Start."
Write-Host "  3. If you no longer need the old PC-hotspot method, stop using it. If you do need it again, run Setup-HotspotGuard.bat again after the reboot (new versions do not disable per-adapter IPv6 bindings)."
Write-Host "  4. Optional cleanup: Remove-Item C:\ProgramData\HotspotGuard -Recurse -Force"
Write-Host ""
