# Runs one real remote session from a build to itself on this computer and reports what the logs prove.
#
#   powershell -File bench\session.ps1 -Exe "...\Release\NoomRemote.exe" -App NoomRemote -Label my-test
#
# This checks that connecting, proving the owner key, capturing, encoding and decoding work. It says nothing about
# network speed or input latency, because both ends share one machine.
#
# The host only accepts 127.0.0.1 and never registers with a rendezvous server. A build without an owner key
# gets one for this run. The session is view-only with the clipboard off, so it cannot type or click here.
# The profile's settings and list of computers are put back afterwards. Only
# processes started here are closed.
#
# With -Glass the picture is the same in every run: that tool (bench\glass) shows a moving test page, watches
# both monitors and reports the delay and frame rate a person would see, with the use of the processor and
# the graphics card. It covers part of both monitors for that time.
#
# With -Original the build is an unchanged RustDesk 1.5.5 to compare with. It has no owner key, so the host gets a
# random password for this run. Build it with an APP_NAME of its own, or it would use your RustDesk's settings.
param(
    [Parameter(Mandatory)][string]$Exe,
    [Parameter(Mandatory)][string]$Label,
    [string]$App = 'NoomRemote',
    [int]$Port = 21990,
    [int]$Seconds = 20,
    [string]$Glass,
    [string[]]$GlassArguments = @(),
    [string[]]$ViewerOptions = @(),
    [string[]]$LocalOptions = @(),
    [switch]$Original,
    [string]$Out
)
# Windows PowerShell leaves $PSScriptRoot empty in the defaults above.
if (-not $Out) { $Out = "$PSScriptRoot\results" }
$ErrorActionPreference = 'Stop'
$name = [IO.Path]::GetFileNameWithoutExtension($Exe)
$config = Join-Path $env:APPDATA "$App\config"
$logs = Join-Path $env:APPDATA "$App\log"
if ($App -eq 'RustDesk') { throw 'Refusing to touch the settings of an installed RustDesk.' }
$busy = @(Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $Exe })
if ($busy) { throw "$Exe is already running (process $($busy.Id -join ', '))." }

