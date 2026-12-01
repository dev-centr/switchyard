# Build the per-user Switchyard MSI and the portable zip from bin\.
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$verFile = Join-Path $root "embed\version.txt"
$version = (Get-Content -LiteralPath $verFile -Raw).Trim()
if ($version -notmatch '^\d+\.\d+\.\d+$') {
    throw "embed/version.txt must be X.Y.Z (got $version)"
}
$stage = Join-Path $root "packaging\stage"
$dist = Join-Path $root "dist"
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Force -Path $stage, $dist | Out-Null

Copy-Item (Join-Path $root "bin\switchyard.exe") $stage
Copy-Item (Join-Path $root "bin\switchyard-thumb.dll") $stage
Copy-Item (Join-Path $root "embed\version.txt") (Join-Path $stage "version.txt")
Copy-Item (Join-Path $PSScriptRoot "register-shim.ps1") $stage

$stub = Join-Path $PSScriptRoot "osh-shim.exe"
if (-not (Test-Path -LiteralPath $stub)) { throw "missing packaging/osh-shim.exe" }
Copy-Item -LiteralPath $stub (Join-Path $stage "osh-shim.exe")

$wixVersion = "$version.0"
$msi = Join-Path $dist "Switchyard-$version-windows-x64.msi"
$zip = Join-Path $dist "Switchyard-$version-windows-x64.zip"
if (Test-Path $msi) { Remove-Item $msi -Force }
if (Test-Path $zip) { Remove-Item $zip -Force }

wix build (Join-Path $PSScriptRoot "wix\Package.wxs") `
    -d "ProductVersion=$wixVersion" `
    -d "StageDir=$stage" `
    -o $msi
if ($LASTEXITCODE -ne 0) { throw "wix build failed" }

$portable = Join-Path $stage "portable"
New-Item -ItemType Directory -Force -Path $portable | Out-Null
Copy-Item (Join-Path $stage "switchyard.exe") $portable
Copy-Item (Join-Path $stage "switchyard-thumb.dll") $portable
Copy-Item (Join-Path $stage "register-shim.ps1") $portable
Copy-Item (Join-Path $stage "osh-shim.exe") $portable
Copy-Item (Join-Path $stage "version.txt") $portable
Compress-Archive -Path (Join-Path $portable "*") -DestinationPath $zip

$sums = Join-Path $dist "SHA256SUMS"
$lines = @()
foreach ($file in @($msi, $zip)) {
    $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $file).Hash.ToLowerInvariant()
    $lines += "$hash  $(Split-Path -Leaf $file)"
}
$utf8 = New-Object System.Text.UTF8Encoding $false
[System.IO.File]::WriteAllText($sums, ($lines -join "`n") + "`n", $utf8)
Write-Output "wrote $msi"
Write-Output "wrote $zip"
Get-Content $sums
