# Registers or removes the switchyard command in the user canonical shim directory.
# Does not append the install folder to PATH (SH-1, SH-15).
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("Register", "Unregister")]
    [string]$Action
)

$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$target = Join-Path $here "switchyard.exe"
$stub = Join-Path $here "osh-shim.exe"
$shimDir = Join-Path $env:USERPROFILE ".local\bin"
$link = Join-Path $shimDir "switchyard.exe"
$kdlPath = Join-Path $shimDir "switchyard.shim.kdl"
$owner = "switchyard"

function Read-Owner([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    foreach ($line in Get-Content -LiteralPath $path) {
        if ($line -match 'owner\s+"([^"]+)"') { return $Matches[1] }
    }
    return $null
}

if ($Action -eq "Unregister") {
    $have = Read-Owner $kdlPath
    if ($null -ne $have -and $have -ne $owner) {
        Write-Error "switchyard shim is owned by $have"
    }
    if (Test-Path -LiteralPath $kdlPath) { Remove-Item -LiteralPath $kdlPath -Force }
    if (Test-Path -LiteralPath $link) { Remove-Item -LiteralPath $link -Force }
    exit 0
}

if (-not (Test-Path -LiteralPath $target)) { Write-Error "missing $target" }
if (-not (Test-Path -LiteralPath $stub)) { Write-Error "missing $stub" }
New-Item -ItemType Directory -Force -Path $shimDir | Out-Null
$have = Read-Owner $kdlPath
if ($null -ne $have -and $have -ne $owner) {
    Write-Error "switchyard shim is owned by $have"
}
Copy-Item -LiteralPath $stub -Destination $link -Force
$hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $target).Hash.ToLowerInvariant()
$ver = "0.1.0"
$verFile = Join-Path $here "version.txt"
if (Test-Path -LiteralPath $verFile) {
    $ver = (Get-Content -LiteralPath $verFile -Raw).Trim()
}
$targetKdl = $target.Replace('\', '\\')
$kdl = @"
shim version=1 {
    command "switchyard"
    target "$targetKdl"
    owner "$owner"
    package "DevCentr.Switchyard"
    package-version "$ver"
    working-dir "inherit"
    sha256 "$hash"
}
"@
$utf8 = New-Object System.Text.UTF8Encoding $false
[System.IO.File]::WriteAllText($kdlPath, $kdl, $utf8)
exit 0
