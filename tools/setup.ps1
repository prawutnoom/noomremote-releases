# One-time setup of the build toolchain (Windows x64). Safe to re-run: finished steps are skipped.
#
#   powershell -ExecutionPolicy Bypass -File tools\setup.ps1
#
# Needs Git and Visual Studio Build Tools 2022 (C++ workload with ATL, Windows 11 SDK). No admin rights,
# no Developer Mode. The versions are the ones RustDesk 1.5.5 pins in .github/workflows/flutter-build.yml,
# and every download is checked against a SHA-256 before it is used.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
. "$PSScriptRoot\env.ps1"
$root = Split-Path $PSScriptRoot -Parent
$dl = "$env:ND_TOOLS\dl"
New-Item -ItemType Directory -Force $dl | Out-Null

$RustVersion = '1.75.0-x86_64-pc-windows-msvc'
$FlutterVersion = '3.24.5'
$VcpkgCommit = '9e593bb18ea69cc5095e012465dcd675a822ed0d'
$LlvmSha = '22e2f2c38be4c44db7a1e9da5e67de2a453c5b4be9cf91e139592a63877ac0a2'
$EngineSha = 'ec8cabf36ee4ff24c8d98de25b00e70781eb03876265aee84d0fe554a110036e'

function Get-Verified([string]$Url, [string]$File, [string]$Sha256) {
    $path = Join-Path $dl $File
    if (-not (Test-Path $path) -or (Get-FileHash $path -Algorithm SHA256).Hash -ne $Sha256) {
        Write-Host "  downloading $Url"
        & curl.exe -fsSL --retry 3 -o $path $Url
        if ($LASTEXITCODE) { throw "Download failed: $Url" }
        $got = (Get-FileHash $path -Algorithm SHA256).Hash
        if ($got -ne $Sha256) { throw "SHA-256 mismatch for ${File}: expected $Sha256, got $got" }
    }
    $path
}
function Invoke-Checked([scriptblock]$Command, [string]$What) {
    & $Command
    if ($LASTEXITCODE) { throw "$What failed with exit code $LASTEXITCODE" }
}

function Test-PatchApplied([string]$Repo, [string]$Patch) {
    # Windows PowerShell turns redirected stderr into a terminating error under 'Stop'.
    $ErrorActionPreference = 'Continue'
    git -C $Repo apply --reverse --check --ignore-whitespace $Patch 2>$null
    $LASTEXITCODE -eq 0
}

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
if (-not (Test-Path $vswhere) -or -not (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath)) {
    throw 'Visual Studio Build Tools 2022 with the C++ workload is required: https://aka.ms/vs/17/release/vs_BuildTools.exe'
}

Write-Host '[1/6] Rust'
if (-not (Test-Path "$env:CARGO_HOME\bin\rustup.exe")) {
    $url = 'https://static.rust-lang.org/rustup/dist/x86_64-pc-windows-msvc/rustup-init.exe'
    $sha = (& curl.exe -fsSL "$url.sha256").Substring(0, 64)
    $init = Get-Verified $url 'rustup-init.exe' $sha
    Invoke-Checked { & $init -y --no-modify-path --profile minimal --default-toolchain $RustVersion -c rustfmt } 'rustup-init'
}

