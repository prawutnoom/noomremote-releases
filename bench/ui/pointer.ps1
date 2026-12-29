# CPU used by a window at rest and while the pointer moves over it, which makes it highlight and repaint.
#
#   powershell -File bench\ui\pointer.ps1 -Exe path\to\ui-slint.exe
#
# The moves are posted to the window 125 times a second, so the real pointer stays where it is.
# 100% means one full logical core. Only the process started here is closed.
param([Parameter(Mandatory)][string]$Exe, [int]$Seconds = 5, [string[]]$Arguments = @('--no-server'), [string]$Picture)
$ErrorActionPreference = 'Stop'
Add-Type -ReferencedAssemblies System.Drawing @'
using System; using System.Diagnostics; using System.Drawing; using System.Runtime.InteropServices; using System.Threading;
public static class UiPointer {
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr p, IntPtr a, string c, string t);
    [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr h, IntPtr dc, uint f);
    public static IntPtr View(IntPtr h) { var c = FindWindowEx(h, IntPtr.Zero, "FLUTTERVIEW", null); return c == IntPtr.Zero ? h : c; }
    public static int Move(IntPtr h, int seconds) {
        RECT r; GetClientRect(h, out r); var clock = Stopwatch.StartNew(); int n = 0;
        while (clock.Elapsed.TotalSeconds < seconds) {
            int x = 30 + (n * 7) % Math.Max(1, r.R - 60), y = 30 + (n * 3) % Math.Max(1, r.B - 60);
            PostMessage(h, 0x200, IntPtr.Zero, (IntPtr)((y << 16) | x)); n++;
            while (clock.Elapsed.TotalMilliseconds < n * 8.0) Thread.Sleep(1);
        }
        return n;
    }
    public static void Save(IntPtr h, string file) {
        RECT r; GetClientRect(h, out r);
        using (var b = new Bitmap(r.R, r.B)) using (var g = Graphics.FromImage(b)) {
            var dc = g.GetHdc(); PrintWindow(h, dc, 3); g.ReleaseHdc(dc); b.Save(file);
        }
    }
}
'@
$p = Start-Process $Exe -ArgumentList $Arguments -PassThru
try {
    Start-Sleep -Seconds 4
    $p.Refresh(); $view = [UiPointer]::View($p.MainWindowHandle)
    $cpu = { $p.Refresh(); $p.TotalProcessorTime.TotalMilliseconds }
    $a = & $cpu; Start-Sleep -Seconds $Seconds; $b = & $cpu
    $moves = [UiPointer]::Move($view, $Seconds); $c = & $cpu
    if ($Picture) { [UiPointer]::Save($view, $Picture) }
    [pscustomobject]@{
        Name = [IO.Path]::GetFileNameWithoutExtension($Exe)
        IdleCpuPercentOfOneCore = [math]::Round(($b - $a) / $Seconds / 10, 2)
        MovingCpuPercentOfOneCore = [math]::Round(($c - $b) / $Seconds / 10, 2)
        Moves = $moves; WorkingSetMB = [math]::Round($p.WorkingSet64 / 1MB, 1)
        PrivateMB = [math]::Round($p.PrivateMemorySize64 / 1MB, 1); Threads = $p.Threads.Count
    }
} finally { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
