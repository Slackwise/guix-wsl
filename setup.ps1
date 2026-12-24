param(
    [string]$BuilderDistro = "Ubuntu",
    [string]$DistroName = "Guix",
    [string]$InstallLocation,
    [string]$SystemFile,
    [string]$ChannelsFile,
    [switch]$Force
)

$ErrorActionPreference = "Stop"

if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
    throw "WSL is not available. Install WSL2 and a Linux distribution first."
}

$setupScript = Join-Path $PSScriptRoot "setup-wsl.sh"
if (-not (Test-Path $setupScript)) {
    throw "Could not find Guix WSL setup script: $setupScript"
}

function ConvertTo-WslPath([string]$WindowsPath) {
    $resolved = [IO.Path]::GetFullPath($WindowsPath)
    $converted = (& wsl.exe -d $BuilderDistro --exec wslpath -a $resolved).Trim()
    if ($LASTEXITCODE -ne 0) {
        throw "Could not convert path '$WindowsPath' for WSL."
    }
    return $converted
}

$registered = (& wsl.exe --list --quiet | ForEach-Object { $_.Trim().Trim([char]0) })
if ($registered -notcontains $BuilderDistro) {
    throw "Builder WSL distro '$BuilderDistro' is not registered. Install it first, or pass -BuilderDistro."
}

$arguments = @()
if ($ChannelsFile) {
    $arguments += "--channels-file"
    $arguments += ConvertTo-WslPath $ChannelsFile
}
if ($SystemFile) {
    $arguments += "--system-file"
    $arguments += ConvertTo-WslPath $SystemFile
}

$wslSetupScript = ConvertTo-WslPath $setupScript
$imageOutput = if ($InstallLocation) {
    [IO.Path]::Combine([IO.Path]::GetFullPath($InstallLocation), "guix-wsl2.tar")
} else {
    [IO.Path]::Combine([IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA "guix-wsl2")), "guix-wsl2.tar")
}
New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($imageOutput)) | Out-Null
$wslImageOutput = ConvertTo-WslPath $imageOutput
$arguments += "--image-output"
$arguments += $wslImageOutput

Write-Host "Building Guix WSL2 image with '$BuilderDistro'..."
& wsl.exe -d $BuilderDistro --exec bash $wslSetupScript @arguments
if ($LASTEXITCODE -ne 0) {
    throw "Guix WSL2 image build failed."
}
if (-not (Test-Path $imageOutput)) {
    throw "Guix WSL2 image was not created at '$imageOutput'."
}

if (($registered -contains $DistroName) -and -not $Force) {
    throw "WSL distro '$DistroName' already exists. Pass -Force to replace it."
}
if (($registered -contains $DistroName) -and $Force) {
    & wsl.exe --unregister $DistroName
    if ($LASTEXITCODE -ne 0) {
        throw "Could not unregister existing WSL distro '$DistroName'."
    }
}

Write-Host "Importing '$DistroName'..."
& wsl.exe --import $DistroName ([IO.Path]::GetDirectoryName($imageOutput)) $imageOutput --version 2
if ($LASTEXITCODE -ne 0) {
    throw "WSL import failed."
}

Write-Host "Guix WSL2 distro '$DistroName' is ready."
