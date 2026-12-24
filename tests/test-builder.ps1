$ErrorActionPreference = "Stop"
$repo = Split-Path $PSScriptRoot -Parent
$build = Join-Path $repo "build.ps1"
$vmBuild = Join-Path $repo "build-vm.ps1"
$license = Join-Path $repo "LICENSE"
$missing = Join-Path $PSScriptRoot "missing-channels.scm"

function wsl.exe { throw "Input validation must not invoke WSL." }

try {
    & $build -ImageOutput $license
    throw "Existing image output was not rejected."
} catch {
    if ($_.Exception.Message -notmatch "Image output already exists") { throw }
}

try {
    & $build -ChannelsFile $missing
    throw "Missing input was not rejected."
} catch {
    if ($_.Exception.Message -notmatch "Input file not found") { throw }
}

try {
    & $build -ReleaseVersion "1.5.0-rc1"
    throw "Invalid release version was not rejected."
} catch {
    if ($_.Exception.Message -notmatch "ReleaseVersion must be") { throw }
}

try {
    & $build -ReleaseVersion "1.5.0" -ChannelsFile $missing
    throw "Custom channels for a release were not rejected."
} catch {
    if ($_.Exception.Message -notmatch "cannot use a custom") { throw }
}

try {
    & $vmBuild -ImageOutput $license
    throw "Existing VM image output was not rejected."
} catch {
    if ($_.Exception.Message -notmatch "Image output already exists") { throw }
}

try {
    & $vmBuild -VmImagePath $missing
    throw "Missing VM image was not rejected."
} catch {
    if ($_.Exception.Message -notmatch "VM image not found") { throw }
}

$global:vmWslCalls = [Collections.Generic.List[string]]::new()
function Invoke-WebRequest {
    param($Uri, $OutFile)
    [IO.File]::WriteAllText($OutFile, "mock rootfs")
}
function Get-FileHash {
    param($LiteralPath, $Algorithm)
    [pscustomobject]@{ Hash = "c1e67ef7b17a6300e136118bd1dc04725009cb376c1aad10abcf8cd453628d58" }
}
function wsl.exe {
    $global:vmWslCalls.Add(($args -join "|"))
    $global:LASTEXITCODE = 0
    if ($args[0] -eq "-d" -and $args[5] -eq "wslpath") { return "/mock/path" }
    if ($args[0] -eq "-d" -and $args[5] -eq "bash") { $global:LASTEXITCODE = 1 }
}
try {
    & $vmBuild
    throw "VM preparation failure was not propagated."
} catch {
    if ($_.Exception.Message -notmatch "WSL command failed") { throw }
}
$imports = @($global:vmWslCalls | Where-Object { $_ -like "--import|*" })
$unregisters = @($global:vmWslCalls | Where-Object { $_ -like "--unregister|*" })
if ($imports.Count -ne 1 -or $unregisters.Count -ne 1 -or
    $unregisters[0] -ne "--unregister|$($imports[0].Split('|')[1])") {
    throw "Failed VM preparation did not unregister exactly the temporary builder."
}
if (Test-Path -LiteralPath (Split-Path $imports[0].Split('|')[2] -Parent)) {
    throw "Failed VM preparation left its temporary directory."
}

Write-Host "Windows builder input tests passed."
