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

$global:builderWorkDirs = [Collections.Generic.List[string]]::new()
$global:builderWslCalls = [Collections.Generic.List[string]]::new()
$global:builderMode = "Success"
$global:builderTerminateCount = 0
$testDir = Join-Path ([IO.Path]::GetTempPath()) "guix-builder-check-$([guid]::NewGuid().ToString('N'))"
$global:builderTestImage = Join-Path $testDir "image.tar.gz"
function Invoke-WebRequest {
    param($Uri, $OutFile)
    [IO.File]::WriteAllText($OutFile, "test rootfs")
}
function Get-FileHash {
    param($LiteralPath, $Algorithm)
    if ($LiteralPath -like "*\ubuntu-base.tar.gz") {
        return [pscustomobject]@{ Hash = "c1e67ef7b17a6300e136118bd1dc04725009cb376c1aad10abcf8cd453628d58" }
    }
    return Microsoft.PowerShell.Utility\Get-FileHash -LiteralPath $LiteralPath -Algorithm $Algorithm
}
function wsl.exe {
    $global:builderWslCalls.Add(($args -join "|"))
    $global:LASTEXITCODE = 0
    switch ($args[0]) {
        "--import" {
            $global:builderWorkDirs.Add((Split-Path $args[2] -Parent))
            [IO.File]::WriteAllText((Join-Path $args[2] "ext4.vhdx"), "test distro")
        }
        "--terminate" {
            $global:builderTerminateCount++
            if ($global:builderMode -eq "StopFail" -and $global:builderTerminateCount -eq 2) {
                $global:LASTEXITCODE = 1
            }
        }
        "-d" {
            if ($args[5] -eq "wslpath") { return $args[-1] }
            if ($args[5] -eq "bash" -and $args[6] -like "*setup-wsl.sh") {
                if (Test-Path -LiteralPath (Join-Path $global:builderWorkDirs[-1] "build.finished")) {
                    throw "Builder was marked finished before the build completed."
                }
                Write-Host "Mock build output"
                if ($global:builderMode -eq "Fail") { $global:LASTEXITCODE = 1 }
                else { [IO.File]::WriteAllText($global:builderTestImage, "built image") }
            }
        }
        default { throw "Unexpected WSL command: $args" }
    }
}
try {
    New-Item -ItemType Directory -Path $testDir | Out-Null
    foreach ($mode in @("Success", "Fail", "StopFail")) {
        $global:builderMode = $mode
        $global:builderTerminateCount = 0
        $global:builderWslCalls.Clear()
        if ($mode -eq "Fail") {
            try {
                & $build -ReleaseVersion "" -ImageOutput $global:builderTestImage
                throw "Failed build was not reported."
            } catch {
                if ($_.Exception.Message -notmatch "WSL command failed") { throw }
            }
        } else {
            & $build -ReleaseVersion "" -ImageOutput $global:builderTestImage
            if (-not (Test-Path -LiteralPath $global:builderTestImage -PathType Leaf)) {
                throw "Successful build did not preserve the image."
            }
            Remove-Item -LiteralPath $global:builderTestImage
        }
        $workDir = $global:builderWorkDirs[-1]
        $log = Join-Path $workDir "build.log"
        $marker = Join-Path $workDir "build.finished"
        $markerValid = if ($mode -eq "StopFail") {
            -not (Test-Path -LiteralPath $marker)
        } else {
            (Test-Path -LiteralPath $marker -PathType Leaf) -and
                (Get-Content -LiteralPath $marker -Raw) -ceq "guix-wsl-builder-finished-v1"
        }
        if (-not (Test-Path -LiteralPath (Join-Path $workDir "distro\ext4.vhdx")) -or
            -not (Test-Path -LiteralPath (Join-Path $workDir "ubuntu-base.tar.gz")) -or
            -not (Test-Path -LiteralPath $log) -or
            (Get-Content -LiteralPath $log -Raw) -notmatch "Mock build output" -or
            -not $markerValid -or
            @($global:builderWslCalls | Where-Object { $_ -like "--unregister|*" }).Count -ne 0 -or
            @($global:builderWslCalls | Where-Object { $_ -like "--terminate|*" }).Count -ne 2) {
            throw "$mode build did not retain its stopped builder and log."
        }
    }
    Write-Host "Windows builder input and retention tests passed."
}
finally {
    if (Test-Path -LiteralPath $global:builderTestImage -PathType Leaf) {
        Remove-Item -LiteralPath $global:builderTestImage
    }
    foreach ($dir in $global:builderWorkDirs) {
        foreach ($file in @((Join-Path $dir "distro\ext4.vhdx"), (Join-Path $dir "ubuntu-base.tar.gz"),
                             (Join-Path $dir "build.log"), (Join-Path $dir "build.finished"))) {
            if (Test-Path -LiteralPath $file -PathType Leaf) { Remove-Item -LiteralPath $file }
        }
        foreach ($path in @((Join-Path $dir "distro"), $dir)) {
            if ((Test-Path -LiteralPath $path -PathType Container) -and
                @(Get-ChildItem -LiteralPath $path -Force).Count -eq 0) { Remove-Item -LiteralPath $path }
        }
    }
    if ((Test-Path -LiteralPath $testDir -PathType Container) -and
        @(Get-ChildItem -LiteralPath $testDir -Force).Count -eq 0) { Remove-Item -LiteralPath $testDir }
}
