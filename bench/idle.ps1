# Idle footprint of a RustDesk / Noom Remote build, summed per process.
#
#   powershell -File bench\idle.ps1 -Name RustDesk -Seconds 30 -Label baseline-official
#
# CPU comes from kernel+user time deltas (Win32_Process), so it needs no admin rights and
# is not affected by what other programs do. 100% means one full logical core; the
# "of machine" figure divides that by the logical core count, which is what Task Manager shows.
param(
    [Parameter(Mandatory)][string]$Name,
    [int]$Seconds = 30,
    [string]$Label = $Name,
    [string]$Out
)
# Windows PowerShell leaves $PSScriptRoot empty in the defaults above.
if (-not $Out) { $Out = "$PSScriptRoot\results" }
$ErrorActionPreference = 'Stop'
$filter = "Name = '$Name.exe'"
$cores = [Environment]::ProcessorCount

function Get-Snapshot {
    $map = @{}
    foreach ($p in Get-CimInstance Win32_Process -Filter $filter) { $map[[int]$p.ProcessId] = $p }
    $map
}

$before = Get-Snapshot
if ($before.Count -eq 0) { throw "No process named $Name.exe is running" }
$clock = [Diagnostics.Stopwatch]::StartNew()
Start-Sleep -Seconds $Seconds
$after = Get-Snapshot
$elapsed = $clock.Elapsed.TotalSeconds

$rows = foreach ($id in $before.Keys) {
    if (-not $after.ContainsKey($id)) { continue }
    $a = $before[$id]; $b = $after[$id]
    $ticks = ($b.KernelModeTime + $b.UserModeTime) - ($a.KernelModeTime + $a.UserModeTime)
    [pscustomobject]@{
        Pid          = $id
        Session      = $b.SessionId
        CpuPctCore   = [math]::Round($ticks / 1e7 / $elapsed * 100, 2)
        WorkingSetMB = [math]::Round($b.WorkingSetSize / 1MB, 1)
        PrivateMB    = [math]::Round($b.PrivatePageCount / 1MB, 1)
        Threads      = $b.ThreadCount
        Handles      = $b.HandleCount
        CommandLine  = $b.CommandLine
    }
}
$rows = @($rows | Sort-Object Pid)
$rows | Format-Table Pid, Session, CpuPctCore, WorkingSetMB, PrivateMB, Threads, Handles, CommandLine -AutoSize | Out-String -Width 220

$sumCpu = ($rows | Measure-Object CpuPctCore -Sum).Sum
$result = [ordered]@{
    label           = $Label
    taken           = (Get-Date).ToString('s')
    seconds         = [math]::Round($elapsed, 1)
    processes       = $rows.Count
    cpuPctOneCore   = [math]::Round($sumCpu, 2)
    cpuPctOfMachine = [math]::Round($sumCpu / $cores, 3)
    workingSetMB    = [math]::Round(($rows | Measure-Object WorkingSetMB -Sum).Sum, 1)
    privateMB       = [math]::Round(($rows | Measure-Object PrivateMB -Sum).Sum, 1)
    threads         = ($rows | Measure-Object Threads -Sum).Sum
    detail          = $rows
}
New-Item -ItemType Directory -Force $Out | Out-Null
$file = Join-Path $Out "idle-$Label.json"
[IO.File]::WriteAllText($file, ($result | ConvertTo-Json -Depth 4))
"TOTAL: {0} processes, CPU {1}% of one core ({2}% of machine), working set {3} MB, private {4} MB, {5} threads" -f `
    $result.processes, $result.cpuPctOneCore, $result.cpuPctOfMachine, $result.workingSetMB, $result.privateMB, $result.threads
"Saved $file"
