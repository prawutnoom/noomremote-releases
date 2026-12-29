# Publishes the packages in dist\ (made by tools\build.ps1) to the download page.
#   powershell -ExecutionPolicy Bypass -File tools\publish.ps1 -Notes "what is new"
# dist\NoomRemote-mac-*.dmg, built by .github\workflows\mac.yml, are published as well when they are there.
# -DryRun prepares and checks everything without uploading.
param([Parameter(Mandatory)][string]$Notes, [switch]$DryRun)
$ErrorActionPreference = 'Stop'
$repo = 'prawutnoom/noomremote-releases'
$page = 'https://noomremote.prawutnoom.workers.dev'
$root = Split-Path $PSScriptRoot
$dist = Join-Path $root 'dist'
Set-Location $root

# AGPL-3.0: whoever gets the program must be able to get the source of exactly that build.
if (git status --porcelain) { throw 'Commit the changes first: the source of this version is published with it' }
$built = (Get-Item "$dist\NoomRemote-Setup.exe").LastWriteTimeUtc
$changed = [DateTimeOffset]::FromUnixTimeSeconds([long](git log -1 --format=%ct -- src libs flutter res Cargo.toml Cargo.lock build.rs)).UtcDateTime
if (Get-ChildItem "$dist\NoomRemote" -Recurse -Filter owner.key) { throw 'This build contains the owner key. Whoever downloads it could control the computers of the owner.' }
foreach ($line in Get-Content "$dist\SHA256SUMS.txt") {
    $hash, $name = $line -split '\s+', 2
    if ((Get-FileHash "$dist\$name").Hash -ne $hash) { throw "$name does not match SHA256SUMS.txt" }
}
if ($changed -gt $built) { Write-Warning "The program was committed after this build ($built UTC). Make sure the build contains it." }

$macs = @(Get-ChildItem $dist -File -Filter NoomRemote-mac-*.dmg)
foreach ($mac in $macs) {
    if ($changed -gt $mac.LastWriteTimeUtc) { Write-Warning "The program was committed after $($mac.Name) was built. Make sure it contains it." }
    $line = "{0}  {1}" -f (Get-FileHash $mac.FullName).Hash.ToLower(), $mac.Name
    $sums = @(Get-Content "$dist\SHA256SUMS.txt" | Where-Object { $_ -notlike "*  $($mac.Name)" }) + $line
    [IO.File]::WriteAllText("$dist\SHA256SUMS.txt", ($sums -join "`n") + "`n")
}

$number = ((Get-Content Cargo.toml) -match '^version = ')[0] -replace '.*"(.+)".*', '$1'
$tag = "v$number-" + $built.ToLocalTime().ToString('yyyyMMdd.HHmm', [Globalization.CultureInfo]::InvariantCulture)
# What installed programs compare with their own.
# PowerShell waits for a program with windows only when its output goes into a pipe.
$date = (& "$dist\NoomRemote\NoomRemote.exe" --build-date | Out-String).Trim()
if ($date -notmatch '^\d{4}-\d\d-\d\d \d\d:\d\d$') { throw "Unexpected build date: $date" }
$live = (gh release download --repo $repo --pattern latest.json --output - | Out-String | ConvertFrom-Json).built
if ($LASTEXITCODE) { throw 'Could not read the published version' }
if ($live -and $date -le $live) { throw "Built $date, and the published version $live. Nobody would be offered this one: build it again." }
$commit = git rev-parse --short HEAD
git archive --format=zip --prefix=NoomRemote-source/ -o "$dist\NoomRemote-source.zip" HEAD
if ($LASTEXITCODE) { throw 'git archive failed' }
$info = [ordered]@{
    version = $tag.Substring(1); notes = $Notes; commit = $commit; built = $date
    setup_sha256 = (Get-FileHash "$dist\NoomRemote-Setup.exe").Hash.ToLower()
    setup_size = (Get-Item "$dist\NoomRemote-Setup.exe").Length
    portable_size = (Get-Item "$dist\NoomRemote-Portable.exe").Length
}
foreach ($mac in $macs) { $info[($mac.BaseName -replace '^NoomRemote-').Replace('-', '_') + '_size'] = $mac.Length }
[IO.File]::WriteAllText("$dist\latest.json", ($info | ConvertTo-Json))
[IO.File]::WriteAllText("$dist\notes.md", "$Notes`n`nBased on RustDesk 1.5.5, licensed under AGPL-3.0. ``NoomRemote-source.zip`` is the source of this version (commit $commit).`n`nDownload page: $page`n")
Write-Host "$tag, commit $commit"
if ($DryRun) { return }

$files = 'NoomRemote-Setup.exe', 'NoomRemote-Portable.exe', 'NoomRemote-source.zip', 'SHA256SUMS.txt', 'latest.json' | ForEach-Object { "$dist\$_" }
$files += @($macs | ForEach-Object { $_.FullName })
gh release create $tag @files --repo $repo --title "Noom Remote $($tag.Substring(1))" --notes-file "$dist\notes.md" --latest
if ($LASTEXITCODE) { throw 'gh release create failed' }
Write-Host "Published: $page"
