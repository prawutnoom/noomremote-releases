# Builds the Windows x64 release. Run tools\setup.ps1 once first.
#
#   powershell -ExecutionPolicy Bypass -File tools\build.ps1            # bridge + Rust core + Flutter app + packages
#   powershell -ExecutionPolicy Bypass -File tools\build.ps1 -SkipBridge # src\flutter_ffi.rs unchanged
#   powershell -ExecutionPolicy Bypass -File tools\build.ps1 -SkipPackage # only the program folder
#
# Output: flutter\build\windows\x64\runner\Release (the program folder) and dist:
#   NoomRemote-Setup.exe     installs the program, started by its name
#   NoomRemote-Portable.exe  the same file, runs without installing
#   NoomRemote\              the program folder, ready to copy
#   private\                 the same three with the owner key inside, for the owner's own computers.
#                            Whoever has one of these can control them, so they are never published.
param(
    [switch]$SkipBridge,
    [switch]$SkipRust,
    [switch]$SkipFlutter,
    [switch]$SkipPackage,
    [string]$Features = 'hwcodec,vram'
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\env.ps1"
$root = Split-Path $PSScriptRoot -Parent
$release = "$root\flutter\build\windows\x64\runner\Release"

function Invoke-Step([string]$Name, [scriptblock]$Command) {
    Write-Host "== $Name"
    $clock = [Diagnostics.Stopwatch]::StartNew()
    & $Command
    if ($LASTEXITCODE) { throw "$Name failed with exit code $LASTEXITCODE" }
    Write-Host ("   {0} finished in {1:N0} s" -f $Name, $clock.Elapsed.TotalSeconds)
}

function Copy-Program([string]$To) {
    if (Test-Path $To) {
        # Fails as a whole while the program runs from there, instead of deleting half of it.
        try { Rename-Item $To "$To.old" } catch { throw "Close the program that runs from $To, then build again." }
        Remove-Item "$To.old" -Recurse -Force
    }
    New-Item -ItemType Directory -Force (Split-Path $To) | Out-Null
    Copy-Item $release $To -Recurse
}

Push-Location $root
try {
    Push-Location flutter
    try { Invoke-Step 'Dart packages' { flutter.bat pub get --enforce-lockfile | Out-Null } } finally { Pop-Location }

    if (-not $SkipBridge) {
        Invoke-Step 'Rust/Dart bridge' {
            flutter_rust_bridge_codegen --rust-input ./src/flutter_ffi.rs --dart-output ./flutter/lib/generated_bridge.dart `
                --c-output ./flutter/macos/Runner/bridge_generated.h --llvm-path "$env:ND_TOOLS/llvm"
        }
    }
    if (-not $SkipRust) {
        # The build date tells an installed program that this one is newer.
        (Get-Item build.rs).LastWriteTime = Get-Date
        Invoke-Step 'Rust core' { cargo build --locked --release --lib --features $Features }
        # A separate package, loaded at run time, so the build above does not produce it.
        Invoke-Step 'Virtual display library' { cargo build --locked --release -p dylib_virtual_display }
    }
    if (-not $SkipFlutter) {
        # Flutter leaves the files of removed plugins behind, and they would end up in the packages.
        if (Test-Path $release) { Remove-Item $release -Recurse -Force }
        Push-Location flutter
        try { Invoke-Step 'Flutter app' { flutter.bat build windows --release --no-pub } } finally { Pop-Location }
        Copy-Item target\release\deps\dylib_virtual_display.dll $release
        Copy-Item LICENCE "$release\LICENSE.txt"
        Copy-Item THIRD-PARTY-NOTICES.txt $release
        $size = (Get-ChildItem $release -Recurse -File | Measure-Object Length -Sum).Sum / 1MB
        Write-Host ("Built {0} ({1:N1} MB)" -f $release, $size)
    }
    if (-not $SkipPackage) {
        if (Get-ChildItem $release -Recurse -Filter owner.key) { throw "The owner key is in $release, and the public packages are made from it." }
        $dist = "$root\dist"
        $key = "$env:ND_TOOLS\owner.key"
        if (-not (Test-Path $key)) {
            $bytes = New-Object byte[] 32
            $random = [Security.Cryptography.RandomNumberGenerator]::Create()
            $random.GetBytes($bytes)
            $random.Dispose()
            [IO.File]::WriteAllText($key, [Convert]::ToBase64String($bytes))
        }
        # Packed from here, because the owner may be running the copy in dist.
        $private = "$root\target\private"
        Copy-Program $private
        Copy-Item $key $private
        # The public ones last, so that nothing with the key in it is left where the packer reads.
        foreach ($from in $private, $release) {
            $to = if ($from -eq $release) { $dist } else { "$dist\private" }
            Invoke-Step 'Compress' { cargo run --locked --release -p rustdesk-portable-packer --bin pack -- $from NoomRemote.exe }
            Invoke-Step 'Package' { cargo build --locked --release -p rustdesk-portable-packer --bin rustdesk-portable-packer }
            Copy-Item target\release\rustdesk-portable-packer.exe "$to\NoomRemote-Setup.exe"
            Copy-Item target\release\rustdesk-portable-packer.exe "$to\NoomRemote-Portable.exe"
        }
        $sums = Get-ChildItem $dist -File -Filter *.exe | ForEach-Object {
            "{0}  {1}`n" -f (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLower(), $_.Name
        }
        [IO.File]::WriteAllText("$dist\SHA256SUMS.txt", -join $sums) # sha256sum -c does not accept CRLF
        Get-ChildItem $dist -File | ForEach-Object { Write-Host ("   {0}  {1:N1} MB" -f $_.Name, ($_.Length / 1MB)) }
        Remove-Item $private -Recurse -Force
        Copy-Program "$dist\NoomRemote"
        Copy-Program "$dist\private\NoomRemote"
        Copy-Item $key "$dist\private\NoomRemote"
    }
}
finally { Pop-Location }