$login = @()
$files = @("${App}.toml", "${App}2.toml", "${App}_default.toml", "${App}_computers.toml", "${App}_local.toml")
if (-not $Original) { $files = $files | Select-Object -Skip 1 }
$saved = @{}
New-Item -ItemType Directory -Force $config | Out-Null
foreach ($f in $files) {
    $p = Join-Path $config $f
    $saved[$f] = if (Test-Path $p) { [IO.File]::ReadAllText($p) } else { '' }
}
# What an earlier run of this script chose for itself must not decide this one.
$peer = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("127.0.0.1:$Port"))
Remove-Item (Join-Path $config "peers\base64_$peer.toml") -ErrorAction SilentlyContinue
if ($LocalOptions) {
    $local = $saved["${App}_local.toml"]
    foreach ($o in $LocalOptions) { $local = $local -replace "(?m)^$([regex]::Escape(($o -split '=')[0].Trim()))\s*=.*\r?\n", '' }
    if ($local -notmatch '(?m)^\[options\]') { $local += "`n[options]`n" }
    $local = $local -replace '(?m)^\[options\]\r?\n', "[options]`n$($LocalOptions -join "`n")`n"
}
$ownerKey = Join-Path (Split-Path $Exe) 'owner.key'
$lent = -not $Original -and -not (Test-Path $ownerKey)
$started = @()
$begin = Get-Date
try {
    [IO.File]::WriteAllText((Join-Path $config "${App}2.toml"), @"
[options]
direct-access-port = '$Port'
custom-rendezvous-server = '127.0.0.1'
whitelist = '127.0.0.1'
enable-lan-discovery = 'N'
"@)
    if ($LocalOptions) { [IO.File]::WriteAllText((Join-Path $config "${App}_local.toml"), $local) }
    if ($Original) {
        $login = '--password', [guid]::NewGuid().ToString('N')
        $own = $saved["${App}.toml"] -replace '(?m)^(password|salt)\s*=.*\r?\n', ''
        [IO.File]::WriteAllText((Join-Path $config "${App}.toml"), "password = '$($login[1])'`nsalt = 'bench1'`n$own")
        Add-Content (Join-Path $config "${App}2.toml") "`ndirect-server = 'Y'`nverification-method = 'use-permanent-password'`napprove-mode = 'password'`nenable-check-update = 'N'`nallow-auto-update = 'N'"
    }
    [IO.File]::WriteAllText((Join-Path $config "${App}_default.toml"), @"
[options]
view_only = 'Y'
disable_clipboard = 'Y'
show_quality_monitor = 'Y'
$($ViewerOptions -join "`n")
"@)
    if ($lent) {
        $bytes = [guid]::NewGuid().ToByteArray() + [guid]::NewGuid().ToByteArray()
        [IO.File]::WriteAllText($ownerKey, [Convert]::ToBase64String($bytes))
    }
    $started += Start-Process $Exe -ArgumentList '--server' -PassThru
    $deadline = (Get-Date).AddSeconds(20)
    while (-not (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue)) {
        if ((Get-Date) -gt $deadline) { throw "The host did not listen on port $Port within 20 s." }
        Start-Sleep -Milliseconds 200
    }
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $viewer = Start-Process $Exe -ArgumentList (@('--connect', "127.0.0.1:$Port") + $login) -PassThru
    $started += $viewer
    Start-Sleep -Seconds 5
    $cpu = @{}
    foreach ($p in $started) { $p.Refresh(); if (-not $p.HasExited) { $cpu[$p.Id] = $p.TotalProcessorTime.TotalMilliseconds } }
    $from = $clock.Elapsed.TotalMilliseconds
    if ($Glass) {
        $seen = Join-Path ([IO.Path]::GetTempPath()) "glass-$PID.json"
        $tool = Start-Process $Glass -ArgumentList (@('--viewer-pid', $viewer.Id, '--host-pid', $started[0].Id, '--seconds', $Seconds) + $GlassArguments) -PassThru -WindowStyle Hidden -RedirectStandardOutput $seen
        $tool.WaitForExit()
        Get-Content $seen; Remove-Item $seen
    } else {
        Start-Sleep -Seconds $Seconds
    }
    $span = $clock.Elapsed.TotalMilliseconds - $from
    $usage = foreach ($p in $started) {
        $p.Refresh()
        if ($p.HasExited) { "process $($p.Id) exited with code $($p.ExitCode)"; continue }
        [pscustomobject]@{
            Role = if ($p.Id -eq $viewer.Id) { 'viewer' } else { 'host' }
            CpuPercentOfOneCore = [math]::Round(($p.TotalProcessorTime.TotalMilliseconds - $cpu[$p.Id]) * 100 / $span, 1)
            WorkingSetMB = [math]::Round($p.WorkingSet64 / 1MB, 1)
            Threads = $p.Threads.Count
        }
    }
    $usage | Format-Table -AutoSize | Out-String
} finally {
    Get-Process -Name $name -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -eq $Exe -and $_.StartTime -ge $begin.AddSeconds(-1) } |
        ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Milliseconds 500
    foreach ($f in $files) { [IO.File]::WriteAllText((Join-Path $config $f), $saved[$f]) }
    if ($lent) { Remove-Item $ownerKey -ErrorAction SilentlyContinue }
}
New-Item -ItemType Directory -Force $Out | Out-Null
$file = Join-Path $Out "session-$Label.log"
$text = Get-ChildItem $logs -Recurse -Filter *.log | Where-Object { $_.LastWriteTime -ge $begin } | Sort-Object FullName |
    ForEach-Object { "=== $($_.FullName.Substring($logs.Length + 1))"; Get-Content $_.FullName -Encoding UTF8 }
[IO.File]::WriteAllText($file, (($text -join "`n") + "`n"))
"Logs saved to $file"
