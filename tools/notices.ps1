# Writes THIRD-PARTY-NOTICES.txt: the licence of everything that ends up inside the Windows build.
# Run it after changing a dependency, once tools\build.ps1 has built the Flutter app.
#
#   powershell -ExecutionPolicy Bypass -File tools\notices.ps1
#
# Rust packages come from Cargo.lock (only what the Windows build links), the codec libraries from vcpkg,
# and the Dart packages and Flutter itself from the list Flutter writes into the app.
param([string]$Features = 'hwcodec,vram')
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\env.ps1"
$root = Split-Path $PSScriptRoot -Parent
$line = '=' * 80
$texts = [ordered]@{}   # licence text -> the parts it covers

function Add-Text([string]$Text, [string]$Part) {
    $clean = (($Text -replace "`r", '') -split "`n" | ForEach-Object { $_.TrimEnd() }) -join "`n"
    $clean = $clean.Trim()
    if (-not $texts.Contains($clean)) { $texts[$clean] = New-Object Collections.Generic.List[string] }
    if (-not $texts[$clean].Contains($Part)) { $texts[$clean].Add($Part) }
}

Push-Location $root
try {
    $target = 'x86_64-pc-windows-msvc'
    $folders = @{}
    $json = cargo metadata --locked --format-version 1 --filter-platform $target --features $Features
    if ($LASTEXITCODE) { throw 'cargo metadata failed' }
    foreach ($p in ($json | ConvertFrom-Json).packages) { $folders["$($p.name) $($p.version)"] = $p }
    $used = foreach ($package in 'rustdesk', 'rustdesk-portable-packer') {
        $extra = if ($package -eq 'rustdesk') { '--features', $Features } else { @() }
        cargo tree --locked -p $package @extra --target $target -e normal --prefix none -f '{p}'
        if ($LASTEXITCODE) { throw 'cargo tree failed' }
    }
    $rust = @($used | Where-Object { $_ } | ForEach-Object { $n, $v = ($_ -split ' ')[0, 1]; "$n $($v.TrimStart('v'))" } | Sort-Object -Unique)
}
finally { Pop-Location }

$table = foreach ($name in $rust) {
    $p = $folders[$name]
    if (-not $p) { throw "No source found for $name" }
    if (-not $p.source) { continue }   # part of this project
    $folder = Split-Path $p.manifest_path -Parent
    $files = @(Get-ChildItem $folder -File | Where-Object { $_.Name -match '^(licen[cs]e|copying|notice|unlicense|copyright)' })
    # A workspace keeps its licence beside the packages instead of inside each one.
    if (-not $files -and $p.source -like 'git*') {
        $files = @(Get-ChildItem (Split-Path $folder -Parent) -File | Where-Object { $_.Name -match '^(licen[cs]e|copying|notice)' })
    }
    foreach ($f in $files) { Add-Text ([IO.File]::ReadAllText($f.FullName)) $name }
    $licence = if ($p.license) { $p.license } elseif ($files) { 'see the text below' } else { 'not stated' }
    '{0,-44} {1,-42} {2}' -f $name, $licence, $p.repository
}

$native = foreach ($f in Get-ChildItem "$env:VCPKG_ROOT\installed\x64-windows-static\share\*\copyright") {
    $name = Split-Path (Split-Path $f.FullName -Parent) -Leaf
    if ($name -match '^(vcpkg|pkgconf)') { continue }   # only used while building
    Add-Text ([IO.File]::ReadAllText($f.FullName)) $name
    $name
}

$packed = "$root\flutter\build\windows\x64\runner\Release\data\flutter_assets\NOTICES.Z"
if (-not (Test-Path $packed)) { throw 'Build the Flutter app first: tools\build.ps1' }
$zip = New-Object IO.Compression.GZipStream([IO.File]::OpenRead($packed), [IO.Compression.CompressionMode]::Decompress)
$reader = New-Object IO.StreamReader($zip, [Text.Encoding]::UTF8)
$flutter = $reader.ReadToEnd() -replace "`r", ''
$reader.Dispose()
$dart = foreach ($entry in $flutter -split "(?m)^-{80}$") {
    $names, $text = $entry.TrimStart("`n") -split "`n`n", 2
    if (-not $text) { continue }
    $names = $names -split "`n" | Where-Object { $_ }
    foreach ($n in $names) { Add-Text $text "$n (Flutter)"; $n }
}
$dart = @($dart | Sort-Object -Unique)

$out = New-Object Text.StringBuilder
[void]$out.AppendLine(@"
Noom Remote: third-party notices

Noom Remote is a modified version of RustDesk 1.5.5 (https://github.com/rustdesk/rustdesk),
Copyright (C) Purslane Tech Pte. Ltd. and the RustDesk contributors, changed in December 2026.
Noom Remote as a whole is licensed under the GNU Affero General Public License, version 3 (LICENSE.txt).
It is not an official RustDesk product.

It contains the parts listed here, each under its own licence. The full texts follow the lists.
Written by tools\notices.ps1.

$line
Codec libraries (vcpkg)
$line
$($native -join "`n")

$line
Rust packages: name and version, licence, source
$line
$($table -join "`n")

$line
Flutter engine and Dart packages
$line
$($dart -join "`n")
"@)
foreach ($t in $texts.Keys) {
    [void]$out.AppendLine("`n$line`n$($texts[$t] -join ', ')`n$line`n`n$t")
}
$file = "$root\THIRD-PARTY-NOTICES.txt"
[IO.File]::WriteAllText($file, ($out.ToString() -replace "`r", ''), (New-Object Text.UTF8Encoding $false))
'{0} Rust packages, {1} codec libraries, {2} Flutter parts, {3} texts, {4:N1} MB' -f @($table).Count, @($native).Count, $dart.Count, $texts.Count, ((Get-Item $file).Length / 1MB)
