$ErrorActionPreference = "Stop"
$repo = Split-Path $PSScriptRoot -Parent
$build = Join-Path $repo "build.ps1"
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

Write-Host "Windows builder input tests passed."
