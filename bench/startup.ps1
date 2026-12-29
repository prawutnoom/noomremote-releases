# Time from launching the exe until its first titled window is visible, plus the GUI's settled footprint.
#
#   powershell -File bench\startup.ps1 -Exe "C:\Program Files\RustDesk\RustDesk.exe" -Label official-1.5.5
#
# "Visible" is the moment Windows reports the window as shown at a real size, which is slightly before
# the first UI frame is painted. Run 1 is reported apart from the rest because the file cache is colder.
# --no-server keeps a build under test from starting a host service next to the installed one.
# Only processes started here are closed.
param(
    [Parameter(Mandatory)][string]$Exe,
    [Parameter(Mandatory)][string]$Label,
    [int]$Runs = 5,
    [int]$SettleSeconds = 4,
    [string[]]$Arguments = @('--no-server'),
    [string]$Out
)
# Windows PowerShell leaves $PSScriptRoot empty in the defaults above.
if (-not $Out) { $Out = "$PSScriptRoot\results" }
$ErrorActionPreference = 'Stop'
Add-Type @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class NdWin {
    delegate bool EnumProc(IntPtr h, IntPtr l);
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr h);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    public static bool HasWindow(uint pid) {
        bool found = false;
        EnumWindows((h, l) => {
            uint p; RECT r; GetWindowThreadProcessId(h, out p);
            if (p == pid && IsWindowVisible(h) && GetWindowTextLength(h) > 0 && GetWindowRect(h, out r)
                && r.R - r.L > 200 && r.B - r.T > 150) { found = true; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
}
'@

# An installed RustDesk has processes with the same name.
$full = (Get-Item $Exe).FullName
$name = [IO.Path]::GetFileNameWithoutExtension($Exe)
$samples = for ($i = 1; $i -le $Runs; $i++) {
    $existing = @(Get-Process -Name $name -ErrorAction SilentlyContinue | ForEach-Object Id)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $proc = Start-Process $Exe -ArgumentList $Arguments -PassThru
    $shown = $false
    while ($clock.Elapsed.TotalSeconds -lt 15 -and -not $proc.HasExited) {
        if ([NdWin]::HasWindow([uint32]$proc.Id)) { $shown = $true; break }
        Start-Sleep -Milliseconds 5
    }
    $ms = $clock.ElapsedMilliseconds
    if (-not $shown) {
        if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force }
        throw "Run ${i}: no window after $ms ms (exited: $($proc.HasExited))"
    }
    Start-Sleep -Seconds $SettleSeconds
    $proc.Refresh()
    [pscustomobject]@{
        Run = $i; WindowMs = $ms
        WorkingSetMB = [math]::Round($proc.WorkingSet64 / 1MB, 1)
        PrivateMB = [math]::Round($proc.PrivateMemorySize64 / 1MB, 1)
        Threads = $proc.Threads.Count
    }
    Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object { $existing -notcontains $_.Id -and $_.Path -eq $full } |
        ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Milliseconds 700
}
$samples | Format-Table -AutoSize | Out-String
$warm = @($samples | Where-Object Run -gt 1 | Sort-Object WindowMs)
$result = [ordered]@{
    label = $Label; taken = (Get-Date).ToString('s'); exe = $Exe
    firstRunMs = $samples[0].WindowMs
    medianWarmMs = $warm[[math]::Floor(($warm.Count - 1) / 2)].WindowMs
    workingSetMB = ($samples | Measure-Object WorkingSetMB -Average).Average
    privateMB = ($samples | Measure-Object PrivateMB -Average).Average
    samples = $samples
}
New-Item -ItemType Directory -Force $Out | Out-Null
$file = Join-Path $Out "startup-$Label.json"
[IO.File]::WriteAllText($file, ($result | ConvertTo-Json -Depth 4))
"First run {0} ms, warm median {1} ms, GUI working set {2:N1} MB, private {3:N1} MB" -f $result.firstRunMs, $result.medianWarmMs, $result.workingSetMB, $result.privateMB
"Saved $file"
