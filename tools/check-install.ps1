# Checks an installed Noom Remote. Reads only: nothing is changed, started or stopped.
#
#   powershell -ExecutionPolicy Bypass -File tools\check-install.ps1
#
# Run it after installing, and once more after restarting Windows.
param([string]$App = 'NoomRemote', [int]$Port = 21128)
$results = [Collections.Generic.List[object]]::new()
function Add-Result([string]$What, [bool]$Ok, [string]$Detail) {
    $results.Add([pscustomobject]@{ Result = $(if ($Ok) { 'ok' } else { 'CHECK' }); What = $What; Detail = $Detail })
}

$exe = "$env:ProgramFiles\$App\$App.exe"
$entry = Get-ItemProperty "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$App" -ErrorAction SilentlyContinue
if ($entry.InstallLocation) { $exe = Join-Path $entry.InstallLocation "$App.exe" }
Add-Result 'Program' (Test-Path $exe) $exe
Add-Result 'Entry in installed apps' ([bool]$entry) "$($entry.DisplayName) $($entry.DisplayVersion)"
Add-Result 'Licence files' ((Test-Path "$(Split-Path $exe)\LICENSE.txt") -and (Test-Path "$(Split-Path $exe)\THIRD-PARTY-NOTICES.txt")) (Split-Path $exe)

$service = Get-CimInstance Win32_Service -Filter "Name='$App'"
Add-Result 'Service runs' ($service.State -eq 'Running') "$($service.State)"
Add-Result 'Service starts with Windows' ($service.StartMode -eq 'Auto') "$($service.StartMode)"

# Without administrator rights Windows hides the path and the command line of the service's processes.
$mine = @(Get-CimInstance Win32_Process -Filter "Name='$App.exe'" | Where-Object { -not $_.ExecutablePath -or $_.ExecutablePath -eq $exe })
$boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
foreach ($role in '--service', '--server', '--tray') {
    $p = $mine | Where-Object { $_.CommandLine -like "*$role*" } | Select-Object -First 1
    $detail = if ($p) {
        '{0:N1} MB, started {1:N0} s after Windows' -f ($p.WorkingSetSize / 1MB), ($p.CreationDate - $boot).TotalSeconds
    } else { 'not seen; without administrator rights this can also mean "hidden"' }
    Add-Result "Process $role" ([bool]$p) $detail
}
'{0} processes, {1:N1} MB together' -f $mine.Count, (($mine | Measure-Object WorkingSetSize -Sum).Sum / 1MB)

$listen = @(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue)
$owner = @($listen | ForEach-Object { (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName } | Select-Object -Unique)
Add-Result "Port $Port open for direct connections" ($owner -contains $App) "$($owner -join ', ')"
$rules = @(Get-NetFirewallRule -DisplayName "$App Service" -ErrorAction SilentlyContinue | Where-Object Enabled -eq 'True')
Add-Result 'Windows Firewall rules' ($rules.Count -ge 2) "$($rules.Count) rules"
Add-Result 'Tray icon at sign-in' (Test-Path "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Startup\$App Tray.lnk") ''

$results | Format-Table -AutoSize -Wrap
