# Toolchain environment for this shell only. Dot-source it:  . .\tools\env.ps1
#
# Everything lives in one folder ($env:ND_TOOLS, default %USERPROFILE%\ndtools); the system PATH
# and any other Rust / Flutter / LLVM on the machine are left alone.
if (-not $env:ND_TOOLS) { $env:ND_TOOLS = Join-Path $env:USERPROFILE 'ndtools' }
$env:RUSTUP_HOME = "$env:ND_TOOLS\rustup"
$env:CARGO_HOME = "$env:ND_TOOLS\cargo"
$env:PUB_CACHE = "$env:ND_TOOLS\pub"
$env:VCPKG_ROOT = "$env:ND_TOOLS\vcpkg"
$env:VCPKG_DEFAULT_HOST_TRIPLET = 'x64-windows-static'
$env:VCPKG_DISABLE_METRICS = '1'
$env:LIBCLANG_PATH = "$env:ND_TOOLS\llvm\bin"
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
$ndPath = "$env:ND_TOOLS\cargo\bin;$env:ND_TOOLS\flutter\bin;$env:ND_TOOLS\llvm\bin"
if (-not $env:PATH.StartsWith($ndPath)) { $env:PATH = "$ndPath;$env:PATH" }