Write-Host '[2/6] vcpkg'
if (-not (Test-Path "$env:VCPKG_ROOT\.git")) {
    Invoke-Checked { git -c core.autocrlf=false -c core.longpaths=true clone -q https://github.com/microsoft/vcpkg.git $env:VCPKG_ROOT } 'git clone vcpkg'
    git -C $env:VCPKG_ROOT config core.autocrlf false
    git -C $env:VCPKG_ROOT config core.longpaths true
}
if ((git -C $env:VCPKG_ROOT rev-parse HEAD) -ne $VcpkgCommit) { Invoke-Checked { git -C $env:VCPKG_ROOT checkout -q $VcpkgCommit } 'git checkout vcpkg' }
if (-not (Test-Path "$env:VCPKG_ROOT\vcpkg.exe")) { Invoke-Checked { & "$env:VCPKG_ROOT\bootstrap-vcpkg.bat" -disableMetrics } 'bootstrap-vcpkg' }

Write-Host '[3/6] LLVM 15.0.6 (libclang for bindgen)'
if (-not (Test-Path "$env:LIBCLANG_PATH\libclang.dll")) {
    $exe = Get-Verified 'https://github.com/llvm/llvm-project/releases/download/llvmorg-15.0.6/LLVM-15.0.6-win64.exe' 'llvm.exe' $LlvmSha
    $sevenZip = & "$env:VCPKG_ROOT\vcpkg.exe" fetch 7zip --x-stderr-status | Select-Object -Last 1
    Invoke-Checked { & $sevenZip x -y "-o$env:ND_TOOLS\llvm" $exe | Out-Null } 'LLVM extraction'
}

Write-Host "[4/6] Flutter $FlutterVersion"
$flutter = "$env:ND_TOOLS\flutter"
if (-not (Test-Path "$flutter\bin\flutter.bat")) {
    $feed = (& curl.exe -fsSL 'https://storage.googleapis.com/flutter_infra_release/releases/releases_windows.json') -join "`n" | ConvertFrom-Json
    $rel = $feed.releases | Where-Object { $_.version -eq $FlutterVersion -and $_.channel -eq 'stable' } | Select-Object -First 1
    $zip = Get-Verified "$($feed.base_url)/$($rel.archive)" 'flutter.zip' $rel.sha256
    Invoke-Checked { & "$env:SystemRoot\System32\tar.exe" -xf $zip -C $env:ND_TOOLS } 'Flutter extraction'
}
foreach ($patch in "$root\.github\patches\flutter_3.24.4_dropdown_menu_enableFilter.diff", "$PSScriptRoot\patches\flutter_3.24.5_plugin_junctions.diff") {
    if (-not (Test-PatchApplied $flutter $patch)) {
        Invoke-Checked { git -C $flutter apply --ignore-whitespace $patch } "Applying $(Split-Path $patch -Leaf)"
        Remove-Item "$flutter\bin\cache\flutter_tools.snapshot", "$flutter\bin\cache\flutter_tools.stamp" -ErrorAction SilentlyContinue
    }
}
Invoke-Checked { & "$flutter\bin\flutter.bat" config --no-analytics --enable-windows-desktop | Out-Null } 'flutter config'
Invoke-Checked { & "$flutter\bin\flutter.bat" precache --windows } 'flutter precache'
# RustDesk's own engine build, needed for its texture renderer: https://github.com/flutter/flutter/issues/155685
$engine = Get-Verified 'https://github.com/rustdesk/engine/releases/download/main/windows-x64-release.zip' 'engine.zip' $EngineSha
Expand-Archive $engine "$dl\engine" -Force
Copy-Item "$dl\engine\*" "$flutter\bin\cache\artifacts\engine\windows-x64-release\" -Recurse -Force

Write-Host '[5/6] flutter_rust_bridge generator'
if (-not (Test-Path "$env:CARGO_HOME\bin\cargo-expand.exe")) { Invoke-Checked { cargo install cargo-expand --version 1.0.95 --locked } 'cargo-expand' }
if (-not (Test-Path "$env:CARGO_HOME\bin\flutter_rust_bridge_codegen.exe")) {
    Invoke-Checked { cargo install flutter_rust_bridge_codegen --version 1.80.1 --features uuid --locked } 'flutter_rust_bridge_codegen'
}

Write-Host '[6/6] Codec libraries (vcpkg)'
Push-Location $root
try { Invoke-Checked { & "$env:VCPKG_ROOT\vcpkg.exe" install --triplet x64-windows-static "--overlay-triplets=$PSScriptRoot\vcpkg-triplets" "--x-install-root=$env:VCPKG_ROOT\installed" } 'vcpkg install' }
finally { Pop-Location }
Write-Host 'Toolchain ready. Next: tools\build.ps1'
