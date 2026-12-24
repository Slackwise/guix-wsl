$ErrorActionPreference = "Stop"
$repo = Split-Path $PSScriptRoot -Parent
$build = Join-Path $repo "build.ps1"
$license = Join-Path $repo "LICENSE"
$missing = Join-Path $PSScriptRoot "missing-channels.scm"

function wsl.exe { throw "Input validation must not invoke WSL." }

try {
    & $build -ImageOutput $license -ReleaseVersion ""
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

$global:builderGitCalls = [Collections.Generic.List[string]]::new()
function git {
    $global:builderGitCalls.Add(($args -join "|"))
    $global:LASTEXITCODE = 0
    if ($args[2] -eq "rev-parse") { "a" * 40 }
}
try {
    & $build -ImageOutput $license
    throw "Existing default release output was not rejected."
} catch {
    if ($_.Exception.Message -notmatch "Image output already exists") { throw }
}
if ($global:builderGitCalls.Count -ne 2) {
    throw "Default build did not check release source provenance."
}

Write-Host "Windows builder input tests passed."
